import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'app_log.dart';
import 'ohos_runtime.dart';

/// Abstract contract for platform-secure credential storage.
abstract class SecureCredentialStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Low-level key-value backend delegated by [DefaultSecureCredentialStore].
abstract class SecureStorageBackend {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Production backend powered by `flutter_secure_storage`:
/// - Windows: AES-GCM key wrapped by DPAPI (`CryptProtectData` / `CryptUnprotectData`, `useBackwardCompatibility: false`)
/// - iOS: Apple Keychain (`first_unlock`)
/// - macOS: Legacy file-based Apple Keychain (`first_unlock`, `useDataProtectionKeyChain: false` for ad-hoc signed builds)
/// - Android: EncryptedSharedPreferences / Android Keystore
class FlutterSecureStorageBackend implements SecureStorageBackend {
  final FlutterSecureStorage _storage;

  const FlutterSecureStorageBackend({
    FlutterSecureStorage storage = defaultStorage,
  }) : _storage = storage;

  static const FlutterSecureStorage defaultStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    mOptions: MacOsOptions(
      accessibility: KeychainAccessibility.first_unlock,
      useDataProtectionKeyChain: false,
    ),
    wOptions: WindowsOptions(useBackwardCompatibility: false),
  );

  static final Map<String, String> _unmockedTestFallback = <String, String>{};

  static bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } on MissingPluginException {
      if (_isFlutterTest) return _unmockedTestFallback[key];
      rethrow;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } on MissingPluginException {
      if (_isFlutterTest) {
        _unmockedTestFallback[key] = value;
        return;
      }
      rethrow;
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } on MissingPluginException {
      if (_isFlutterTest) {
        _unmockedTestFallback.remove(key);
        return;
      }
      rethrow;
    }
  }
}

/// In-memory implementation of [SecureCredentialStore] and [SecureStorageBackend] for tests.
class InMemorySecureCredentialStore
    implements SecureCredentialStore, SecureStorageBackend {
  final Map<String, String> _data = <String, String>{};

  InMemorySecureCredentialStore([Map<String, String>? initialData]) {
    if (initialData != null) {
      _data.addAll(initialData);
    }
  }

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }

  @visibleForTesting
  Map<String, String> get rawData => Map<String, String>.unmodifiable(_data);
}

/// Encrypted app-sandbox credential vault for ad-hoc signed macOS builds.
///
/// Ad-hoc signed macOS binaries receive a brand-new CDHash on every build,
/// which invalidates legacy file-based Login Keychain ACLs and triggers the
/// macOS Keychain password prompt (`flutter_secure_storage_service`) on every
/// overwrite install.
///
/// This backend stores all credentials inside the app sandbox data directory
/// (`macos_secure_vault.v1.enc`) encrypted with a per-installation 32-byte
/// random master key in a `0600` companion file (`.macos_vault_key`), using
/// per-write random 16-byte salt + 16-byte IV, HMAC-SHA256-derived encryption
/// and MAC subkeys, CTR-style HMAC-SHA256 keystream, and Encrypt-then-MAC
/// verification with constant-time tag comparison. It NEVER invokes
/// [FlutterSecureStorage] or macOS Keychain.
class MacosSandboxVaultBackend implements SecureStorageBackend {
  static const String vaultFileName = 'macos_secure_vault.v1.enc';
  static const String vaultBackupFileName = 'macos_secure_vault.v1.enc.bak';
  static const String keyFileName = '.macos_vault_key';
  static const String _formatPrefix = 'mm_macos_vault_v1';
  static const int _keyLengthBytes = 32;
  static const int _saltLengthBytes = 16;
  static const int _ivLengthBytes = 16;
  static const int _tagLengthBytes = 32;

  static int _tmpWriteSequence = 0;
  static final Map<String, Future<void>> _dirQueues =
      <String, Future<void>>{};

  final Directory _dataDirectory;

  MacosSandboxVaultBackend({Directory? dataDirectory})
      : _dataDirectory = _resolveDirectory(dataDirectory);

  Directory get dataDirectory => _dataDirectory;

  File get vaultFile => File('${_cleanPath(_dataDirectory.path)}/$vaultFileName');

  File get backupFile =>
      File('${_cleanPath(_dataDirectory.path)}/$vaultBackupFileName');

