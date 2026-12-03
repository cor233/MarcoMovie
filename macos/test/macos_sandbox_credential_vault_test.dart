import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/core/secure_credential_store.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const flutterSecureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  late Directory tempDir;

  setUp(() async {
    DefaultSecureCredentialStore.resetTestOverrides();
    OhosRuntime.resetForTesting();
    tempDir = await Directory.systemTemp.createTemp('macos_vault_test_');
  });

  tearDown(() async {
    DefaultSecureCredentialStore.resetTestOverrides();
    OhosRuntime.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(flutterSecureStorageChannel, null);
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  List<String> installKeychainForbiddenTrap() {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      flutterSecureStorageChannel,
      (MethodCall call) async {
        calls.add(call.method);
        throw StateError(
          'Unexpected flutter_secure_storage/Keychain call: ${call.method}',
        );
      },
    );
    return calls;
  }

  group('MacosSandboxVaultBackend: Core CRUD & Persistence', () {
    test('reading from non-existent vault returns null without creating files', () async {
      final nestedDir = Directory('${tempDir.path}/uncreated_sub');
      final backend = MacosSandboxVaultBackend(dataDirectory: nestedDir);

      expect(await backend.read('missing_key'), isNull);
      expect(await backend.vaultFile.exists(), isFalse);
      expect(await backend.keyFile.exists(), isFalse);
      expect(await nestedDir.exists(), isFalse);

      // Deleting from a non-existent vault is also a clean no-op.
      await backend.delete('missing_key');
      expect(await backend.vaultFile.exists(), isFalse);
    });

    test('read, write, update, delete, special chars, and cross-instance persistence', () async {
      final backend = MacosSandboxVaultBackend(dataDirectory: tempDir);
      final largeCookie = List<String>.generate(
        100,
        (i) => '__part_$i=${'A1b2C3d4E5f6G7h8' * 3}',
      ).join('; ');

      await backend.write('webdav_pass', 'S3cr3t_Pass!@#');
      await backend.write('unicode_key', '🔑密码_你好世界😊_null_\u0000_end');
      await backend.write('empty_val', '');
      await backend.write('large_cookie', largeCookie);

      expect(await backend.read('webdav_pass'), equals('S3cr3t_Pass!@#'));
      expect(
        await backend.read('unicode_key'),
        equals('🔑密码_你好世界😊_null_\u0000_end'),
      );
      expect(await backend.read('empty_val'), equals(''));
      expect(await backend.read('large_cookie'), equals(largeCookie));
      expect(await backend.read('absent'), isNull);

      // Update an existing key.
      await backend.write('webdav_pass', 'Updated_Pass_999');
      expect(await backend.read('webdav_pass'), equals('Updated_Pass_999'));

      // Fresh instance (simulates app restart / ad-hoc re-signed update).
      final reloaded = MacosSandboxVaultBackend(dataDirectory: tempDir);
      expect(await reloaded.read('webdav_pass'), equals('Updated_Pass_999'));
      expect(
        await reloaded.read('unicode_key'),
        equals('🔑密码_你好世界😊_null_\u0000_end'),
      );
      expect(await reloaded.read('empty_val'), equals(''));
      expect(await reloaded.read('large_cookie'), equals(largeCookie));

      // Delete one key and verify other keys survive across another reload.
      await reloaded.delete('webdav_pass');
      expect(await reloaded.read('webdav_pass'), isNull);
      expect(await reloaded.read('large_cookie'), equals(largeCookie));

      final afterDelete = MacosSandboxVaultBackend(dataDirectory: tempDir);
      expect(await afterDelete.read('webdav_pass'), isNull);
      expect(await afterDelete.read('large_cookie'), equals(largeCookie));
      expect(await afterDelete.read('empty_val'), equals(''));
    });

    test('default directory fallback resolves under HOME Application Support', () {
      final backend = MacosSandboxVaultBackend();
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        expect(
          backend.dataDirectory.path,
          equals('$home/Library/Application Support/com.pilipala.marcomovie'),
        );
      } else {
        expect(
          backend.dataDirectory.path,
          endsWith('/com.pilipala.marcomovie'),
        );
      }
      expect(
        backend.vaultFile.path,
        endsWith('/${MacosSandboxVaultBackend.vaultFileName}'),
      );
      expect(
        backend.keyFile.path,
        endsWith('/${MacosSandboxVaultBackend.keyFileName}'),
      );
    });
  });

  group('MacosSandboxVaultBackend: Encryption, Nonce Uniqueness & POSIX 0600', () {
    test('vault file never stores plaintext secrets, rotates salt/IV per write, and enforces 0600', () async {
      final backend = MacosSandboxVaultBackend(dataDirectory: tempDir);
      const secretKey = 'quark_account_cookie_key';
      const secretValue = 'super_sensitive_cookie_value_987654321';

      await backend.write(secretKey, secretValue);

      expect(await backend.keyFile.exists(), isTrue);
      expect(await backend.vaultFile.exists(), isTrue);

      final keyBytes = await backend.keyFile.readAsBytes();
      expect(keyBytes.length, equals(32));

      final firstOnDisk = await backend.vaultFile.readAsString();
      expect(firstOnDisk, startsWith('mm_macos_vault_v1:'));
      expect(firstOnDisk, isNot(contains(secretValue)));
      expect(firstOnDisk, isNot(contains(secretKey)));

      final firstParts = firstOnDisk.trim().split(':');
      expect(firstParts.length, equals(5));
      expect(firstParts[1].length, equals(32)); // 16-byte salt hex
      expect(firstParts[2].length, equals(32)); // 16-byte IV hex
      expect(firstParts[3].length, equals(64)); // 32-byte HMAC-SHA256 tag hex
      expect(firstParts[4].isNotEmpty, isTrue);

      // Re-writing the exact same value must use a fresh random salt & IV.
      await backend.write(secretKey, secretValue);
      final secondOnDisk = await backend.vaultFile.readAsString();
      expect(secondOnDisk, isNot(equals(firstOnDisk)));
      final secondParts = secondOnDisk.trim().split(':');
      expect(secondParts[1], isNot(equals(firstParts[1])));
      expect(secondParts[2], isNot(equals(firstParts[2])));

      // Verify POSIX 0600 permissions on both vault file and key file.
      if (!Platform.isWindows) {
        final vaultMode = (await backend.vaultFile.stat()).mode & 0x1FF;
        final keyMode = (await backend.keyFile.stat()).mode & 0x1FF;
        expect(vaultMode, equals(0x180), reason: 'Vault file must be chmod 0600');
        expect(keyMode, equals(0x180), reason: 'Key file must be chmod 0600');
      }

      // No leftover .tmp files in dataDirectory.
      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });

  group('MacosSandboxVaultBackend: Concurrency Serialization', () {
    test('parallel concurrent writes do not clobber each other', () async {
      final backend = MacosSandboxVaultBackend(dataDirectory: tempDir);
      const count = 24;

      await Future.wait(
        List<Future<void>>.generate(
          count,
          (i) => backend.write('k_$i', 'secret_value_$i'),
        ),
      );

      final reloaded = MacosSandboxVaultBackend(dataDirectory: tempDir);
      for (var i = 0; i < count; i++) {
        expect(
          await reloaded.read('k_$i'),
          equals('secret_value_$i'),
          reason: 'Concurrent write for k_$i must not be lost',
        );
      }
    });

    test('concurrent writes and deletes across two instances targeting same directory stay consistent', () async {
      final instanceA = MacosSandboxVaultBackend(dataDirectory: tempDir);
      final instanceB = MacosSandboxVaultBackend(dataDirectory: tempDir);

      // Seed initial keys that will be deleted concurrently while new keys are added.
      await instanceA.write('drop_1', 'v1');
      await instanceA.write('drop_2', 'v2');

      await Future.wait(<Future<void>>[
        instanceA.write('keep_a1', 'a1'),
        instanceB.write('keep_b1', 'b1'),
        instanceA.delete('drop_1'),
        instanceB.write('keep_b2', 'b2'),
        instanceA.write('keep_a2', 'a2'),
        instanceB.delete('drop_2'),
      ]);

      final verify = MacosSandboxVaultBackend(dataDirectory: tempDir);
      expect(await verify.read('drop_1'), isNull);
      expect(await verify.read('drop_2'), isNull);
      expect(await verify.read('keep_a1'), equals('a1'));
      expect(await verify.read('keep_a2'), equals('a2'));
      expect(await verify.read('keep_b1'), equals('b1'));
      expect(await verify.read('keep_b2'), equals('b2'));
    });
  });

  group('MacosSandboxVaultBackend: Tamper & Corruption Resilience', () {
    test('tampered ciphertext fails MAC verification safely and backs up to .bak', () async {
      final backend = MacosSandboxVaultBackend(dataDirectory: tempDir);
      await backend.write('token', 'valid_secret');

      final raw = await backend.vaultFile.readAsString();
      final parts = raw.trim().split(':');
      final origCipher = parts[4];
      final tamperedCipher = origCipher.substring(0, origCipher.length - 1) +
          (origCipher.endsWith('a') ? 'b' : 'a');
      final tampered =
          '${parts[0]}:${parts[1]}:${parts[2]}:${parts[3]}:$tamperedCipher';
      await backend.vaultFile.writeAsString(tampered, flush: true);

      expect(await backend.read('token'), isNull);
      expect(await backend.vaultFile.exists(), isFalse);
      expect(await backend.backupFile.exists(), isTrue);
      expect(await backend.backupFile.readAsString(), equals(tampered));

      // Recovery: subsequent write creates a fresh valid vault cleanly.
      await backend.write('token', 'recovered_secret');
      final fresh = MacosSandboxVaultBackend(dataDirectory: tempDir);
      expect(await fresh.read('token'), equals('recovered_secret'));
    });

    test('tampered HMAC tag, salt, IV, garbage bytes, and empty file all back up safely', () async {
      final backend = MacosSandboxVaultBackend(dataDirectory: tempDir);

      // 1. Tampered tag
      await backend.write('k', 'v1');
      final raw1 = (await backend.vaultFile.readAsString()).trim().split(':');
      final badTag = '${raw1[3].startsWith('00') ? 'ff' : '00'}${raw1[3].substring(2)}';
      await backend.vaultFile.writeAsString(
        '${raw1[0]}:${raw1[1]}:${raw1[2]}:$badTag:${raw1[4]}',
        flush: true,
      );
      expect(await backend.read('k'), isNull);
      expect(await backend.backupFile.exists(), isTrue);

      // 2. Tampered salt (also exercises overwriting an existing .bak file)
      await backend.write('k', 'v2');
      final raw2 = (await backend.vaultFile.readAsString()).trim().split(':');
      final badSalt = '${raw2[1].startsWith('aa') ? 'bb' : 'aa'}${raw2[1].substring(2)}';
      final tamperedSaltPayload =
          '${raw2[0]}:$badSalt:${raw2[2]}:${raw2[3]}:${raw2[4]}';
      await backend.vaultFile.writeAsString(tamperedSaltPayload, flush: true);
      expect(await backend.read('k'), isNull);
      expect(await backend.backupFile.readAsString(), equals(tamperedSaltPayload));

      // 3. Garbage binary bytes
      await backend.vaultFile.writeAsBytes(
        <int>[0x00, 0xFF, 0xFE, 0xFD, 0x80, 0x99],
        flush: true,
      );
      expect(await backend.read('k'), isNull);
      expect(await backend.vaultFile.exists(), isFalse);
      expect(
        await backend.backupFile.readAsBytes(),
        equals(<int>[0x00, 0xFF, 0xFE, 0xFD, 0x80, 0x99]),
      );

      // 4. Empty vault file
      await backend.vaultFile.writeAsString('', flush: true);
      expect(await backend.read('k'), isNull);
      expect(await backend.vaultFile.exists(), isFalse);
      expect(await backend.backupFile.readAsString(), isEmpty);
    });

    test('missing or truncated master key preserves unreadable vault to .bak and recovers on next write', () async {
      final backend = MacosSandboxVaultBackend(dataDirectory: tempDir);
      await backend.write('api_key', 'original_secret');
      final originalCiphertext = await backend.vaultFile.readAsBytes();

      // Simulate missing key file
      await backend.keyFile.delete();
      expect(await backend.read('api_key'), isNull);
      expect(await backend.vaultFile.exists(), isFalse);
      expect(await backend.backupFile.exists(), isTrue);
      expect(await backend.backupFile.readAsBytes(), equals(originalCiphertext));

      // Subsequent write regenerates a fresh 32-byte 0600 key and stores cleanly
      await backend.write('api_key', 'new_secret_after_key_loss');
      expect((await backend.keyFile.readAsBytes()).length, equals(32));
      expect(await backend.read('api_key'), equals('new_secret_after_key_loss'));

      // Simulate truncated key file (invalid length)
      await backend.keyFile.writeAsBytes(utf8.encode('too_short'), flush: true);
      expect(await backend.read('api_key'), isNull);
      expect(await backend.backupFile.exists(), isTrue);

      await backend.write('api_key', 'recovered_again');
      expect((await backend.keyFile.readAsBytes()).length, equals(32));
      expect(await backend.read('api_key'), equals('recovered_again'));
    });
  });

  group('DefaultSecureCredentialStore: macOS Sandbox Vault Wiring & Migration', () {
    test('uses MacosSandboxVaultBackend when override enabled, persists across restarts, and NEVER touches FlutterSecureStorage', () async {
      final keychainCalls = installKeychainForbiddenTrap();
      DefaultSecureCredentialStore.debugUseMacosSandboxVaultOverride = true;

      final store = DefaultSecureCredentialStore(dataDirectory: tempDir);
      expect(store.backendForTesting, isA<MacosSandboxVaultBackend>());

      expect(await store.read('webdav_pass'), isNull);
      await store.write('webdav_pass', 'macos_sandbox_secret_123');
      await store.write('quark_cookie', 'quark_cookie_xyz');
      expect(await store.read('webdav_pass'), equals('macos_sandbox_secret_123'));

      // Update & delete
      await store.write('webdav_pass', 'macos_sandbox_secret_456');
      await store.delete('quark_cookie');

      // Fresh DefaultSecureCredentialStore instance reads from sandbox vault
      final reloaded = DefaultSecureCredentialStore(dataDirectory: tempDir);
      expect(reloaded.backendForTesting, isA<MacosSandboxVaultBackend>());
      expect(
        await reloaded.read('webdav_pass'),
        equals('macos_sandbox_secret_456'),
      );
      expect(await reloaded.read('quark_cookie'), isNull);

      expect(
        keychainCalls,
        isEmpty,
        reason: 'macOS sandbox vault must NEVER invoke FlutterSecureStorage/Keychain',
      );
    });

    test('one-way migration from legacy secure_credentials.enc into MacosSandboxVaultBackend never touches FlutterSecureStorage', () async {
      final keychainCalls = installKeychainForbiddenTrap();
      DefaultSecureCredentialStore.debugUseMacosSandboxVaultOverride = true;

      final legacyFile = File(
        '${tempDir.path}/${DefaultSecureCredentialStore.legacyFileName}',
      );
      await legacyFile.writeAsString(
        DefaultSecureCredentialStore.encryptLegacyPayloadForTest({
          StorageService.keyWebdavPass: 'migrated_dav_pass_macos',
          StorageService.keyQuarkCookie: 'migrated_quark_cookie_macos',
        }),
        flush: true,
      );

      final store = DefaultSecureCredentialStore(dataDirectory: tempDir);
      expect(store.backendForTesting, isA<MacosSandboxVaultBackend>());

      expect(
        await store.read(StorageService.keyWebdavPass),
        equals('migrated_dav_pass_macos'),
      );
      expect(
        await store.read(StorageService.keyQuarkCookie),
        equals('migrated_quark_cookie_macos'),
      );
      expect(store.didLegacyMigrationFail, isFalse);
      expect(await legacyFile.exists(), isFalse);

      // Verify vault file exists on disk without plaintext secrets.
      final vaultFile = File(
        '${tempDir.path}/${MacosSandboxVaultBackend.vaultFileName}',
      );
      expect(await vaultFile.exists(), isTrue);
      final rawVault = await vaultFile.readAsString();
      expect(rawVault, isNot(contains('migrated_dav_pass_macos')));
      expect(rawVault, isNot(contains('migrated_quark_cookie_macos')));

      // Fresh instance reads migrated values directly from sandbox vault.
      final reloaded = DefaultSecureCredentialStore(dataDirectory: tempDir);
      expect(
        await reloaded.read(StorageService.keyWebdavPass),
        equals('migrated_dav_pass_macos'),
      );
      expect(
        await reloaded.read(StorageService.keyQuarkCookie),
        equals('migrated_quark_cookie_macos'),
      );

      expect(
        keychainCalls,
        isEmpty,
        reason: 'Legacy migration on macOS must NEVER invoke FlutterSecureStorage/Keychain',
      );
    });

    test('StorageService.init end-to-end uses sandbox vault without touching Keychain', () async {
      final keychainCalls = installKeychainForbiddenTrap();
      DefaultSecureCredentialStore.debugUseMacosSandboxVaultOverride = true;
      SharedPreferences.setMockInitialValues({
        StorageService.keyWebdavPass: 'prefs_migrated_pass',
        StorageService.keyQuarkCookie: 'prefs_migrated_cookie',
        StorageService.keyWebdavUrl: 'https://dav.example.test/',
      });

      final storage1 = await StorageService.init(
        dataDirectory: tempDir,
        pbkdf2Runner: <T>(c) => Future<T>.sync(c),
      );
      expect(storage1.webdavPass, equals('prefs_migrated_pass'));
      expect(storage1.quarkCookie, equals('prefs_migrated_cookie'));

      await storage1.saveWebdavConfig(
        url: 'https://dav.example.test/',
        user: 'tester',
        pass: 'updated_macos_dav_pass',
        auto: false,
      );

      // Simulate restart with fresh StorageService
      final storage2 = await StorageService.init(
        dataDirectory: tempDir,
        pbkdf2Runner: <T>(c) => Future<T>.sync(c),
      );
      expect(storage2.webdavPass, equals('updated_macos_dav_pass'));
      expect(storage2.quarkCookie, equals('prefs_migrated_cookie'));
      expect(keychainCalls, isEmpty);
    });

    test('backend selection respects resetTestOverrides() and OhosRuntime precedence', () {
      // Under FLUTTER_TEST with no override, defaults to FlutterSecureStorageBackend.
      DefaultSecureCredentialStore.resetTestOverrides();
      final defaultTestStore = DefaultSecureCredentialStore(dataDirectory: tempDir);
      expect(
        defaultTestStore.backendForTesting,
        isA<FlutterSecureStorageBackend>(),
      );

      // Override = true selects MacosSandboxVaultBackend.
      DefaultSecureCredentialStore.debugUseMacosSandboxVaultOverride = true;
      final macosStore = DefaultSecureCredentialStore(dataDirectory: tempDir);
      expect(macosStore.backendForTesting, isA<MacosSandboxVaultBackend>());

      // HarmonyOS takes precedence over macOS sandbox vault.
      OhosRuntime.debugIsOhosOverride = true;
      final ohosStore = DefaultSecureCredentialStore(dataDirectory: tempDir);
      expect(ohosStore.backendForTesting, isA<OhosSecureStorageBackend>());

      // Reset restores default test behavior.
      OhosRuntime.resetForTesting();
      DefaultSecureCredentialStore.resetTestOverrides();
      final restoredStore = DefaultSecureCredentialStore(dataDirectory: tempDir);
      expect(
        restoredStore.backendForTesting,
        isA<FlutterSecureStorageBackend>(),
      );
    });
  });
}
