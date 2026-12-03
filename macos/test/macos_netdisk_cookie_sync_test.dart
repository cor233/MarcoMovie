import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/catpaw_host.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/desktop_python_bridge.dart';
import 'package:marco_movie/core/js_source_host.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/quark_account.dart';
import 'package:marco_movie/core/secure_credential_store.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/core/wogg_netdisk_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _syntheticQuarkCredential(String pusValue, String puusValue) {
  final accountId = sha256.convert(utf8.encode(pusValue)).toString();
  return QuarkAccountSession(
    cookie: '__pus=$pusValue; __puus=$puusValue',
    driveSt: 'synthetic_drive_st_token_001',
    accountId: accountId,
    validatedAt: DateTime.now().toUtc(),
  ).toCredential();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const flutterSecureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  late Directory tempDir;

  setUp(() async {
    DefaultSecureCredentialStore.resetTestOverrides();
    DesktopPythonBridge.updateSyncedNetdiskConfig(null, configPath: '');
    tempDir = await Directory.systemTemp.createTemp('macos_netdisk_sync_test_');
  });

  tearDown(() async {
    DefaultSecureCredentialStore.resetTestOverrides();
    DesktopPythonBridge.updateSyncedNetdiskConfig(null, configPath: '');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(flutterSecureStorageChannel, null);
    await JsSourceHost.closeAll();
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('Task 1: TMDB Configuration Storage Keys & Sandbox Vault Security', () {
    test('stores tmdbApiKey securely in MacosSandboxVaultBackend without Keychain or plaintext prefs', () async {
      final keychainCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        flutterSecureStorageChannel,
        (MethodCall call) async {
          keychainCalls.add(call.method);
          throw StateError('Keychain must never be invoked on macOS: ${call.method}');
        },
      );
      DefaultSecureCredentialStore.debugUseMacosSandboxVaultOverride = true;
      SharedPreferences.setMockInitialValues(<String, Object>{});

      final storage = await StorageService.init(dataDirectory: tempDir);
      expect(storage.tmdbApiKey, isEmpty);
      expect(storage.tmdbEnabled, isTrue);
      expect(storage.tmdbApiBaseUrl, isEmpty);
      expect(storage.tmdbImageBaseUrl, isEmpty);
      expect(storage.tmdbLanguage, 'zh-CN');
      expect(storage.isTmdbConfigured, isFalse);

      await storage.setTmdbApiKey('  tmdb_v3_synthetic_secret_987654321  ');
      await storage.setTmdbApiBaseUrl('https://tmdb-api.example/3');
      await storage.setTmdbImageBaseUrl('https://tmdb-img.example/t/p');
      await storage.setTmdbLanguage('en-US');

      expect(storage.tmdbApiKey, 'tmdb_v3_synthetic_secret_987654321');
      expect(storage.tmdbApiBaseUrl, 'https://tmdb-api.example/3');
      expect(storage.tmdbImageBaseUrl, 'https://tmdb-img.example/t/p');
      expect(storage.tmdbLanguage, 'en-US');
      expect(storage.isTmdbConfigured, isTrue);

      await storage.setTmdbEnabled(false);
      expect(storage.tmdbEnabled, isFalse);
      expect(storage.isTmdbConfigured, isFalse);
      await storage.setTmdbEnabled(true);
      expect(storage.isTmdbConfigured, isTrue);

      // Must NEVER be stored plaintext in SharedPreferences.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(StorageService.keyTmdbApiKey), isFalse);

      // Fresh StorageService instance hydrates API key cleanly from encrypted sandbox vault.
      final reloaded = await StorageService.init(dataDirectory: tempDir);
      expect(reloaded.tmdbApiKey, 'tmdb_v3_synthetic_secret_987654321');
      expect(reloaded.tmdbApiBaseUrl, 'https://tmdb-api.example/3');
      expect(reloaded.tmdbImageBaseUrl, 'https://tmdb-img.example/t/p');
      expect(reloaded.tmdbLanguage, 'en-US');
      expect(reloaded.isTmdbConfigured, isTrue);

      // Clearing resets cleanly.
      await reloaded.setTmdbApiKey('');
      await reloaded.setTmdbApiBaseUrl('');
      await reloaded.setTmdbImageBaseUrl('');
      await reloaded.setTmdbLanguage('');
      expect(reloaded.tmdbApiKey, isEmpty);
      expect(reloaded.tmdbApiBaseUrl, isEmpty);
      expect(reloaded.tmdbImageBaseUrl, isEmpty);
      expect(reloaded.tmdbLanguage, 'zh-CN');
      expect(reloaded.isTmdbConfigured, isFalse);
      expect(keychainCalls, isEmpty);
    });
  });

  group('Task 2: Netdisk Cookie Full-Source Sync, Logout Cleanup & Concrete Audit', () {
    test('syncs all 8+ drives across subscriptions, multi-depot wrappers, CatPaw disk & audit without leaking raw cookies', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final storage = await StorageService.init(dataDirectory: tempDir);

      final singleRepoRaw = jsonEncode({
        'sites': [
          {
            'key': 'wogg_map_ext',
            'name': '玩偶4K',
            'type': 3,
            'api': 'csp_WoGG',
            'ext': {'siteUrl': 'https://wogg.test', 'customFlag': true},
          },
          {
            'key': 'muou_json_str_ext',
            'name': '木偶网盘',
            'type': 3,
            'api': 'csp_Muou',
            'ext': jsonEncode({'site_urls': ['https://muou.test']}),
          },
          {
            'key': 'config_center_empty',
            'name': '云盘配置中心',
            'type': 3,
            'api': 'csp_ConfigCenter',
            'ext': '',
          },
          {
            'key': 'js_url_ext',
            'name': 'JS规则源',
            'type': 3,
            'api': 'https://scripts.example/drpy2.min.js',
            'ext': 'https://rules.example/cinema.js',
          },
          {
            'key': 'js_rel_ext',
            'name': '相对路径JS',
            'type': 3,
            'api': './js/drpy2.min.js',
            'ext': './js/local_rule.js',
          },
          {
            'key': 'cms_http',
            'name': '标准CMS',
            'type': 1,
            'api': 'https://cms.example/api.php/provide/vod',
            'ext': '',
          },
          {
            'key': 'py_spider',
            'name': 'Python蜘蛛',
            'type': 3,
            'api': 'https://scripts.example/spider.py',
            'ext': {'baseUrl': 'https://py-source.test'},
          },
        ],
      });

      final multiDepotWrapperRaw = jsonEncode({
        'urls': [
          {'name': '主仓A', 'url': 'https://depot-a.example/config.json'},
          {'name': '主仓B', 'url': 'https://depot-b.example/config.json'},
        ],
      });

      await storage.saveSubscriptions([
        SubscriptionEntry(
          id: 'sub_single',
          name: '单仓主订阅',
          url: 'https://sub-single.example/tv.json',
          rawContent: singleRepoRaw,
          siteCount: 7,
        ),
        SubscriptionEntry(
          id: 'sub_multidepot',
          name: '多仓总订阅',
          url: 'https://sub-multi.example/warehouse.json',
          format: '多仓',
          rawContent: multiDepotWrapperRaw,
          depots: const [
            CmsDepot(
              name: '主仓A',
              url: 'https://depot-a.example/config.json',
              subscriptionId: 'sub_multidepot',
            ),
            CmsDepot(
              name: '主仓B',
              url: 'https://depot-b.example/config.json',
              subscriptionId: 'sub_multidepot',
            ),
          ],
        ),
      ]);

      const quarkRawCookie = '__pus=syn_quark_pus_9001; __puus=syn_quark_puus_9002';
      const ucRawCookie = '__pus=syn_uc_pus_7777';
      const baiduRawCookie = 'BDUSS=syn_baidu_bduss_8888; STOKEN=syn_stoken_1';
      const aliRawToken = 'syn_aliyun_rt_abcdef1234567890';
      const pan115RawCookie = 'UID=115_uid_syn_1; CID=115_cid_syn_2; SEID=115_seid_3';
      const thunderRawCookie = 'xunlei_session_syn_9999';
      const tianyiRawCookie = 'COOKIE_LOGIN_USER=tianyi_syn_5555';
      const pikpakRawToken = 'pikpak_bearer_syn_6666';

      await storage.setNetdiskCred(
        'quark',
        _syntheticQuarkCredential('syn_quark_pus_9001', 'syn_quark_puus_9002'),
      );
      await storage.setNetdiskCred('uc', ucRawCookie);
      await storage.setNetdiskCred('baidu', baiduRawCookie);
      await storage.setNetdiskCred('ali', aliRawToken);
      await storage.setNetdiskCred('pan115', pan115RawCookie);
      await storage.setNetdiskCred('thunder', thunderRawCookie);
      await storage.setNetdiskCred('tianyi', tianyiRawCookie);
      await storage.setNetdiskCred('pikpak', pikpakRawToken);

      // Prepare CatPaw root with two existing adapter state directories.
      final catpawRoot = Directory('${tempDir.path}/catpaw_root');
      final stateA = Directory('${catpawRoot.path}/adapter_a/state');
      final stateB = Directory('${catpawRoot.path}/adapter_b/state');
      await stateA.create(recursive: true);
      await stateB.create(recursive: true);
      final catPawHost = CatPawHost(directory: () async => catpawRoot);

      // Before sync, audit must genuinely detect unsynced targets!
      final beforeAudit = await storage.auditNetdiskSyncCoverage(
        catPawHost: catPawHost,
      );
      expect(beforeAudit['allSynced'], isFalse);
      expect(beforeAudit['configuredDriveCount'], 8);
      final beforeSubReports =
          (beforeAudit['subscriptions'] as List).cast<Map<String, dynamic>>();
      expect(
        beforeSubReports.every((r) => r['allDrivesMatched'] == false),
        isTrue,
      );

      // Execute full sync.
      final epochBefore = CmsClient.netdiskCredentialEpochForTesting;
      final syncResult = await storage.syncNetdiskCredentialsToAllSources(
        catPawHost: catPawHost,
      );
      expect(syncResult['syncedDriveCount'], 8);
      expect(syncResult['syncedSubscriptionCount'], 2);
      expect(syncResult['syncedDepotCount'], 2);
      expect(CmsClient.netdiskCredentialEpochForTesting, greaterThan(epochBefore));

      // Verify Single Repo subscription patching & non-corruption of URL ext.
      final updatedSubs = storage.getSubscriptions();
      final subSingle = updatedSubs.firstWhere((s) => s.id == 'sub_single');
      final decodedSingle = jsonDecode(subSingle.rawContent) as Map<String, dynamic>;

      final commonConfig = decodedSingle['commonConfig'] as Map<String, dynamic>;
      expect(commonConfig['quark_cookie'], quarkRawCookie);
      expect(commonConfig['uc_cookie'], ucRawCookie);
      expect(commonConfig['baidu_cookie'], baiduRawCookie);
      expect(commonConfig['ali_token'], aliRawToken);
      expect(commonConfig['token'], aliRawToken);
      expect(commonConfig['pan115_cookie'], pan115RawCookie);
      expect(commonConfig['115_cookie'], pan115RawCookie);
      expect(commonConfig['thunder_cookie'], thunderRawCookie);
      expect(commonConfig['xunlei_cookie'], thunderRawCookie);
      expect(commonConfig['tianyi_cookie'], tianyiRawCookie);
      expect(commonConfig['cloud189_cookie'], tianyiRawCookie);
      expect(commonConfig['pikpak_token'], pikpakRawToken);

      final rootPan = decodedSingle['pan'] as Map<String, dynamic>;
      expect((rootPan['quark'] as Map)['cookie'], quarkRawCookie);
      expect((rootPan['115'] as Map)['cookie'], pan115RawCookie);
      expect((rootPan['xunlei'] as Map)['cookie'], thunderRawCookie);
      expect((rootPan['cloud189'] as Map)['cookie'], tianyiRawCookie);
      expect((rootPan['pikpak'] as Map)['token'], pikpakRawToken);

      final sites = (decodedSingle['sites'] as List).cast<Map<String, dynamic>>();
      final woggExt = sites.firstWhere((s) => s['key'] == 'wogg_map_ext')['ext']
          as Map<String, dynamic>;
      expect(woggExt['siteUrl'], 'https://wogg.test');
      expect(woggExt['customFlag'], isTrue);
      expect(woggExt['quark_cookie'], quarkRawCookie);
      expect(woggExt['xunlei_cookie'], thunderRawCookie);
      expect((woggExt['pan'] as Map)['ali']['token'], aliRawToken);

      final muouExt = jsonDecode(
        sites.firstWhere((s) => s['key'] == 'muou_json_str_ext')['ext'] as String,
      ) as Map<String, dynamic>;
      expect(muouExt['site_urls'], ['https://muou.test']);
      expect(muouExt['uc_cookie'], ucRawCookie);
      expect(muouExt['cloud189_cookie'], tianyiRawCookie);

      final cfgCenterExt = jsonDecode(
        sites.firstWhere((s) => s['key'] == 'config_center_empty')['ext'] as String,
      ) as Map<String, dynamic>;
      expect(cfgCenterExt['quark_cookie'], quarkRawCookie);
      expect(cfgCenterExt['pikpak_token'], pikpakRawToken);

      // Plain URL and relative path ext strings MUST remain 100% uncorrupted.
      expect(
        sites.firstWhere((s) => s['key'] == 'js_url_ext')['ext'],
        'https://rules.example/cinema.js',
      );
      expect(
        sites.firstWhere((s) => s['key'] == 'js_rel_ext')['ext'],
        './js/local_rule.js',
      );

      // Python Map ext gets merged cleanly while keeping baseUrl.
      final pyExt = sites.firstWhere((s) => s['key'] == 'py_spider')['ext']
          as Map<String, dynamic>;
      expect(pyExt['baseUrl'], 'https://py-source.test');
      expect(pyExt['baidu_cookie'], baiduRawCookie);

      // Multi-depot wrapper keeps urls intact while receiving commonConfig + pan.
      final subMulti = updatedSubs.firstWhere((s) => s.id == 'sub_multidepot');
      final decodedMulti = jsonDecode(subMulti.rawContent) as Map<String, dynamic>;
      expect((decodedMulti['urls'] as List).length, 2);
      expect((decodedMulti['commonConfig'] as Map)['quark_cookie'], quarkRawCookie);
      expect((decodedMulti['pan'] as Map)['tianyi']['cookie'], tianyiRawCookie);

      // Verify CatPaw root + adapter state dirs on disk.
      final diskAudit = await catPawHost.verifyNetdiskConfigOnDisk(
        storage.getConfiguredNetdiskCredentials(),
      );
      expect(diskAudit['initialized'], isTrue);
      expect(diskAudit['rootMatched'], isTrue);
      expect(diskAudit['stateDirCount'], 2);
      expect(diskAudit['matchedStateDirs'], 2);
      expect(diskAudit['mismatchedDrives'], isEmpty);

      // Newly created adapter state dir receives wexfnwconfig.json on re-sync even when creds unchanged.
      final stateC = Directory('${catpawRoot.path}/adapter_c/state');
      await stateC.create(recursive: true);
      await catPawHost.syncNetdiskConfig(storage: storage);
      final diskAuditAfterNewState = await catPawHost.verifyNetdiskConfigOnDisk(
        storage.getConfiguredNetdiskCredentials(),
      );
      expect(diskAuditAfterNewState['stateDirCount'], 3);
      expect(diskAuditAfterNewState['matchedStateDirs'], 3);
      expect(diskAuditAfterNewState['mismatchedDrives'], isEmpty);

      // Verify DesktopPythonBridge sanitized environment includes MARCOMOVIE_NETDISK_CONFIG
      // and blocks unsafe interpreter/linker env overrides.
      final pyEnv = DesktopPythonBridge.buildSanitizedEnvironmentForTesting(
        '/usr/bin/python3',
        extraEnv: const {
          'MARCOMOVIE_CUSTOM_TAG': 'ok',
          'PYTHONPATH': '/malicious/path',
          'LD_PRELOAD': '/malicious/lib.so',
          'DYLD_INSERT_LIBRARIES': '/malicious/lib.dylib',
        },
        includeNetdiskConfig: true,
      );
      expect(pyEnv['MARCOMOVIE_NETDISK_CONFIG'], isNotNull);
      final decodedPyEnv =
          jsonDecode(pyEnv['MARCOMOVIE_NETDISK_CONFIG']!) as Map<String, dynamic>;
      expect(decodedPyEnv['quark_cookie'], quarkRawCookie);
      expect(pyEnv['MARCOMOVIE_CUSTOM_TAG'], 'ok');
      expect(pyEnv.containsKey('PYTHONPATH'), isFalse);
      expect(pyEnv.containsKey('LD_PRELOAD'), isFalse);
      expect(pyEnv.containsKey('DYLD_INSERT_LIBRARIES'), isFalse);

      // Verify real audit engine passes 100% and NEVER leaks any raw cookie/token!
      final afterAudit = await storage.auditNetdiskSyncCoverage(
        catPawHost: catPawHost,
      );
      expect(afterAudit['allSynced'], isTrue);
      expect(afterAudit['configuredDriveCount'], 8);
      expect(afterAudit['subscriptionCount'], 2);
      expect(afterAudit['syncedSubscriptionCount'], 2);
      expect(afterAudit['activeSiteCount'], 7);
      expect(afterAudit['verifiedSiteCount'], 7);
      expect(afterAudit['snapshotMatched'], isTrue);

      final engines = (afterAudit['engines'] as List).cast<Map<String, dynamic>>();
      expect(
        engines.map((e) => e['engine']),
        containsAll([
          'catpaw',
          'js_drpy',
          'python',
          'wogg_netdisk',
          'csp_rule',
          'cms_t4',
          'cloud_playback',
        ]),
      );

      final drives = (afterAudit['drives'] as List).cast<Map<String, dynamic>>();
      final quarkDriveReport = drives.firstWhere((d) => d['drive'] == 'quark');
      expect(quarkDriveReport['configured'], isTrue);
      expect(
        quarkDriveReport['maskedPreview'] as String,
        matches(RegExp(r'^\d+ chars · #[0-9a-f]{6}$')),
      );

      final auditSerialized = jsonEncode(afterAudit);
      for (final secret in [
        quarkRawCookie,
        'syn_quark_pus_9001',
        ucRawCookie,
        baiduRawCookie,
        aliRawToken,
        pan115RawCookie,
        thunderRawCookie,
        tianyiRawCookie,
        pikpakRawToken,
      ]) {
        expect(
          auditSerialized,
          isNot(contains(secret)),
          reason: 'Audit payload must NEVER leak raw secret: $secret',
        );
      }

      // Lazy CatPaw audit message when runtime has not been initialized yet.
      final lazyHost = CatPawHost();
      final lazyAudit = await storage.auditNetdiskSyncCoverage(
        catPawHost: lazyHost,
      );
      expect(lazyAudit['catpawStatus'], '按需懒加载，首次调用脚本源时自动写入');
      expect(lazyAudit['allSynced'], isTrue);

      // Logout/clear two drives -> stale tokens MUST disappear from every subscription & disk!
      await storage.setNetdiskCred('uc', '');
      await storage.setNetdiskCred('pikpak', '');
      await storage.syncNetdiskCredentialsToAllSources(catPawHost: catPawHost);

      final subsAfterLogout = storage.getSubscriptions();
      for (final sub in subsAfterLogout) {
        expect(sub.rawContent, isNot(contains(ucRawCookie)));
        expect(sub.rawContent, isNot(contains(pikpakRawToken)));
      }
      final afterLogoutDisk = await catPawHost.verifyNetdiskConfigOnDisk(
        storage.getConfiguredNetdiskCredentials(),
      );
      expect(afterLogoutDisk['rootMatched'], isTrue);
      expect(afterLogoutDisk['matchedStateDirs'], 3);
      expect(afterLogoutDisk['mismatchedDrives'], isEmpty);

      final diskJson = jsonDecode(
        await File('${catpawRoot.path}/wexfnwconfig.json').readAsString(),
      ) as Map<String, dynamic>;
      expect(diskJson['uc_cookie'], isEmpty);
      expect(diskJson['pikpak_token'], isEmpty);
      expect(diskJson['quark_cookie'], quarkRawCookie);

      final auditAfterLogout = await storage.auditNetdiskSyncCoverage(
        catPawHost: catPawHost,
      );
      expect(auditAfterLogout['allSynced'], isTrue);
      expect(auditAfterLogout['configuredDriveCount'], 6);
    });

    test('injectNetdiskCredentialsIntoRawConfig merges live cookies into newly loaded multi-depot child configs with JSON comments', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final storage = await StorageService.init(dataDirectory: tempDir);
      await storage.setNetdiskCred('uc', '__pus=child_depot_uc_token');
      await storage.setNetdiskCred('thunder', 'thunder_child_cookie_888');
      await storage.setNetdiskCred('yidong', 'yidong_child_cookie_999');

      const childDepotRaw = '''
      {
        // Multi-depot child repo config
        "sites": [
          {"key": "child_pan", "name": "子仓网盘", "type": 3, "api": "csp_Zhizhen", "ext": {"siteUrl": "https://child.test"}},
          {"key": "child_url", "name": "子仓链接源", "type": 3, "api": "https://child.example/spider.js", "ext": "https://child.example/rule.json"}
        ]
      }
      ''';

      final injected = storage.injectNetdiskCredentialsIntoRawConfig(childDepotRaw);
      expect(injected, isNotNull);
      final decoded = jsonDecode(injected!) as Map<String, dynamic>;
      expect((decoded['commonConfig'] as Map)['uc_cookie'], '__pus=child_depot_uc_token');
      expect((decoded['commonConfig'] as Map)['xunlei_cookie'], 'thunder_child_cookie_888');
      expect((decoded['commonConfig'] as Map)['139_cookie'], 'yidong_child_cookie_999');
      expect((decoded['pan'] as Map)['139']['cookie'], 'yidong_child_cookie_999');

      final sites = (decoded['sites'] as List).cast<Map<String, dynamic>>();
      final childPanExt = sites[0]['ext'] as Map<String, dynamic>;
      expect(childPanExt['siteUrl'], 'https://child.test');
      expect(childPanExt['uc_cookie'], '__pus=child_depot_uc_token');
      expect(childPanExt['xunlei_cookie'], 'thunder_child_cookie_888');
      expect(sites[1]['ext'], 'https://child.example/rule.json');

      // WoggNetdiskAdapter reads fallback credentials across all 10 drives & aliases.
      final extracted = WoggNetdiskAdapter.extractNetdiskCredentials(childPanExt);
      expect(extracted['uc'], '__pus=child_depot_uc_token');
      expect(extracted['thunder'], 'thunder_child_cookie_888');
      expect(extracted['yidong'], 'yidong_child_cookie_999');
    });

    test('JsSourceHost exposes netdiskConfig via globalThis.__MARCO_NETDISK_CONFIG__, local.get, and ENV.get', () async {
      const spiderJs = r'''
        export default {
          init(ext) { this.ext = ext; },
          home() {
            return JSON.stringify({
              list: [{
                vod_id: 'nd1',
                vod_name: [
                  globalThis.__MARCO_NETDISK_CONFIG__?.quark_cookie || '',
                  local.get('pan', 'xunlei_cookie'),
                  ENV.get('ali_token'),
                  local.get('pan', '139_cookie'),
                ].join('|'),
              }],
            });
          },
        };
      ''';

      final raw = await JsSourceHost.invoke(
        entry: 'https://scripts.example/netdisk_probe.mjs',
        modules: const {'https://scripts.example/netdisk_probe.mjs': spiderJs},
        method: 'home',
        arguments: const [false],
        netdiskConfig: const {
          'pan': {
            'quark': {'cookie': '__pus=q_js_1'},
            'thunder': {'cookie': 'th_js_2'},
            'xunlei': {'cookie': 'th_js_2'},
            'ali': {'token': 'ali_js_token_33333333'},
            'yidong': {'cookie': 'yd_js_44444444'},
            '139': {'cookie': 'yd_js_44444444'},
          },
          'quark_cookie': '__pus=q_js_1',
          'xunlei_cookie': 'th_js_2',
          'ali_token': 'ali_js_token_33333333',
          '139_cookie': 'yd_js_44444444',
        },
      );
      final parsed = jsonDecode(raw) as Map<String, dynamic>;
      final title = ((parsed['list'] as List).single as Map)['vod_name'];
      expect(title, '__pus=q_js_1|th_js_2|ali_js_token_33333333|yd_js_44444444');
    });
  });
}