  File get keyFile => File('${_cleanPath(_dataDirectory.path)}/$keyFileName');

  static Directory _resolveDirectory(Directory? dataDirectory) {
    if (dataDirectory != null) return dataDirectory;
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return Directory(
        '$home/Library/Application Support/com.pilipala.marcomovie',
      );
    }
    return Directory('${Directory.systemTemp.path}/com.pilipala.marcomovie');
  }

  static String _cleanPath(String rawPath) {
    if (rawPath.length > 1 && rawPath.endsWith(Platform.pathSeparator)) {
      return rawPath.substring(0, rawPath.length - 1);
    }
    return rawPath;
  }

  String _lockKey() => _cleanPath(_dataDirectory.absolute.path);

  Future<T> _synchronized<T>(Future<T> Function() action) {
    final key = _lockKey();
    final previous = _dirQueues[key] ?? Future<void>.value();
    final completer = Completer<T>();
    late final Future<void> current;
    current = previous.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        if (identical(_dirQueues[key], current)) {
          _dirQueues.remove(key);
        }
      }
    });
    _dirQueues[key] = current;
    return completer.future;
  }

  static Uint8List _randomBytes(int length) {
    final rand = Random.secure();
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = rand.nextInt(256);
    }
    return out;
  }

  static String _toHex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static int _hexNibble(int codeUnit) {
    if (codeUnit >= 0x30 && codeUnit <= 0x39) return codeUnit - 0x30;
    if (codeUnit >= 0x61 && codeUnit <= 0x66) return codeUnit - 0x61 + 10;
    if (codeUnit >= 0x41 && codeUnit <= 0x46) return codeUnit - 0x41 + 10;
    return -1;
  }

  static Uint8List? _tryFromHex(String hex) {
    if (hex.isEmpty || hex.length.isOdd) return null;
    final result = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < result.length; i++) {
      final hi = _hexNibble(hex.codeUnitAt(i * 2));
      final lo = _hexNibble(hex.codeUnitAt(i * 2 + 1));
      if (hi < 0 || lo < 0) return null;
      result[i] = (hi << 4) | lo;
    }
    return result;
  }

  static Uint8List _deriveSubkey(
    Uint8List masterKey,
    String purpose,
    Uint8List salt,
  ) {
    final domain = utf8.encode('$_formatPrefix:$purpose:');
    final input = Uint8List(domain.length + salt.length)
      ..setRange(0, domain.length, domain)
      ..setRange(domain.length, domain.length + salt.length, salt);
    return Uint8List.fromList(Hmac(sha256, masterKey).convert(input).bytes);
  }

  static Uint8List _generateKeystream(
    Uint8List encKey,
    Uint8List iv,
    int length,
  ) {
    final result = Uint8List(length);
    var offset = 0;
    var counter = 0;
    final blockInput = Uint8List(iv.length + 4)..setRange(0, iv.length, iv);
    final counterView = ByteData.sublistView(blockInput, iv.length);
    final hmac = Hmac(sha256, encKey);
    while (offset < length) {
      counterView.setUint32(0, counter, Endian.big);
      final block = hmac.convert(blockInput).bytes;
      final toCopy = min(block.length, length - offset);
      result.setRange(offset, offset + toCopy, block, 0);
      offset += toCopy;
      counter++;
    }
    return result;
  }

  static Uint8List _computeMac(
    Uint8List macKey,
    Uint8List salt,
    Uint8List iv,
    Uint8List cipher,
  ) {
    final prefix = utf8.encode('$_formatPrefix:');
    final macInput =
        Uint8List(prefix.length + salt.length + iv.length + cipher.length)
          ..setRange(0, prefix.length, prefix)
          ..setRange(prefix.length, prefix.length + salt.length, salt)
          ..setRange(
            prefix.length + salt.length,
            prefix.length + salt.length + iv.length,
            iv,
          )
          ..setRange(
            prefix.length + salt.length + iv.length,
            prefix.length + salt.length + iv.length + cipher.length,
            cipher,
          );
    return Uint8List.fromList(Hmac(sha256, macKey).convert(macInput).bytes);
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static Uint8List _encryptPayload(
    Uint8List masterKey,
    Map<String, String> entries,
  ) {
    final salt = _randomBytes(_saltLengthBytes);
    final iv = _randomBytes(_ivLengthBytes);
    final encKey = _deriveSubkey(masterKey, 'enc', salt);
    final macKey = _deriveSubkey(masterKey, 'mac', salt);

    final plainBytes = Uint8List.fromList(utf8.encode(jsonEncode(entries)));
    final ks = _generateKeystream(encKey, iv, plainBytes.length);
    final cipher = Uint8List(plainBytes.length);
    for (var i = 0; i < plainBytes.length; i++) {
      cipher[i] = plainBytes[i] ^ ks[i];
    }
    final tag = _computeMac(macKey, salt, iv, cipher);

    final encoded =
        '$_formatPrefix:${_toHex(salt)}:${_toHex(iv)}:${_toHex(tag)}:${_toHex(cipher)}';
    return Uint8List.fromList(utf8.encode(encoded));
  }

  static Map<String, String>? _decryptPayload(
    Uint8List masterKey,
    Uint8List rawBytes,
  ) {
    if (masterKey.length != _keyLengthBytes || rawBytes.isEmpty) return null;
    final String payload;
    try {
      payload = utf8.decode(rawBytes, allowMalformed: false);
    } on FormatException {
      return null;
    }
    final parts = payload.trim().split(':');
    if (parts.length != 5 || parts[0] != _formatPrefix) {
      return null;
    }
    final salt = _tryFromHex(parts[1]);
    final iv = _tryFromHex(parts[2]);
    final tag = _tryFromHex(parts[3]);
    final cipher = _tryFromHex(parts[4]);
    if (salt == null ||
        iv == null ||
        tag == null ||
        cipher == null ||
        salt.length != _saltLengthBytes ||
        iv.length != _ivLengthBytes ||
        tag.length != _tagLengthBytes ||
        cipher.isEmpty) {
      return null;
    }

    final macKey = _deriveSubkey(masterKey, 'mac', salt);
    final expectedTag = _computeMac(macKey, salt, iv, cipher);
    if (!_constantTimeEquals(tag, expectedTag)) {
      return null;
    }

    final encKey = _deriveSubkey(masterKey, 'enc', salt);
    final ks = _generateKeystream(encKey, iv, cipher.length);
    final plain = Uint8List(cipher.length);
    for (var i = 0; i < cipher.length; i++) {
      plain[i] = cipher[i] ^ ks[i];
    }

    try {
      final decoded = jsonDecode(utf8.decode(plain, allowMalformed: false));
      if (decoded is! Map) return null;
      final entries = <String, String>{};
      for (final entry in decoded.entries) {
        if (entry.key is! String || entry.value is! String) {
          return null;
        }
        entries[entry.key as String] = entry.value as String;
      }
      return entries;
    } catch (_) {
      return null;
    }
  }

  static void _restrictPermissionsBestEffort(String path) {
    if (kIsWeb || Platform.isWindows) return;
    try {
      Process.runSync('chmod', <String>['600', path]);
    } catch (_) {
      // Best-effort POSIX permission hardening; ignore on unsupported or
      // restricted environments so credential writes never fail.
    }
  }

  Future<void> _atomicWriteBytes(File target, List<int> bytes) async {
    final parent = target.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final seq = ++_tmpWriteSequence;
    final nonce = Random.secure().nextInt(1 << 20);
    final tmpFile = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}_${seq}_$nonce.tmp',
    );
    try {
      await tmpFile.create(exclusive: true);
      _restrictPermissionsBestEffort(tmpFile.path);
      await tmpFile.writeAsBytes(bytes, flush: true);
      await tmpFile.rename(target.path);
    } catch (_) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }

  Future<Uint8List?> _readMasterKeyIfValidLocked() async {
    final file = keyFile;
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (bytes.length != _keyLengthBytes) return null;
    return Uint8List.fromList(bytes);
  }

  Future<Uint8List> _getOrCreateMasterKeyLocked() async {
    final existing = await _readMasterKeyIfValidLocked();
    if (existing != null) return existing;
    final key = _randomBytes(_keyLengthBytes);
    await _atomicWriteBytes(keyFile, key);
    return key;
  }

  Future<void> _preserveCorruptedVault(Uint8List rawBytes) async {
    final target = vaultFile;
    final bak = backupFile;
    try {
      if (await bak.exists()) {
        await _atomicWriteBytes(bak, rawBytes);
        if (await target.exists()) {
          await target.delete();
        }
      } else {
        await target.rename(bak.path);
        _restrictPermissionsBestEffort(bak.path);
      }
    } on FileSystemException {
      try {
        await _atomicWriteBytes(bak, rawBytes);
      } catch (_) {}
      try {
        if (await target.exists()) {
          await target.delete();
        }
      } catch (_) {}
    }
  }

  Future<Map<String, String>> _loadEntriesLocked() async {
    final target = vaultFile;
    if (!await target.exists()) {
      return <String, String>{};
    }
    final rawBytes = await target.readAsBytes();
    final masterKey = await _readMasterKeyIfValidLocked();
    if (masterKey != null) {
      final decrypted = _decryptPayload(masterKey, rawBytes);
      if (decrypted != null) {
        return decrypted;
      }
    }
    AppLog.instance.logError(
      'macOS sandbox credential vault corrupted; preserving backup at ${backupFile.path}',
      source: 'MacosSandboxVaultBackend',
    );
    await _preserveCorruptedVault(rawBytes);
    return <String, String>{};
  }

  @override
  Future<String?> read(String key) {
    return _synchronized(() async {
      final entries = await _loadEntriesLocked();
      return entries[key];
    });
  }

  @override
  Future<void> write(String key, String value) {
    return _synchronized(() async {
      final entries = await _loadEntriesLocked();
      entries[key] = value;
      final masterKey = await _getOrCreateMasterKeyLocked();
      final payload = _encryptPayload(masterKey, entries);
      await _atomicWriteBytes(vaultFile, payload);
    });
  }

  @override
  Future<void> delete(String key) {
    return _synchronized(() async {
      if (!await vaultFile.exists()) return;
      final entries = await _loadEntriesLocked();
      if (!entries.containsKey(key)) return;
      entries.remove(key);
      final masterKey = await _getOrCreateMasterKeyLocked();
      final payload = _encryptPayload(masterKey, entries);
      await _atomicWriteBytes(vaultFile, payload);
    });
  }
}

