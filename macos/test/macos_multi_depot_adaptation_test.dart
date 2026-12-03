import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/cms_parser.dart';
import 'package:marco_movie/core/macos_headless_core.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/secure_credential_store.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/core/wogg_netdisk_adapter.dart';

String _bytesToHex(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

String _encodeTvBoxHexAesPayload(String plainJson, {String key = 'nanfengkey'}) {
  final keyBytes = Uint8List(16);
  final rawKey = utf8.encode(key);
  for (var i = 0; i < 16; i++) {
    keyBytes[i] = i < rawKey.length ? rawKey[i] : 0x30;
  }
  const ivAscii = '1234567890123'; // 13-byte IV suffix per TVBox 2423 format
  final ivBytes = Uint8List(16);
  final rawIv = utf8.encode(ivAscii);
  for (var i = 0; i < 16; i++) {
    ivBytes[i] = i < rawIv.length ? rawIv[i] : 0x30;
  }
  final cipher = CmsParser.aes128CbcEncrypt(
    Uint8List.fromList(utf8.encode(plainJson)),
    keyBytes,
    ivBytes,
  );
  final headerHex = _bytesToHex(utf8.encode('\$#$key#\$'));
  final cipherHex = _bytesToHex(cipher);
  final ivHex = _bytesToHex(utf8.encode(ivAscii));
  return '$headerHex$cipherHex$ivHex';
}

Future<Map<String, dynamic>> _invokeRpc(
  MacosHeadlessCoreBridge bridge,
  String method, [
  Map<String, dynamic> args = const <String, dynamic>{},
]) async {
  final raw = await bridge.dispatchJson(method, jsonEncode(args));
  return jsonDecode(raw) as Map<String, dynamic>;
}

Future<StorageService> _makeStorage() async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  return StorageService.init(
    fileStore: InMemoryStorageFileStore(),
    secureStore: InMemorySecureCredentialStore(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('macOS Pure Native Multi-Depot (/tv/dc style) Adaptation', () {
    test(
      'WoggNetdiskAdapter supports multi-depot 4K netdisk aliases, Base64 site_urls, commonConfig, and token delimiters',
      () {
        final b64Duopan = base64Encode(
          utf8.encode(
            jsonEncode({
              'site_urls': [
                'https://labi-a.example',
                'https://labi-b.example',
              ],
              'url_key': 'Duopan4',
            }),
          ),
        );
        final b64Gege = base64Encode(
          utf8.encode(
            jsonEncode({
              'site_urls': ['https://wogg-mirror.example'],
              'token': '',
            }),
          ),
        );

        final configuredCases = <CmsSite>[
          const CmsSite(
            key: 'mipan_zz',
            name: '臻臻4K',
            type: 3,
            api: 'csp_MIPan',
            ext: '{"site":["https://zz4k.example"]}',
          ),
          CmsSite(
            key: 'duopan_b64',
            name: '蜡笔4K',
            type: 3,
            api: 'csp_Duopan',
            ext: b64Duopan,
          ),
          CmsSite(
            key: 'gege_b64',
            name: '玩偶4K',
            type: 3,
            api: 'csp_Gege',
            ext: b64Gege,
          ),
          const CmsSite(
            key: 'fourkzn_tokens',
            name: '4K指南',
            type: 3,
            api: 'csp_FourKZN',
            ext:
                r'https://cfg.example/tokenm.json$$$https://4kzn.example/$$$noproxy',
          ),
          const CmsSite(
            key: 'fourkzn_common',
            name: '4K指南配置',
            type: 3,
            api: 'csp_FourKZN',
            ext: '{"commonConfig":"https://cfg.example/peizhi.json"}',
          ),
          const CmsSite(
            key: 'fishcloud_muou',
            name: '木偶4K',
            type: 3,
            api: 'csp_FishCloud',
            ext: '{"site":["https://muou4k.example"]}',
          ),
        ];

        for (final site in configuredCases) {
          expect(
            WoggNetdiskAdapter.supports(site),
            isTrue,
            reason: '${site.name} (${site.api}) should be supported',
          );
          expect(
            site.supported,
            isTrue,
            reason: '${site.name} (${site.api}) capabilityStatus should be ok',
          );
        }

        const unconfiguredKkPan = CmsSite(
          key: 'kkpan_empty',
          name: '卡卡4K',
          type: 3,
          api: 'csp_KKPan',
          ext: '',
        );
        expect(WoggNetdiskAdapter.supports(unconfiguredKkPan), isFalse);
        expect(unconfiguredKkPan.supported, isFalse);
      },
    );

    test(
      'importConfig skips dead/error/Android-only early sub-depots, parses unescaped control chars & hex AES, and supports switchDepot + mergeDepots + refresh failover',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final storage = await StorageService.init(
          fileStore: InMemoryStorageFileStore(),
          secureStore: InMemorySecureCredentialStore(),
        );

        var warehouseHasExtraDepot = false;
        var depot3Offline = false;

        final b64Ext = base64Encode(
          utf8.encode('{"site_urls":["https://duopan.example"]}'),
        );

        final hexAesSubDepot = _encodeTvBoxHexAesPayload(
          jsonEncode({
            'sites': [
              {
                'key': 'nf_vod',
                'name': '南风秒播',
                'type': 1,
                'api': 'https://nf-vod.example/api.php/provide/vod',
              },
            ],
          }),
        );

        final client = CmsClient(
          client: MockClient((req) async {
            final path = req.url.path;
            if (path == '/tv/dc') {
              final urls = <Map<String, String>>[
                {'name': '坏仓404', 'url': 'https://hub.example/tv/sepd'},
                {'name': '坏仓错误JSON', 'url': 'https://hub.example/tv/dl'},
                {'name': '纯安卓JAR仓', 'url': 'https://hub.example/tv/jaronly'},
                {'name': '主力多源仓', 'url': 'https://hub.example/tv/main'},
                {'name': '南风加密仓', 'url': 'https://hub.example/tv/nf'},
                {'name': '相对路径动漫仓', 'url': 'sub/dmc'},
                if (warehouseHasExtraDepot)
                  {'name': '新增短剧仓', 'url': 'https://hub.example/tv/dj'},
              ];
              return http.Response.bytes(
                utf8.encode(jsonEncode({'urls': urls})),
                200,
                headers: const {'content-type': 'text/html; charset=utf-8'},
              );
            }
            if (path == '/tv/sepd') {
              return http.Response('404: Not Found', 200);
            }
            if (path == '/tv/dl') {
              return http.Response(
                '{"error":"Could not resolve: dead-upstream.example"}',
                200,
              );
            }
            if (path == '/tv/jaronly') {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'spider': './custom.jar;md5;0123456789abcdef0123456789abcdef',
                    'sites': [
                      {
                        'key': 'only_jar',
                        'name': '安卓专属插件',
                        'type': 3,
                        'api': 'csp_CustomAndroidOnlyDex',
                      },
                    ],
                  }),
                ),
                200,
              );
            }
            if (path == '/tv/main') {
              if (depot3Offline) {
                return http.Response('请求地址：http://dead.example 请求错误：超时', 200);
              }
              // Intentionally includes raw unescaped \t and \n inside JSON string literal (like real /tv/et)
              final lenientJson =
                  '{\n'
                  '  "spider": "./jar.png;md5;abcdef0123456789abcdef0123456789",\n'
                  '  "sites": [\n'
                  '    {"key": "notice_1", "name": "🐮【免费分享】🐮", "type": 3, "api": "csp_Douban"},\n'
                  '    {"key": "cfg_center", "name": "⚙️配置┃中心", "type": 3, "api": "csp_Config"},\n'
                  '    {"key": "main_vod", "name": "主力秒播", "type": 1, "api": "https://vod-main.example/api.php/provide/vod"},\n'
                  '    {"key": "mipan_4k", "name": "臻臻4K", "type": 3, "api": "csp_MIPan", "ext": {"site": ["https://mipan.example"]}},\n'
                  '    {"key": "duopan_4k", "name": "蜡笔4K", "type": 3, "api": "csp_Duopan", "ext": "$b64Ext"}\n'
                  '  ],\n'
                  '  "lives": [\n'
                  '    {"name": "电视直播", "type": 0, "url": "https://live.example/tv.txt\t\n"}\n'
                  '  ]\n'
                  '}';
              return http.Response.bytes(
                utf8.encode(lenientJson),
                200,
                headers: const {'content-type': 'text/plain; charset=utf-8'},
              );
            }
            if (path == '/tv/nf') {
              return http.Response(hexAesSubDepot, 200);
            }
            if (path == '/tv/sub/dmc') {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'sites': [
                      {
                        'key': 'dmc_xbpq',
                        'name': '动漫巴士',
                        'type': 3,
                        'api': 'csp_XBPQ',
                        'ext': {'主页url': 'https://dmc.example'},
                      },
                    ],
                  }),
                ),
                200,
              );
            }
            if (path == '/tv/dj') {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'sites': [
                      {
                        'key': 'dj_xbpq',
                        'name': '爱看短剧',
                        'type': 3,
                        'api': 'csp_XBPQ',
                        'ext': {'主页url': 'https://dj.example'},
                      },
                    ],
                  }),
                ),
                200,
              );
            }
            if (req.url.host == 'vod-main.example') {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'code': 1,
                    'list': [
                      {
                        'vod_id': '101',
                        'vod_name': '主力测试影片',
                        'vod_pic': 'https://img.example/101.jpg',
                        'vod_play_from': 'm3u8',
                        'vod_play_url': '第1集\$https://cdn.example/101.m3u8',
                      },
                    ],
                  }),
                ),
                200,
              );
            }
            if (req.url.host == 'nf-vod.example') {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'code': 1,
                    'list': [
                      {
                        'vod_id': '202',
                        'vod_name': '南风测试影片',
                        'vod_pic': 'https://img.example/202.jpg',
                        'vod_play_from': 'm3u8',
                        'vod_play_url': '第1集\$https://cdn.example/202.m3u8',
                      },
                    ],
                  }),
                ),
                200,
              );
            }
            return http.Response('Not Found', 404);
          }),
        );

        final events = <Map<String, dynamic>>[];
        final prefs = await SharedPreferences.getInstance();
        final bridge = await MacosHeadlessCoreBridge.start(
          storage: storage,
          client: client,
          prefs: prefs,
          bindChannel: false,
          eventSink: (jsonStr) {
            events.add(jsonDecode(jsonStr) as Map<String, dynamic>);
          },
        );
        addTearDown(() async {
          await bridge.dispose();
        });

        // 1. Import /tv/dc multi-depot: skips 404 (#0), error JSON (#1), and Android-only JAR (#2),
        // landing on '主力多源仓' (#3) while keeping all 6 depots in the directory!
        final importEnv = await _invokeRpc(bridge, 'importConfig', {
          'url': 'https://hub.example/tv/dc',
        });
        expect(importEnv['ok'], isTrue, reason: '${importEnv['error']}');
        final snap1 = importEnv['data'] as Map<String, dynamic>;
        expect(snap1['activeDepotName'], '主力多源仓');
        expect(snap1['activeDepotUrl'], 'https://hub.example/tv/main');
        final depots1 = (snap1['depots'] as List).cast<Map<String, dynamic>>();
        expect(depots1.length, 6);
        expect(
          depots1.last['url'],
          'https://hub.example/tv/sub/dmc',
          reason: 'Extensionless relative sub-depot path sub/dmc must resolve cleanly',
        );

        final subs1 =
            (snap1['subscriptions'] as List).cast<Map<String, dynamic>>();
        expect(subs1.single['format'], '多仓');
        expect(subs1.single['warehouseUrl'], 'https://hub.example/tv/dc');
        final subId = subs1.single['id'] as String;
        for (final d in (subs1.single['depots'] as List).cast<Map<String, dynamic>>()) {
          expect(d['subscriptionId'], subId);
        }

        // Utility banner row '🐮【免费分享】🐮' is filtered from picker sites, and '⚙️配置┃中心' is skipped for default selection!
        final sites1 = (snap1['sites'] as List).cast<Map<String, dynamic>>();
        expect(sites1.any((s) => (s['name'] as String).contains('免费分享')), isFalse);
        expect(snap1['selectedSiteKey'], 'main_vod');
        expect(
          sites1.firstWhere((s) => s['key'] == 'mipan_4k')['supported'],
          isTrue,
        );
        expect(
          sites1.firstWhere((s) => s['key'] == 'duopan_4k')['supported'],
          isTrue,
        );

        // 2. Switch to dead sub-depot #0 ('坏仓404'): fails cleanly & keeps current working depot intact
        final badSwitchEnv = await _invokeRpc(bridge, 'switchDepot', {
          'subscriptionId': subId,
          'depotName': '坏仓404',
          'depotUrl': 'https://hub.example/tv/sepd',
        });
        expect(badSwitchEnv['ok'], isFalse);
        expect(badSwitchEnv['error'].toString(), contains('失效'));
        final bootAfterBad =
            (await _invokeRpc(bridge, 'bootstrap'))['data'] as Map<String, dynamic>;
        expect(bootAfterBad['activeDepotName'], '主力多源仓');
        expect(bootAfterBad['activeDepotUrl'], 'https://hub.example/tv/main');

        // 3. Switch to encrypted 2423... hex AES sub-depot ('南风加密仓')
        final nfSwitchEnv = await _invokeRpc(bridge, 'switchDepot', {
          'subscriptionId': subId,
          'depotName': '南风加密仓',
          'depotUrl': 'https://hub.example/tv/nf',
        });
        expect(nfSwitchEnv['ok'], isTrue, reason: '${nfSwitchEnv['error']}');
        final snap2 = nfSwitchEnv['data'] as Map<String, dynamic>;
        expect(snap2['activeDepotName'], '南风加密仓');
        expect(snap2['activeDepotUrl'], 'https://hub.example/tv/nf');
        expect((snap2['depots'] as List).length, 6);
        expect(
          ((snap2['subscriptions'] as List).single as Map<String, dynamic>)['name'],
          '南风加密仓',
        );

        // 4. Switch back to '主力多源仓', then simulate outer /tv/dc adding a 7th depot while '主力多源仓' goes offline:
        // refreshSubscriptions syncs 7 depots from warehouseUrl and fails over to '南风加密仓'!
        await _invokeRpc(bridge, 'switchDepot', {
          'subscriptionId': subId,
          'depotName': '主力多源仓',
          'depotUrl': 'https://hub.example/tv/main',
        });
        warehouseHasExtraDepot = true;
        depot3Offline = true;

        final refreshEnv = await _invokeRpc(bridge, 'refreshSubscriptions', {
          'subscriptionId': subId,
        });
        expect(refreshEnv['ok'], isTrue, reason: '${refreshEnv['error']}');
        final refreshData = refreshEnv['data'] as Map<String, dynamic>;
        expect(refreshData['refreshedCount'], 1);
        final snap3 = refreshData['snapshot'] as Map<String, dynamic>;
        expect((snap3['depots'] as List).length, 7);
        expect(snap3['activeDepotName'], '南风加密仓');
        expect(snap3['activeDepotUrl'], 'https://hub.example/tv/nf');

        // 5. Selective batch mergeDepots: 1 dead depot + 2 valid depots -> imports 2 grouped subscriptions & supports cross-depot search!
        depot3Offline = false;
        final mergeEnv = await _invokeRpc(bridge, 'mergeDepots', {
          'depots': [
            {'name': '坏仓404', 'url': 'https://hub.example/tv/sepd'},
            {'name': '主力多源仓', 'url': 'https://hub.example/tv/main'},
            {'name': '相对路径动漫仓', 'url': 'https://hub.example/tv/sub/dmc'},
          ],
        });
        expect(mergeEnv['ok'], isTrue, reason: '${mergeEnv['error']}');
        final mergeData = mergeEnv['data'] as Map<String, dynamic>;
        expect(mergeData['importedCount'], 2);
        expect(mergeData['failedCount'], 1);
        final snap4 = mergeData['snapshot'] as Map<String, dynamic>;
        final mergedSites =
            (snap4['sites'] as List).cast<Map<String, dynamic>>();
        expect(
          mergedSites.any(
            (s) => s['name'] == '主力秒播' && s['group'] == '主力多源仓',
          ),
          isTrue,
        );
        expect(
          mergedSites.any(
            (s) => s['name'] == '动漫巴士' && s['group'] == '相对路径动漫仓',
          ),
          isTrue,
        );

        // Cross-depot Global Search hits both '南风秒播' and '主力秒播'!
        events.clear();
        final searchEnv = await _invokeRpc(bridge, 'searchStart', {
          'searchId': 'multi_depot_s1',
          'keyword': '测试',
        });
        expect(searchEnv['ok'], isTrue);
        for (var i = 0; i < 40; i++) {
          if (events.any((e) => e['event'] == 'searchDone')) break;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        final batchSiteNames = events
            .where((e) => e['event'] == 'searchBatch')
            .map((e) => (e['payload'] as Map<String, dynamic>)['siteName'])
            .toSet();
        expect(batchSiteNames, containsAll(<String>['主力秒播', '南风秒播']));
      },
    );

    test(
      'resolvePoster, resolveHeroBackdrop, and Douban/TVBox @Referer posterHeaders work end-to-end',
      () async {
        int resolverCalls = 0;
        final fakeJpegBytes = Uint8List.fromList(<int>[
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          ...List<int>.filled(512, 0x42),
          0xFF,
          0xD9,
        ]);

        final client = CmsClient(
          client: MockClient((req) async {
            if (req.url.host == 'vod-poster.example') {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'class': [
                      {'type_id': 1, 'type_name': '剧集'},
                    ],
                    'list': [
                      {
                        'vod_id': 101,
                        'vod_name': '漫长的季节',
                        'vod_pic':
                            'https://img3.doubanio.com/view/photo/s_ratio_poster/public/p28912345.jpg',
                        'vod_remarks': '全12集',
                      },
                      {
                        'vod_id': 102,
                        'vod_name': '繁花',
                        'vod_pic':
                            'https://pic.example/fanhua.jpg@Referer=https://origin.example/@User-Agent=MozillaTest/1.0',
                        'vod_remarks': '4K',
                      },
                    ],
                  }),
                ),
                200,
              );
            }
            return http.Response('not found', 404);
          }),
        );

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final storage = await StorageService.init(
          fileStore: InMemoryStorageFileStore(),
          secureStore: InMemorySecureCredentialStore(),
        );
        final bridge = await MacosHeadlessCoreBridge.start(
          storage: storage,
          client: client,
          prefs: prefs,
          bindChannel: false,
          posterBytesResolver: ({
            required url,
            required title,
            required year,
            required videoId,
            required siteKey,
            required preferHd,
            required isLandscape,
          }) async {
            resolverCalls++;
            expect(title, isNotEmpty);
            return fakeJpegBytes;
          },
        );
        addTearDown(() async {
          await bridge.dispose();
        });

        final importRes = await _invokeRpc(bridge, 'importConfig', {
          'rawText': jsonEncode({
            'sites': [
              {
                'key': 'poster_vod',
                'name': '海报测试源',
                'type': 1,
                'api': 'https://vod-poster.example/api.php/provide/vod',
              },
            ],
          }),
        });
        expect(importRes['ok'], isTrue, reason: '${importRes['error']}');

        // 1. Verify fetchHome populates Douban Referer/Cookie & TVBox @Referer posterHeaders
        final homeEnv = await _invokeRpc(bridge, 'fetchHome', {
          'siteKey': 'poster_vod',
          'forceRefresh': true,
        });
        expect(homeEnv['ok'], isTrue, reason: '${homeEnv['error']}');
        final homeData = homeEnv['data'] as Map<String, dynamic>;
        final videos = ((homeData['listing'] as Map<String, dynamic>)['videos']
                as List)
            .cast<Map<String, dynamic>>();
        expect(videos, hasLength(2));
        final doubanHeaders =
            (videos[0]['posterHeaders'] as Map).cast<String, dynamic>();
        expect(doubanHeaders['Referer'], 'https://movie.douban.com/');
        expect(doubanHeaders['Cookie'], startsWith('bid='));

        final tvboxHeaders =
            (videos[1]['posterHeaders'] as Map).cast<String, dynamic>();
        expect(tvboxHeaders['Referer'], 'https://origin.example/');
        expect(tvboxHeaders['User-Agent'], 'MozillaTest/1.0');

        // Clear any prior cached poster files before testing disk cache hit
        await _invokeRpc(bridge, 'cacheClear', {'scope': 'poster'});

        // 2. Verify empty-URL Curated seed poster resolves via title & caches to disk
        final p1 = await _invokeRpc(bridge, 'resolvePoster', {
          'url': '',
          'title': '漫长的季节',
          'year': '2023',
          'videoId': 'curated:cn:1',
          'preferHd': true,
        });
        expect(p1['ok'], isTrue);
        final path1 = (p1['data'] as Map<String, dynamic>)['filePath'] as String;
        expect(path1, isNotEmpty);
        expect(File(path1).existsSync(), isTrue);
        expect(resolverCalls, 1);

        // Second call hits deterministic disk cache without re-running resolver
        final p2 = await _invokeRpc(bridge, 'resolvePoster', {
          'url': '',
          'title': '漫长的季节',
          'year': '2023',
          'videoId': 'curated:cn:1',
          'preferHd': true,
        });
        expect((p2['data'] as Map<String, dynamic>)['filePath'], path1);
        expect(resolverCalls, 1);

        // 3. Verify 16:9 Hero Backdrop resolution
        final heroEnv = await _invokeRpc(bridge, 'resolveHeroBackdrop', {
          'url': '',
          'title': '沙丘2',
          'year': '2024',
          'videoId': 'curated:rt:1',
        });
        expect(heroEnv['ok'], isTrue);
        final heroPath =
            (heroEnv['data'] as Map<String, dynamic>)['filePath'] as String;
        expect(heroPath, isNotEmpty);
        expect(heroPath, contains('hero_'));
        expect(File(heroPath).existsSync(), isTrue);
      },
    );

    test(
      'curated recommendation click resolves against user sources and never crashes with empty host URI',
      () async {
        final storage = await _makeStorage();
        final prefs = await SharedPreferences.getInstance();

        final client = CmsClient(
          client: MockClient((req) async {
            if (req.url.host == 'vod-curated.example') {
              final ac = req.url.queryParameters['ac'] ?? '';
              final wd = req.url.queryParameters['wd'] ?? '';
              if (wd.contains('漫长的季节')) {
                return http.Response.bytes(
                  utf8.encode(
                    jsonEncode({
                      'code': 1,
                      'list': [
                        {
                          'vod_id': '8899',
                          'vod_name': '漫长的季节',
                          'vod_year': '2023',
                          'vod_pic': 'https://img.example/longseason.jpg',
                        },
                      ],
                    }),
                  ),
                  200,
                );
              }
              if (ac == 'detail' && req.url.queryParameters['ids'] == '8899') {
                return http.Response.bytes(
                  utf8.encode(
                    jsonEncode({
                      'code': 1,
                      'list': [
                        {
                          'vod_id': '8899',
                          'vod_name': '漫长的季节',
                          'vod_year': '2023',
                          'vod_pic': 'https://img.example/longseason.jpg',
                          'vod_play_from': '蓝光线路',
                          'vod_play_url': '第1集\$https://cdn.example/ls-1.m3u8#第2集\$https://cdn.example/ls-2.m3u8',
                        },
                      ],
                    }),
                  ),
                  200,
                );
              }
              return http.Response.bytes(
                utf8.encode(jsonEncode({'code': 1, 'list': []})),
                200,
              );
            }
            return http.Response('Not Found', 404);
          }),
        );

        final bridge = await MacosHeadlessCoreBridge.start(
          storage: storage,
          client: client,
          prefs: prefs,
          bindChannel: false,
        );
        addTearDown(() async => bridge.dispose());

        await _invokeRpc(bridge, 'importConfig', {
          'rawText': jsonEncode({
            'sites': [
              {
                'key': 'curated_test_vod',
                'name': '极速资源',
                'type': 1,
                'api': 'https://vod-curated.example/api.php/provide/vod',
              },
            ],
          }),
        });

        // 1. Clicking curated recommendation whose title exists in user's source resolves playable lines!
        final hitEnv = await _invokeRpc(bridge, 'fetchDetail', {
          'siteKey': '__curated_discovery__',
          'videoId': 'curated:cn_hot:37813694',
          'title': '漫长的季节',
          'poster': 'https://img.example/poster.jpg',
          'remarks': '豆瓣 9.4',
          'resolveCurated': true,
        });
        expect(hitEnv['ok'], isTrue, reason: '${hitEnv['error']}');
        final hitData = hitEnv['data'] as Map<String, dynamic>;
        expect(hitData['siteKey'], 'curated_test_vod');
        final hitVideo = hitData['video'] as Map<String, dynamic>;
        final lines = (hitVideo['lines'] as List).cast<Map<String, dynamic>>();
        expect(lines, isNotEmpty);
        expect((lines.first['episodes'] as List).length, 2);

        // 2. Clicking curated recommendation NOT present in any user source returns clean warning (no URI exception!)
        final missEnv = await _invokeRpc(bridge, 'fetchDetail', {
          'siteKey': '__curated_discovery__',
          'videoId': 'curated:cn_hot:99999999',
          'title': '不存在的冷门电影XYZ',
          'poster': '',
          'remarks': '豆瓣 8.0',
          'resolveCurated': true,
        });
        expect(missEnv['ok'], isTrue, reason: '${missEnv['error']}');
        final missVideo = (missEnv['data'] as Map<String, dynamic>)['video'] as Map<String, dynamic>;
        expect((missVideo['lines'] as List), isEmpty);
        expect((missVideo['sourceWarnings'] as List), isNotEmpty);
      },
    );

    test(
      'expanded 10 cloud drives save credentials and netdiskSyncToAllSources syncs into source & multi-depot config centers',
      () async {
        final storage = await _makeStorage();
        final prefs = await SharedPreferences.getInstance();
        final client = CmsClient(
          client: MockClient((req) async => http.Response('Not Found', 404)),
        );
        final bridge = await MacosHeadlessCoreBridge.start(
          storage: storage,
          client: client,
          prefs: prefs,
          bindChannel: false,
        );
        addTearDown(() async => bridge.dispose());

        await _invokeRpc(bridge, 'importConfig', {
          'rawText': jsonEncode({
            'sites': [
              {
                'key': 'cfg_center',
                'name': '配置中心',
                'type': 3,
                'api': 'csp_Config',
                'ext': '{}',
              },
              {
                'key': 'py_spider',
                'name': 'Python 极速源',
                'type': 3,
                'api': 'https://scripts.example/spiders/movie.py',
                'ext': jsonEncode({'pan115_cookie': '', 'guangya_cookie': ''}),
              },
              {
                'key': 'hipy_spider',
                'name': 'HiPy 扩展源',
                'type': 3,
                'api': 'csp_hipy',
                'ext': 'https://scripts.example/hipy/demo.py',
              },
            ],
          }),
        });

        // Verify .py & hipy sources are recognized as supported Python sources
        final cfg = storage.loadSavedConfig()!;
        final pySite = cfg.sites.firstWhere((s) => s.key == 'py_spider');
        final hipySite = cfg.sites.firstWhere((s) => s.key == 'hipy_spider');
        expect(pySite.isPythonSource, isTrue);
        expect(pySite.supported, isTrue);
        expect(hipySite.isPythonSource, isTrue);
        expect(hipySite.supported, isTrue);

        // Save credentials for newly added drives: 115, Thunder, Tianyi, Guangya, Yidong, PikPak
        for (final entry in {
          'pan115': 'UID=1001_A; CID=2002_B; SEID=3003_C',
          'thunder': 'sessionid=thunder_demo_cookie_123456',
          'tianyi': 'COOKIE_LOGIN_USER=tianyi_demo_token_987654',
          'guangya': 'gy_token=guangya_demo_cookie_555555',
          'yidong': 'Authorization=Bearer_yidong_demo_777777',
          'pikpak': 'pikpak_refresh_token_demo_888888',
        }.entries) {
          final saveEnv = await _invokeRpc(bridge, 'netdiskSaveCredential', {
            'drive': entry.key,
            'credential': entry.value,
          });
          expect(saveEnv['ok'], isTrue, reason: '${entry.key}: ${saveEnv['error']}');
        }

        final statusEnv = await _invokeRpc(bridge, 'netdiskGetStatus', {});
        final statuses = ((statusEnv['data'] as Map<String, dynamic>)['netdiskStatus'] as List)
            .cast<Map<String, dynamic>>();
        expect(statuses.length, 10);
        expect(statuses.where((s) => s['loggedIn'] == true).length, 6);

        // Execute one-click sync to all sources & multi-depot config centers
        final syncEnv = await _invokeRpc(bridge, 'netdiskSyncToAllSources', {});
        expect(syncEnv['ok'], isTrue, reason: '${syncEnv['error']}');
        final syncData = syncEnv['data'] as Map<String, dynamic>;
        expect(syncData['syncedDriveCount'], 6);
        expect(syncData['syncedSubscriptionCount'], greaterThanOrEqualTo(1));

        // Verify cookies were actually injected into stored subscription config center & python site ext!
        final updatedSubs = storage.getSubscriptions();
        final decodedRaw = jsonDecode(updatedSubs.first.rawContent) as Map<String, dynamic>;
        final commonCfg = decodedRaw['commonConfig'] as Map<String, dynamic>;
        expect(commonCfg['pan115_cookie'], 'UID=1001_A; CID=2002_B; SEID=3003_C');
        expect(commonCfg['guangya_cookie'], 'gy_token=guangya_demo_cookie_555555');
        expect(commonCfg['thunder_cookie'], 'sessionid=thunder_demo_cookie_123456');

        final rawSites = (decodedRaw['sites'] as List).cast<Map<String, dynamic>>();
        final patchedPyExt = jsonDecode(rawSites[1]['ext'] as String) as Map<String, dynamic>;
        expect(patchedPyExt['pan115_cookie'], 'UID=1001_A; CID=2002_B; SEID=3003_C');
        expect(patchedPyExt['guangya_cookie'], 'gy_token=guangya_demo_cookie_555555');
      },
    );

    test(
      'multi-depot headless import inherits outer spider/parses/rules/ads and marks jar-less XYQHiker/AppGet/PanSou/Muou as supported',
      () async {
        final storage = await _makeStorage();
        final prefs = await SharedPreferences.getInstance();
        final client = CmsClient(
          client: MockClient((req) async {
            if (req.url.path == '/dc/index.json') {
              return http.Response.bytes(
                utf8.encode(jsonEncode({
                  'spider': './master.jar;md5;0123456789abcdef0123456789abcdef',
                  'wallpaper': './bg.jpg',
                  'parses': [
                    {'name': '共享解析', 'type': 1, 'url': 'https://jx.example.test/?url='},
                  ],
                  'rules': [
                    {'name': 'r1', 'hosts': ['media.example.test'], 'regex': ['#EXT-X-DISCONTINUITY']},
                  ],
                  'ads': ['ad.example.test'],
                  'urls': [
                    {'name': '综合子仓', 'url': './sub/child.json'},
                  ],
                })),
                200,
              );
            }
            if (req.url.path == '/dc/sub/child.json') {
              return http.Response.bytes(
                utf8.encode(jsonEncode({
                  'sites': [
                    {
                      'key': 'xyq_hiker',
                      'name': '香雅情影视',
                      'type': 3,
                      'api': 'csp_XYQHiker',
                      'ext': 'rules/hiker.json',
                    },
                    {
                      'key': 'app_get',
                      'name': 'AppGet直连',
                      'type': 3,
                      'api': 'csp_AppGet',
                      'ext': {'url': 'https://appget.example.test', 'dataKey': '0123456789abcdef'},
                    },
                    {
                      'key': 'pan_sou',
                      'name': '盘搜4K',
                      'type': 3,
                      'api': 'csp_PanSou',
                      'ext': {'url': 'https://pansou.example.test', 'mode': 'pansou'},
                    },
                    {
                      'key': 'muou_4k',
                      'name': '木偶4K',
                      'type': 3,
                      'api': 'csp_Muou',
                      'ext': 'https://muou.example.test/',
                    },
                    {
                      'key': 'guard_dm84',
                      'name': '继承Spider的动漫',
                      'type': 3,
                      'api': 'csp_Dm84Guard',
                    },
                  ],
                })),
                200,
              );
            }
            return http.Response('Not Found', 404);
          }),
        );

        final bridge = await MacosHeadlessCoreBridge.start(
          storage: storage,
          client: client,
          prefs: prefs,
          bindChannel: false,
        );
        addTearDown(() async => bridge.dispose());

        final importEnv = await _invokeRpc(bridge, 'importConfig', {
          'url': 'https://hub.example.test/dc/index.json',
        });
        expect(importEnv['ok'], isTrue, reason: '${importEnv['error']}');
        final snap = importEnv['data'] as Map<String, dynamic>;
        final sites = (snap['sites'] as List).cast<Map<String, dynamic>>();
        expect(sites, hasLength(5));
        for (final s in sites) {
          expect(
            s['supported'],
            isTrue,
            reason: 'Site ${s['key']} should be supported, got ${s['capabilityStatus']} (${s['unsupportedReason']})',
          );
          expect(s['capabilityStatus'], CmsSite.statusOk);
        }

        final savedCfg = storage.loadSavedConfig()!;
        expect(
          savedCfg.spider,
          'https://hub.example.test/dc/master.jar;md5;0123456789abcdef0123456789abcdef',
        );
        final savedSub = storage.getSubscriptions().single;
        final reparsedSubCfg =
            CmsParser.parseConfig(savedSub.rawContent, origin: savedSub.url);
        expect(reparsedSubCfg.wallpaper, 'https://hub.example.test/dc/bg.jpg');
        expect(savedCfg.parses.single.url, 'https://jx.example.test/?url=');
        expect(savedCfg.rules.single.name, 'r1');
        expect(savedCfg.ads, ['ad.example.test']);
      },
    );
  });
}