/// Platform-native credential store backed by [MacosSandboxVaultBackend] on macOS
/// (avoiding Keychain prompts across ad-hoc signed builds), [OhosSecureStorageBackend]
/// on HarmonyOS NEXT, and [FlutterSecureStorage] elsewhere, with safe one-way
/// migration from legacy `secure_credentials.enc`.
class DefaultSecureCredentialStore implements SecureCredentialStore {
  static const String legacyFileName = 'secure_credentials.enc';
  static const String legacyBackupFileName = 'secure_credentials.enc.bak';
  static const String _legacyFormatPrefix = 'mm_sec_v1';

  @visibleForTesting
  static bool? debugUseMacosSandboxVaultOverride;

  @visibleForTesting
  static void resetTestOverrides() {
    debugUseMacosSandboxVaultOverride = null;
  }

  static bool get _shouldUseMacosSandboxVault {
    final override = debugUseMacosSandboxVaultOverride;
    if (override != null) return override;
    return !kIsWeb &&
        Platform.isMacOS &&
        !Platform.environment.containsKey('FLUTTER_TEST') &&
        !OhosRuntime.isOhos;
  }

  static SecureStorageBackend _resolveDefaultBackend(Directory? dataDirectory) {
    if (OhosRuntime.isOhos) {
      return const OhosSecureStorageBackend();
    }
    if (_shouldUseMacosSandboxVault) {
      return MacosSandboxVaultBackend(dataDirectory: dataDirectory);
    }
    return const FlutterSecureStorageBackend();
  }

  final Directory? _dataDirectory;
  final SecureStorageBackend _backend;
  final Map<String, String?> _cache = <String, String?>{};

  bool _migrated = false;
  Future<void>? _migrationInFlight;
  bool _legacyMigrationFailed = false;
  String? _legacyBackupPath;

  DefaultSecureCredentialStore({
    Directory? dataDirectory,
    SecureStorageBackend? backend,
  })  : _dataDirectory = dataDirectory,
        _backend = backend ?? _resolveDefaultBackend(dataDirectory);

  @visibleForTesting
  SecureStorageBackend get backendForTesting => _backend;

  @visibleForTesting
  static void clearTestBackends() {
    FlutterSecureStorageBackend._unmockedTestFallback.clear();
    OhosSecureStorageBackend.clearTestFallback();
  }

  /// True when a legacy `secure_credentials.enc` file existed on disk, failed decryption
  /// or parsing, and was preserved as `secure_credentials.enc.bak`.
  bool get didLegacyMigrationFail => _legacyMigrationFailed;

  /// Path to the preserved `.bak` file if legacy migration failed.
  String? get legacyBackupPath => _legacyBackupPath;

  void acknowledgeLegacyMigrationFailure() {
    _legacyMigrationFailed = false;
  }

  Future<void> ensureInitialized() => _ensureMigrated();

  static Uint8List _deriveLegacyKey(Uint8List salt) {
    final host = Platform.isAndroid || Platform.isIOS
        ? 'mobile_marco_credential_key'
        : (Platform.localHostname.isNotEmpty
            ? Platform.localHostname
            : 'desktop_marco_credential_key');
    final seed = utf8.encode('marco_movie_secure_storage_seed:$host');
    final hmac = Hmac(sha256, seed);
    return Uint8List.fromList(hmac.convert(salt).bytes);
  }

  static Uint8List _legacyKeystream(Uint8List key, Uint8List iv, int length) {
    final result = Uint8List(length);
    var offset = 0;
    var counter = 0;
    while (offset < length) {
      final counterBytes = ByteData(4)..setUint32(0, counter, Endian.big);
      final blockInput = Uint8List(iv.length + 4)
        ..setRange(0, iv.length, iv)
        ..setRange(iv.length, iv.length + 4, counterBytes.buffer.asUint8List());
      final block = Hmac(sha256, key).convert(blockInput).bytes;
      final toCopy = min(block.length, length - offset);
      result.setRange(offset, offset + toCopy, block.sublist(0, toCopy));
      offset += toCopy;
      counter++;
    }
    return result;
  }

  /// Generates a legacy `mm_sec_v1:` payload exclusively for migration tests.
  @visibleForTesting
  static String encryptLegacyPayloadForTest(Map<String, String> entries) {
    final plainText = jsonEncode(entries);
    final rand = Random.secure();
    final salt = Uint8List(16);
    final iv = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      salt[i] = rand.nextInt(256);
      iv[i] = rand.nextInt(256);
    }
    final key = _deriveLegacyKey(salt);
    final plainBytes = Uint8List.fromList(utf8.encode(plainText));
    final ks = _legacyKeystream(key, iv, plainBytes.length);
    final cipher = Uint8List(plainBytes.length);
    for (var i = 0; i < plainBytes.length; i++) {
      cipher[i] = plainBytes[i] ^ ks[i];
    }
    final macInput = Uint8List(salt.length + iv.length + cipher.length)
      ..setRange(0, salt.length, salt)
      ..setRange(salt.length, salt.length + iv.length, iv)
      ..setRange(
        salt.length + iv.length,
        salt.length + iv.length + cipher.length,
        cipher,
      );
    final tag = Uint8List.fromList(Hmac(sha256, key).convert(macInput).bytes);

    String toHex(Uint8List bytes) =>
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '$_legacyFormatPrefix:${toHex(salt)}:${toHex(iv)}:${toHex(tag)}:${toHex(cipher)}';
  }

  static Map<String, String>? _decryptLegacyEntries(Uint8List rawBytes) {
    if (rawBytes.isEmpty) return null;
    final String payload;
    try {
      payload = utf8.decode(rawBytes, allowMalformed: false);
    } on FormatException {
      return null;
    }
    final parts = payload.trim().split(':');
    if (parts.length != 5 || parts[0] != _legacyFormatPrefix) {
      return null;
    }
    try {
      Uint8List fromHex(String hex) {
        if (hex.length.isOdd) {
          throw const FormatException('Odd hex length');
        }
        final result = Uint8List(hex.length ~/ 2);
        for (var i = 0; i < result.length; i++) {
          result[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
        }
        return result;
      }

      final salt = fromHex(parts[1]);
      final iv = fromHex(parts[2]);
      final tag = fromHex(parts[3]);
      final cipher = fromHex(parts[4]);
      if (salt.isEmpty || iv.isEmpty || tag.isEmpty) {
        return null;
      }

      final key = _deriveLegacyKey(salt);
      final macInput = Uint8List(salt.length + iv.length + cipher.length)
        ..setRange(0, salt.length, salt)
        ..setRange(salt.length, salt.length + iv.length, iv)
        ..setRange(
          salt.length + iv.length,
          salt.length + iv.length + cipher.length,
          cipher,
        );
      final expectedTag = Hmac(sha256, key).convert(macInput).bytes;

      if (tag.length != expectedTag.length) return null;
      var diff = 0;
      for (var i = 0; i < tag.length; i++) {
        diff |= tag[i] ^ expectedTag[i];
      }
      if (diff != 0) return null;

      final ks = _legacyKeystream(key, iv, cipher.length);
      final plain = Uint8List(cipher.length);
      for (var i = 0; i < cipher.length; i++) {
        plain[i] = cipher[i] ^ ks[i];
      }
      final decoded = jsonDecode(utf8.decode(plain, allowMalformed: false));
      if (decoded is! Map) return null;
      return <String, String>{
        for (final entry in decoded.entries)
          entry.key.toString(): entry.value?.toString() ?? '',
      };
    } catch (e) {
      AppLog.instance.logError(
        'Legacy credential decryption failed: $e',
        source: 'SecureCredentialStore',
      );
      return null;
    }
  }

  Future<void> _ensureMigrated() {
    if (_migrated) return Future<void>.value();
    final existing = _migrationInFlight;
    if (existing != null) return existing;
    final future = _runMigration();
    _migrationInFlight = future;
    return future.whenComplete(() {
      if (identical(_migrationInFlight, future)) {
        _migrationInFlight = null;
      }
    });
  }

  Future<void> _runMigration() async {
    final dir = _dataDirectory;
    if (dir == null) {
      _migrated = true;
      return;
    }
    final legacyFile = File('${dir.path}/$legacyFileName');
    if (!await legacyFile.exists()) {
      _migrated = true;
      return;
    }

    final rawBytes = await legacyFile.readAsBytes();
    final entries = _decryptLegacyEntries(rawBytes);
    if (entries == null) {
      final bakFile = File('${dir.path}/$legacyBackupFileName');
      await _preserveLegacyAsBackup(legacyFile, bakFile, rawBytes);
      _legacyMigrationFailed = true;
      _legacyBackupPath = bakFile.path;
      _migrated = true;
      return;
    }

    // Write every legacy credential to platform secure storage BEFORE deleting old file.
    // Any write failure propagates out so `legacyFile` remains intact on disk.
    for (final entry in entries.entries) {
      if (entry.value.isNotEmpty) {
        await _backend.write(entry.key, entry.value);
        _cache[entry.key] = entry.value;
      }
    }

    if (await legacyFile.exists()) {
      await legacyFile.delete();
    }
    _migrated = true;
  }

  Future<void> _preserveLegacyAsBackup(
    File legacyFile,
    File bakFile,
    Uint8List rawBytes,
  ) async {
    try {
      if (await bakFile.exists()) {
        await bakFile.writeAsBytes(rawBytes, flush: true);
        if (await legacyFile.exists()) {
          await legacyFile.delete();
        }
      } else {
        await legacyFile.rename(bakFile.path);
      }
    } on FileSystemException {
      await bakFile.writeAsBytes(rawBytes, flush: true);
      if (await legacyFile.exists()) {
        await legacyFile.delete();
      }
    }
  }

  Future<void> _persist(String key, String? value) async {
    if (value == null) {
      await _backend.delete(key);
      _cache.remove(key);
    } else {
      await _backend.write(key, value);
      _cache[key] = value;
    }
  }

  @override
  Future<String?> read(String key) async {
    await _ensureMigrated();
    if (_cache.containsKey(key)) {
      return _cache[key];
    }
    final value = await _backend.read(key);
    if (value != null) {
      _cache[key] = value;
    }
    return value;
  }

  @override
  Future<void> write(String key, String value) async {
    await _ensureMigrated();
    await _persist(key, value);
  }

  @override
  Future<void> delete(String key) async {
    await _ensureMigrated();
    await _persist(key, null);
  }
}
