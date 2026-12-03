// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/anime4k_controller.dart';
import 'package:marco_movie/core/app_update.dart';
import 'package:marco_movie/core/cloud_media_proxy.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/danmu/dandanplay_provider.dart';
import 'package:marco_movie/core/danmu/provider.dart';
import 'package:marco_movie/core/download_service.dart';
import 'package:marco_movie/core/live_channel_organizer.dart';
import 'package:marco_movie/core/local_media_proxy.dart';
import 'package:marco_movie/core/macos_headless_core.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/quark_account.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/core/tmdb_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_storage_helper.dart';

class _FakeDanmuProvider implements DanmuProvider {
  final List<DanmuCandidate> candidates;
  final Map<String, List<DanmuItem>> commentsByBoundId;
  DanmuMatchQuery? lastMatchQuery;
  int closeCount = 0;

  _FakeDanmuProvider({
    required this.candidates,
    required this.commentsByBoundId,
  });

  @override
  Future<List<DanmuCandidate>> matchOrSearch(
    DanmuMatchQuery query, {
    DanmuCancelToken? cancelToken,
  }) async {
    lastMatchQuery = query;
    return candidates;
  }

  @override
  Future<List<DanmuCandidate>> listEpisodes(
    String sourceOrigin,
    String animeId, {
    DanmuCancelToken? cancelToken,
  }) async {
    return candidates;
  }

  @override
  Future<DanmuEpisodeSession> openSession(
    String boundEpisodeId, {
    DanmuCancelToken? cancelToken,
  }) async {
    final list = commentsByBoundId[boundEpisodeId] ?? const <DanmuItem>[];
    return DanmuEpisodeSession(
      boundEpisodeId: boundEpisodeId,
      segmented: false,
      preloadComments: list,
    );
  }

  @override
  Future<List<DanmuItem>> fetchWindow(
    DanmuEpisodeSession session,
    int windowIndex, {
    DanmuCancelToken? cancelToken,
  }) async {
    return session.preloadComments;
  }

  @override
  void close() {
    closeCount++;
  }
}

class _HookedCmsClient extends CmsClient {
  final Future<CmsEpisode> Function(CmsSite site, CmsEpisode episode)?
      onResolveEpisode;
  int resolveEpisodeCallCount = 0;

  _HookedCmsClient({this.onResolveEpisode});

  @override
  Future<CmsEpisode> resolveEpisodeForPlayback(
    CmsSite site,
    CmsEpisode episode, {
    List<CmsParse> parses = const [],
    List<CmsSniffRule> rules = const [],
    List<String> ads = const [],
  }) async {
    resolveEpisodeCallCount++;
    if (onResolveEpisode != null) {
      return onResolveEpisode!(site, episode);
    }
    return super.resolveEpisodeForPlayback(
      site,
      episode,
      parses: parses,
      rules: rules,
      ads: ads,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // Exercise real loopback HTTP against local test servers.

  late StorageService storage;
  late CmsClient client;
  late List<Map<String, dynamic>> events;
  late Directory tempDir;

  Future<Map<String, dynamic>> rpc(
    MacosHeadlessCoreBridge bridge,
    String method, [
    Object? args,
  ]) async {
    final raw = await bridge.dispatchJson(
      method,
      args is Map ? jsonEncode(args) : args,
    );
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded;
  }

  Future<dynamic> rpcOk(
    MacosHeadlessCoreBridge bridge,
    String method, [
    Object? args,
  ]) async {
    final env = await rpc(bridge, method, args);
    expect(env['ok'], isTrue, reason: 'RPC $method failed: ${env['error']}');
    return env['data'];
  }

  Future<MacosHeadlessCoreBridge> createBridge({
    Map<String, Object> initialPrefs = const <String, Object>{},
    CmsClient? cmsClient,
    MacosDanmuProviderFactory? danmuProviderFactory,
    LiveStreamProbeFn? liveProbeStreamFn,
    Anime4kController? anime4kController,
    http.Client? updateHttpClient,
    MacosRevealInFinderFn? revealInFinderFn,
    MacosDetailEnricher? detailEnricher,
  }) async {
    storage = await initTestStorage(initialPrefs: initialPrefs);
    client = cmsClient ?? CmsClient();
    events = <Map<String, dynamic>>[];
    final prefs = await SharedPreferences.getInstance();
    final bridge = await MacosHeadlessCoreBridge.start(
      storage: storage,
      client: client,
      prefs: prefs,
      bindChannel: false,
      downloadEventThrottle: const Duration(milliseconds: 30),
      eventSink: (jsonStr) {
        events.add(jsonDecode(jsonStr) as Map<String, dynamic>);
      },
      curatedModuleLoader: (spec, {required forceRefresh}) async =>
          spec.seedItems,
      danmuProviderFactory: danmuProviderFactory,
      liveProbeStreamFn: liveProbeStreamFn,
      anime4kController: anime4kController,
      downloadsDirResolver: () async => tempDir,
      revealInFinderFn: revealInFinderFn ?? (_) async => true,
      detailEnricher: detailEnricher,
      updateHttpClient: updateHttpClient,
    );
    addTearDown(() async {
      await bridge.dispose();
    });
    return bridge;
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('marco_headless_test_');
    for (final t in DownloadService.instance.tasks.toList()) {
      await DownloadService.instance.remove(t.id);
    }
  });

  tearDown(() async {
    AppUpdate.debugHttpClientOverride = null;
    for (final t in DownloadService.instance.tasks.toList()) {
      await DownloadService.instance.remove(t.id);
    }
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('Wire Contract, Bootstrap, Official Notice & Shutdown', () {
    test('start emits coreReady and bootstrap returns exact MarcoAppSnapshot schema',
        () async {
      final bridge = await createBridge();

      expect(events, isNotEmpty);
      expect(events.first['event'], 'coreReady');
      expect((events.first['payload'] as Map)['ready'], isTrue);

      final snap = await rpcOk(bridge, 'bootstrap') as Map<String, dynamic>;
      const requiredKeys = <String>[
        'appVersion',
        'buildNumber',
        'officialNoticeAckVersion',
        'selectedSiteKey',
        'activeDepotName',
        'settings',
        'subscriptions',
        'depots',
        'sites',
        'removedSiteKeys',
        'lives',
        'favorites',
        'history',
        'downloads',
        'searchHistory',
        'netdiskStatus',
        'driveOrder',
        'syncConfig',
        'danmuSettings',
        'spiderStatus',
        'privacyStatus',
        'cacheStats',
      ];
      for (final key in requiredKeys) {
        expect(snap.containsKey(key), isTrue, reason: 'Missing snapshot key $key');
      }
      expect(snap['appVersion'], '0.7.1');
      expect(snap['buildNumber'], '77');
      expect(snap['officialNoticeAckVersion'], '');
      expect(snap['driveOrder'], [
        'quark',
        'uc',
        'baidu',
        'ali',
        'pan115',
        'thunder',
        'tianyi',
        'guangya',
        'yidong',
        'pikpak',
      ]);
      expect((snap['netdiskStatus'] as List).length, 10);

      // Verify all 26 MarcoSettings keys match MarcoNativeModels.swift verbatim.
      final settings = snap['settings'] as Map<String, dynamic>;
      const settingsKeys = <String>[
        'appThemeMode',
        'gridDensity',
        'cardSubtitleMode',
        'showHeroBanner',
        'showContinueWatching',
        'showCuratedDiscovery',
        'preferredQuality',
        'defaultAspectMode',
        'playSpeed',
        'episodesDescending',
        'autoNext',
        'repeatMode',
        'playerAlwaysShowClock',
        'nextEpisodePrebufferEnabled',
        'nextEpisodePrebufferTriggerSec',
        'nextEpisodePrebufferMaxMb',
        'skipIntroSec',
        'skipOutroSec',
        'videoSkipRecordCount',
        'hlsAdStripEnabled',
        'diskCacheMaxMb',
        'macosVideoSyncMode',
        'macosVideoSyncTscale',
        'anime4kPreset',
        'liveAutoCategorize',
        'liveHideUnreachable',
      ];
      for (final key in settingsKeys) {
        expect(
          settings.containsKey(key),
          isTrue,
          reason: 'Missing MarcoSettings key $key',
        );
      }

      // ackOfficialNotice persists and reflects in subsequent bootstrap.
      await rpcOk(bridge, 'ackOfficialNotice', {'version': '0.7.1'});
      final snap2 = await rpcOk(bridge, 'bootstrap') as Map<String, dynamic>;
      expect(snap2['officialNoticeAckVersion'], '0.7.1');
    });

    test('defensive argument parsing and error envelopes', () async {
      final bridge = await createBridge();

      // Null args, empty string args, and Map args all work.
      expect((await rpc(bridge, 'bootstrap', null))['ok'], isTrue);
      expect((await rpc(bridge, 'bootstrap', ''))['ok'], isTrue);
      expect(
        (await bridge.dispatchJson('selectSite', <String, dynamic>{
          'siteKey': 'demo',
        })),
        contains('"ok":true'),
      );

      // Malformed JSON returns structured error envelope.
      final badJson = jsonDecode(
        await bridge.dispatchJson('bootstrap', '{not-json'),
      ) as Map<String, dynamic>;
      expect(badJson['ok'], isFalse);
      expect(badJson['code'], 'invalid_args');

      // Unknown method returns method_not_found.
      final unknown = await rpc(bridge, 'nonExistentMethod');
      expect(unknown['ok'], isFalse);
      expect(unknown['code'], 'method_not_found');

      // shutdown succeeds cleanly.
      final shut = await rpcOk(bridge, 'shutdown') as Map<String, dynamic>;
      expect(shut['success'], isTrue);
    });

    test('real MethodChannel marco_movie/native_core emits coreReady and dispatches RPC',
        () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final pushedEvents = <Map<String, dynamic>>[];
      const channel = MethodChannel(MacosHeadlessCoreBridge.channelName);

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'onCoreEvent' && call.arguments is String) {
          pushedEvents.add(
            jsonDecode(call.arguments as String) as Map<String, dynamic>,
          );
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final testStorage = await initTestStorage();
      final testClient = CmsClient();
      final prefs = await SharedPreferences.getInstance();
      final bridge = await MacosHeadlessCoreBridge.start(
        storage: testStorage,
        client: testClient,
        prefs: prefs,
        bindChannel: true,
        curatedModuleLoader: (spec, {required forceRefresh}) async =>
            spec.seedItems,
      );
      addTearDown(() async => bridge.dispose());

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        pushedEvents.any(
          (e) =>
              e['event'] == 'coreReady' &&
              (e['payload'] as Map)['ready'] == true,
        ),
        isTrue,
      );

      // Simulate Swift -> Dart MethodCall directly over BinaryMessenger.
      final encodedCall = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('bootstrap', '{}'),
      );
      ByteData? rawReply;
      await messenger.handlePlatformMessage(
        MacosHeadlessCoreBridge.channelName,
        encodedCall,
        (reply) => rawReply = reply,
      );
      expect(rawReply, isNotNull);
      final replyStr =
          const StandardMethodCodec().decodeEnvelope(rawReply!) as String;
      final decoded = jsonDecode(replyStr) as Map<String, dynamic>;
      expect(decoded['ok'], isTrue);
      expect((decoded['data'] as Map)['appVersion'], '0.7.1');
    });
  });

  group('Privacy Space & Isolation', () {
    test('privacySetPin, privacyLock, privacyUnlock and private data isolation',
        () async {
      final bridge = await createBridge();

      // Short PIN rejected.
      final badPin = await rpc(bridge, 'privacySetPin', {'pin': '12'});
      expect(badPin['ok'], isFalse);
      expect(badPin['code'], 'invalid_pin');

      // Set PIN -> unlocks privacy space.
      final unlockedSnap =
          await rpcOk(bridge, 'privacySetPin', {'pin': '2580'})
              as Map<String, dynamic>;
      expect((unlockedSnap['privacyStatus'] as Map)['hasPin'], isTrue);
      expect((unlockedSnap['privacyStatus'] as Map)['unlocked'], isTrue);

      // Import a private subscription while unlocked.
      final privConfig = jsonEncode({
        'sites': [
          {
            'key': 'priv_site',
            'name': '私密站点',
            'type': 1,
            'api': 'http://127.0.0.1:9999/priv',
          },
        ],
      });
      final afterImport = await rpcOk(bridge, 'importConfig', {
        'rawText': privConfig,
        'group': '隐私分组',
        'isPrivate': true,
        'name': '私密订阅',
      }) as Map<String, dynamic>;
      expect((afterImport['sites'] as List).length, 1);
      expect((afterImport['sites'] as List).first['key'], 'priv_site');

      // Add a private video skip record.
      await rpcOk(bridge, 'setVideoSkip', {
        'siteKey': 'priv_site',
        'videoId': 'v1',
        'introSec': 90,
        'outroSec': 120,
      });
      expect(storage.countVideoSkipRecords(forPrivate: true), 1);

      // Private playback progress MUST NOT persist into public watch history.
      await rpcOk(bridge, 'reportPlaybackProgress', {
        'sessionId': 'priv_sess',
        'siteKey': 'priv_site',
        'videoId': 'v1',
        'title': 'Private Video',
        'poster': '',
        'lineName': '默认',
        'episodeName': '第1集',
        'episodeIndex': 0,
        'positionMs': 45000,
        'durationMs': 180000,
        'paused': true,
      });
      expect(storage.getWatchHistory(forPrivate: false), isEmpty);

      // Lock privacy space -> private sites hidden & private skip records cleared.
      final lockedSnap =
          await rpcOk(bridge, 'privacyLock') as Map<String, dynamic>;
      expect((lockedSnap['privacyStatus'] as Map)['unlocked'], isFalse);
      expect(lockedSnap['sites'], isEmpty);
      expect(storage.countVideoSkipRecords(forPrivate: true), 0);

      // Wrong PIN rejected.
      final wrongUnlock = await rpc(bridge, 'privacyUnlock', {'pin': '9999'});
      expect(wrongUnlock['ok'], isFalse);
      expect(wrongUnlock['code'], 'invalid_pin');

      // Correct PIN unlocks again.
      final relocked = await rpcOk(bridge, 'privacyUnlock', {'pin': '2580'})
          as Map<String, dynamic>;
      expect((relocked['privacyStatus'] as Map)['unlocked'], isTrue);
      expect((relocked['sites'] as List).length, 1);
    });
  });

  group('Subscriptions, Depots, Sites, Catalog, Detail & Search (Local HTTP)', () {
    late HttpServer server;
    late String baseUrl;
    int homeRequestCount = 0;

    setUp(() async {
      homeRequestCount = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';
      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        final params = req.uri.queryParameters;
        req.response.headers.contentType = ContentType.json;

        if (path == '/sub.json') {
          req.response.write(jsonEncode({
            'sites': [
              {
                'key': 'local_cms',
                'name': '本地测试站',
                'type': 1,
                'api': '$baseUrl/api.php/provide/vod',
                'searchable': 1,
              },
            ],
          }));
        } else if (path == '/depot_a.json') {
          req.response.write(jsonEncode({
            'sites': [
              {
                'key': 'depot_a_site',
                'name': '仓库A片源',
                'type': 1,
                'api': '$baseUrl/api.php/provide/vod',
              },
            ],
          }));
        } else if (path == '/depot_b.json') {
          req.response.write(jsonEncode({
            'sites': [
              {
                'key': 'depot_b_site',
                'name': '仓库B片源',
                'type': 1,
                'api': '$baseUrl/api.php/provide/vod',
              },
            ],
          }));
        } else if (path == '/warehouse.json') {
          req.response.write(jsonEncode({
            'urls': [
              {'name': '仓库A', 'url': '$baseUrl/depot_a.json'},
              {'name': '仓库B', 'url': '$baseUrl/depot_b.json'},
            ],
          }));
        } else if (path == '/api.php/provide/vod') {
          final ac = params['ac'] ?? '';
          final wd = params['wd'] ?? '';
          final ids = params['ids'] ?? '';
          final t = params['t'] ?? '';
          if (ids.isNotEmpty) {
            req.response.write(jsonEncode({
              'code': 1,
              'page': 1,
              'pagecount': 1,
              'list': [
                {
                  'vod_id': ids,
                  'vod_name': '沙丘2 4K HDR10 ATMOS',
                  'vod_pic': '$baseUrl/poster.jpg',
                  'vod_remarks': '4K 杜比全景声',
                  'vod_year': '2024',
                  'vod_area': '美国',
                  'vod_actor': '提莫西·查拉梅, 赞达亚',
                  'vod_content': '史诗科幻巨制',
                  'vod_play_from': '4K原画',
                  'vod_play_url':
                      '正片\$$baseUrl/media/dune2.mp4',
                },
              ],
            }));
          } else if (wd.isNotEmpty) {
            req.response.write(jsonEncode({
              'code': 1,
              'page': 1,
              'pagecount': 1,
              'list': [
                {
                  'vod_id': '101',
                  'vod_name': '$wd 完整版',
                  'vod_pic': '$baseUrl/poster.jpg',
                  'vod_remarks': '1080p',
                },
              ],
            }));
          } else if (t.isNotEmpty) {
            req.response.write(jsonEncode({
              'code': 1,
              'page': int.tryParse(params['pg'] ?? '1') ?? 1,
              'pagecount': 3,
              'list': [
                {
                  'vod_id': '201',
                  'vod_name': '分类影片-$t',
                  'vod_remarks': 'HD',
                  'vod_area': params['area'] ?? '中国大陆',
                  'vod_year': params['year'] ?? '2024',
                },
              ],
            }));
          } else {
            if (ac.isEmpty || ac == 'list' || ac == 'detail') {
              homeRequestCount++;
            }
            req.response.write(jsonEncode({
              'code': 1,
              'page': 1,
              'pagecount': 2,
              'class': [
                {'type_id': 1, 'type_name': '电影'},
                {'type_id': 2, 'type_name': '电视剧'},
              ],
              'list': [
                {
                  'vod_id': '101',
                  'vod_name': '沙丘2',
                  'vod_pic': '$baseUrl/poster.jpg',
                  'vod_remarks': '4K',
                  'vod_year': '2024',
                },
              ],
            }));
          }
        } else if (path == '/media/dune2.mp4' || path == '/media/audio.m4a') {
          req.response.headers.contentType = ContentType.binary;
          req.response.add(List<int>.filled(1024, 0x42));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('importConfig (file + URL + warehouse), switchDepot, refresh, site overrides',
        () async {
      final bridge = await createBridge();

      // 1. Import from local filePath.
      final subFile = File('${tempDir.path}${Platform.pathSeparator}local.json');
      await subFile.writeAsString(jsonEncode({
        'sites': [
          {
            'key': 'file_site_1',
            'name': '文件片源1',
            'type': 1,
            'api': '$baseUrl/api.php/provide/vod',
          },
          {
            'key': 'file_site_2',
            'name': '文件片源2',
            'type': 1,
            'api': '$baseUrl/api.php/provide/vod?alt=2',
          },
        ],
      }));
      final snap1 = await rpcOk(bridge, 'importConfig', {
        'filePath': subFile.path,
        'group': '测试分组',
      }) as Map<String, dynamic>;
      expect((snap1['sites'] as List).length, 2);

      // Site override, hide, restore, reorder, resetRemovedSites.
      final ovSnap = await rpcOk(bridge, 'updateSiteOverride', {
        'siteKey': 'file_site_1',
        'name': '自定义名称1',
        'searchable': false,
      }) as Map<String, dynamic>;
      final s1 = (ovSnap['sites'] as List)
          .firstWhere((e) => (e as Map)['key'] == 'file_site_1') as Map;
      expect(s1['name'], '自定义名称1');
      expect(s1['searchable'], isFalse);

      final reordered = await rpcOk(bridge, 'reorderSites', {
        'siteKeys': ['file_site_2', 'file_site_1'],
      }) as Map<String, dynamic>;
      expect((reordered['sites'] as List).first['key'], 'file_site_2');

      final hidden = await rpcOk(bridge, 'hideSite', {'siteKey': 'file_site_1'})
          as Map<String, dynamic>;
      expect((hidden['sites'] as List).length, 1);
      expect(hidden['removedSiteKeys'], contains('file_site_1'));

      final restored =
          await rpcOk(bridge, 'restoreSite', {'siteKey': 'file_site_1'})
              as Map<String, dynamic>;
      expect((restored['sites'] as List).length, 2);

      await rpcOk(bridge, 'hideSite', {'siteKey': 'file_site_2'});
      final resetSnap =
          await rpcOk(bridge, 'resetRemovedSites') as Map<String, dynamic>;
      expect((resetSnap['sites'] as List).length, 2);
      expect(resetSnap['removedSiteKeys'], isEmpty);

      // 2. Import remote multi-depot warehouse + switchDepot + refreshSubscriptions.
      final whSnap = await rpcOk(bridge, 'importConfig', {
        'url': '$baseUrl/warehouse.json',
      }) as Map<String, dynamic>;
      final depots = whSnap['depots'] as List;
      expect(depots.length, 2);
      final whSub = (whSnap['subscriptions'] as List)
          .firstWhere((s) => ((s as Map)['depots'] as List).length == 2) as Map;

      final switched = await rpcOk(bridge, 'switchDepot', {
        'subscriptionId': whSub['id'],
        'depotName': '仓库B',
        'depotUrl': '$baseUrl/depot_b.json',
      }) as Map<String, dynamic>;
      expect(
        (switched['sites'] as List).any((s) => (s as Map)['key'] == 'depot_b_site'),
        isTrue,
      );

      // Update subscription & refreshSubscriptions.
      final subId = whSub['id'] as String;
      await rpcOk(bridge, 'updateSubscription', {
        'id': subId,
        'group': '精品多仓',
        'enabled': true,
      });

      events.clear();
      final refreshRes = await rpcOk(bridge, 'refreshSubscriptions', {
        'subscriptionId': subId,
      }) as Map<String, dynamic>;
      expect(refreshRes['refreshedCount'], 1);
      expect(refreshRes['failedCount'], 0);
      expect(
        events.any((e) => e['event'] == 'refreshProgress'),
        isTrue,
      );

      // Delete subscription.
      final afterDelete = await rpcOk(bridge, 'deleteSubscription', {
        'id': subId,
      }) as Map<String, dynamic>;
      expect(
        (afterDelete['subscriptions'] as List)
            .any((s) => (s as Map)['id'] == subId),
        isFalse,
      );
    });

    test('fetchHome (live + cache), fetchCategory, curated, fetchDetail, cast, scrape & search streaming',
        () async {
      final bridge = await createBridge();
      await rpcOk(bridge, 'importConfig', {'url': '$baseUrl/sub.json'});
      await rpcOk(bridge, 'selectSite', {'siteKey': 'local_cms'});

      // fetchHome live -> fromCache == false
      final home1 = await rpcOk(bridge, 'fetchHome', {
        'siteKey': 'local_cms',
        'forceRefresh': false,
      }) as Map<String, dynamic>;
      expect(home1['fromCache'], isFalse);
      expect((home1['categories'] as List).length, 2);
      expect((home1['listing'] as Map)['videos'], hasLength(1));
      final hitsAfterLive = homeRequestCount;

      // fetchHome again -> fromCache == true without hitting server
      final home2 = await rpcOk(bridge, 'fetchHome', {
        'siteKey': 'local_cms',
        'forceRefresh': false,
      }) as Map<String, dynamic>;
      expect(home2['fromCache'], isTrue);
      expect(homeRequestCount, hitsAfterLive);

      // fetchCategory with area/year filter
      final cat = await rpcOk(bridge, 'fetchCategory', {
        'siteKey': 'local_cms',
        'categoryId': '1',
        'page': 1,
        'area': '美国',
        'year': '2024',
      }) as Map<String, dynamic>;
      expect(cat['page'], 1);
      expect((cat['videos'] as List).length, 1);

      // fetchCuratedModules returns all 8 shelves
      final curated = await rpcOk(bridge, 'fetchCuratedModules', {
        'forceRefresh': false,
      }) as Map<String, dynamic>;
      final modules = curated['modules'] as List;
      expect(modules.length, 8);
      expect((modules.first as Map)['id'], 'cn_hot');

      // Save scrape override + skip + favorite, then verify fetchDetail fuses everything!
      await rpcOk(bridge, 'saveScrapeOverride', {
        'siteKey': 'local_cms',
        'videoId': '101',
        'override': {
          'title': '沙丘2',
          'seasonNumber': 2,
          'episodeOffset': 1,
          'hideSpecials': true,
          'danmuAnimeId': 12345,
          'danmuAnimeTitle': 'Dune Part Two',
        },
      });
      await rpcOk(bridge, 'setVideoSkip', {
        'siteKey': 'local_cms',
        'videoId': '101',
        'introSec': 30,
        'outroSec': 60,
      });
      final favRes = await rpcOk(bridge, 'toggleFavorite', {
        'siteKey': 'local_cms',
        'videoId': '101',
        'title': '沙丘2',
        'poster': '$baseUrl/poster.jpg',
        'remarks': '4K',
      }) as Map<String, dynamic>;
      expect(favRes['isFavorite'], isTrue);

      final detail = await rpcOk(bridge, 'fetchDetail', {
        'siteKey': 'local_cms',
        'videoId': '101',
        'title': '沙丘2',
      }) as Map<String, dynamic>;
      expect(detail['isFavorite'], isTrue);
      expect(detail['skipIntroSec'], 30);
      expect(detail['skipOutroSec'], 60);
      final ov = detail['scrapeOverride'] as Map<String, dynamic>;
      expect(ov['title'], '沙丘2');
      expect(ov['seasonNumber'], 2);
      expect(ov['episodeOffset'], 1);
      expect(ov['hideSpecials'], isTrue);
      expect(ov['danmuAnimeId'], '12345');
      expect(ov['danmuAnimeTitle'], 'Dune Part Two');
      final video = detail['video'] as Map<String, dynamic>;
      final badges = (video['badges'] as List).cast<String>();
      expect(badges, containsAll(<String>['4K', 'HDR10', 'ATMOS']));

      // clearScrapeOverride removes it
      await rpcOk(bridge, 'clearScrapeOverride', {
        'siteKey': 'local_cms',
        'videoId': '101',
      });
      final detail2 = await rpcOk(bridge, 'fetchDetail', {
        'siteKey': 'local_cms',
        'videoId': '101',
        'title': '沙丘2',
      }) as Map<String, dynamic>;
      expect(detail2['scrapeOverride'], isNull);

      // fetchCastAvatars parses actor string cleanly
      final castRes = await rpcOk(bridge, 'fetchCastAvatars', {
        'title': '沙丘2',
        'actorRaw': '提莫西·查拉梅, 赞达亚',
        'year': '2024',
      }) as Map<String, dynamic>;
      expect((castRes['cast'] as List).length, 2);

      // searchStart streams searchBatch + searchDone and records searchHistory
      events.clear();
      await rpcOk(bridge, 'searchStart', {
        'searchId': 's1',
        'keyword': '沙丘',
      });
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!events.any((e) => e['event'] == 'searchDone') &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(events.any((e) => e['event'] == 'searchBatch'), isTrue);
      expect(events.any((e) => e['event'] == 'searchDone'), isTrue);
      expect(storage.getSearchHistory(), contains('沙丘'));

      await rpcOk(bridge, 'removeSearchKeyword', {'keyword': '沙丘'});
      expect(storage.getSearchHistory(), isNot(contains('沙丘')));
      await rpcOk(bridge, 'clearSearchHistory');
      await rpcOk(bridge, 'searchCancel', {'searchId': 's1'});
    });

    test('resolvePlayback opens LocalMediaLease + companion audio, reportPlaybackProgress emits historyUpdated, OfflineHlsLease works',
        () async {
      final bridge = await createBridge();
      await rpcOk(bridge, 'importConfig', {'url': '$baseUrl/sub.json'});

      // 1. Remote non-loopback VOD with custom Referer & companion audio -> LocalMediaLease
      final remoteRes = await rpcOk(bridge, 'resolvePlayback', {
        'sessionId': 'sess_remote',
        'siteKey': 'local_cms',
        'videoId': '101',
        'title': '沙丘2 4K',
        'lineName': '4K原画',
        'episodeIndex': 0,
        'isLive': false,
        'episode': {
          'name': '正片 4K HDR',
          'url': 'https://cdn.example.test/media/dune2.mp4',
          'headers': {'Referer': 'https://cdn.example.test/'},
          'externalAudioUrl': 'https://cdn.example.test/media/audio.m4a',
        },
      }) as Map<String, dynamic>;
      expect(remoteRes['sessionId'], 'sess_remote');
      expect((remoteRes['playUrl'] as String), startsWith('http://127.0.0.1:'));
      expect(
        (remoteRes['audioFileUrl'] as String),
        startsWith('http://127.0.0.1:'),
      );
      expect(remoteRes['headers'], isEmpty);
      expect(remoteRes['isOffline'], isFalse);
      expect((remoteRes['specBadges'] as List), contains('4K'));
      await rpcOk(bridge, 'releasePlaybackLease', {'sessionId': 'sess_remote'});

      // 2. Direct loopback stream does not double-proxy and serves media bytes directly
      final res = await rpcOk(bridge, 'resolvePlayback', {
        'sessionId': 'sess_1',
        'siteKey': 'local_cms',
        'videoId': '101',
        'title': '沙丘2 4K',
        'lineName': '4K原画',
        'episodeIndex': 0,
        'isLive': false,
        'episode': {
          'name': '正片 4K HDR',
          'url': '$baseUrl/media/dune2.mp4',
          'headers': {'Referer': '$baseUrl/'},
        },
      }) as Map<String, dynamic>;
      expect(res['playUrl'], '$baseUrl/media/dune2.mp4');
      expect((res['headers'] as Map)['Referer'], '$baseUrl/');
      final httpRes = await http.get(Uri.parse(res['playUrl'] as String));
      expect(httpRes.statusCode, 200);
      expect(httpRes.bodyBytes.length, 1024);

      // Report playback progress -> persists history & emits historyUpdated
      events.clear();
      await rpcOk(bridge, 'reportPlaybackProgress', {
        'sessionId': 'sess_1',
        'siteKey': 'local_cms',
        'videoId': '101',
        'title': '沙丘2 4K',
        'poster': '$baseUrl/poster.jpg',
        'lineName': '4K原画',
        'episodeName': '正片 4K HDR',
        'episodeIndex': 0,
        'positionMs': 60000,
        'durationMs': 360000,
        'paused': true,
      });
      expect(events.any((e) => e['event'] == 'historyUpdated'), isTrue);
      expect(storage.getWatchHistory().first.position, 60000);

      // Re-resolving returns resumePositionMs == 60000 and replaces prior lease cleanly.
      final res2 = await rpcOk(bridge, 'resolvePlayback', {
        'sessionId': 'sess_1',
        'siteKey': 'local_cms',
        'videoId': '101',
        'title': '沙丘2 4K',
        'lineName': '4K原画',
        'episodeIndex': 0,
        'isLive': false,
        'episode': {
          'name': '正片 4K HDR',
          'url': '$baseUrl/media/dune2.mp4',
        },
      }) as Map<String, dynamic>;
      expect(res2['resumePositionMs'], 60000);

      // Release lease cleanly.
      await rpcOk(bridge, 'releasePlaybackLease', {'sessionId': 'sess_1'});

      // 3. Local offline .m3u8 -> OfflineHlsLease serves real rewritten playlist over HTTP
      final hlsDir = Directory('${tempDir.path}${Platform.pathSeparator}hls');
      await hlsDir.create(recursive: true);
      final segFile = File('${hlsDir.path}${Platform.pathSeparator}seg0.ts');
      await segFile.writeAsBytes(List<int>.filled(188, 0x47));
      final m3u8File = File('${hlsDir.path}${Platform.pathSeparator}index.m3u8');
      await m3u8File.writeAsString('#EXTM3U\n#EXTINF:5.0,\nseg0.ts\n#EXT-X-ENDLIST\n');

      final offlineRes = await rpcOk(bridge, 'resolvePlayback', {
        'sessionId': 'sess_offline',
        'siteKey': 'local_cms',
        'videoId': '101',
        'title': '离线测试',
        'lineName': '离线缓存',
        'episodeIndex': 0,
        'isLive': false,
        'episode': {
          'name': '第1集',
          'url': m3u8File.path,
        },
      }) as Map<String, dynamic>;
      expect(offlineRes['isOffline'], isTrue);
      expect((offlineRes['playUrl'] as String), startsWith('http://127.0.0.1:'));
      expect(offlineRes['headers'], isEmpty);
      final playlistRes =
          await http.get(Uri.parse(offlineRes['playUrl'] as String));
      expect(playlistRes.statusCode, 200);
      expect(playlistRes.body, contains('#EXTM3U'));
      await rpcOk(bridge, 'releasePlaybackLease', {'sessionId': 'sess_offline'});

      // Remove & clear history.
      final afterRm = await rpcOk(bridge, 'removeHistoryItem', {
        'siteKey': 'local_cms',
        'videoId': '101',
      }) as Map<String, dynamic>;
      expect(afterRm['history'], isEmpty);
      await rpcOk(bridge, 'clearHistory');

      // prebufferNextEpisode disabled -> started == false
      final prebufOff = await rpcOk(bridge, 'prebufferNextEpisode', {
        'siteKey': 'local_cms',
        'lineName': '4K原画',
        'episode': {'name': '第2集', 'url': '$baseUrl/media/dune2.mp4'},
      }) as Map<String, dynamic>;
      expect(prebufOff['started'], isFalse);

      // importConfig auto-detects MarcoMovie-1 backup JSON!
      final backupRes =
          await rpcOk(bridge, 'backupExportJson') as Map<String, dynamic>;
      final backupImported = await rpcOk(bridge, 'importConfig', {
        'rawText': backupRes['json'],
      }) as Map<String, dynamic>;
      expect(
        (backupImported['sites'] as List)
            .any((s) => (s as Map)['key'] == 'local_cms'),
        isTrue,
      );
    });
  });

  group('Live TV, Probing, Anime4K, Subtitle Geometry & Danmaku', () {
    test('standalone live import, organize, probe progress/done, and delete',
        () async {
      final bridge = await createBridge(
        liveProbeStreamFn: (stream, {required timeout, required isCancelled}) async {
          if (stream.url.contains('dead')) {
            return LiveStreamProbeResult(
              url: stream.url,
              reachable: false,
              health: LiveStreamHealth.unreachable,
            );
          }
          return LiveStreamProbeResult(
            url: stream.url,
            reachable: true,
            latencyMs: 120,
            health: LiveStreamHealth.fast,
          );
        },
      );

      const m3u = '''
#EXTM3U
#EXTINF:-1 group-title="默认分组",CCTV-1 综合
http://127.0.0.1:18080/cctv1.m3u8
#EXTINF:-1 group-title="默认分组",湖南卫视
http://127.0.0.1:18080/hunan.m3u8
#EXTINF:-1 group-title="默认分组",失效测试台
http://127.0.0.1:18080/dead.m3u8
''';
      final snap = await rpcOk(bridge, 'importStandaloneLive', {
        'name': '测试直播源',
        'inlineContent': m3u,
        'autoCategorize': true,
      }) as Map<String, dynamic>;
      final lives = snap['lives'] as List;
      expect(lives.length, 1);
      final liveId = (lives.first as Map)['id'] as String;
      expect((lives.first as Map)['isStandalone'], isTrue);

      final fetched = await rpcOk(bridge, 'fetchLiveGroups', {
        'sourceId': liveId,
        'forceRefresh': true,
      }) as Map<String, dynamic>;
      final groups = fetched['groups'] as List;
      expect(
        groups.map((g) => (g as Map)['name']),
        containsAll(<String>['央视', '卫视']),
      );

      // Probe channels -> emits liveProbeProgress & liveProbeDone.
      events.clear();
      await rpcOk(bridge, 'probeLiveChannels', {
        'probeId': 'p1',
        'sourceId': liveId,
      });
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!events.any((e) => e['event'] == 'liveProbeDone') &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(events.any((e) => e['event'] == 'liveProbeProgress'), isTrue);
      final doneEv = events.firstWhere((e) => e['event'] == 'liveProbeDone');
      expect((doneEv['payload'] as Map)['probeId'], 'p1');
      expect((doneEv['payload'] as Map)['groups'], isNotEmpty);

      await rpcOk(bridge, 'cancelLiveProbe', {'probeId': 'p1'});

      final afterDelete = await rpcOk(bridge, 'deleteStandaloneLive', {
        'id': liveId,
      }) as Map<String, dynamic>;
      expect(afterDelete['lives'], isEmpty);
    });

    test('getAnime4kShaders verifies SHA-256 & computeMpvSubtitlePos geometry',
        () async {
      final shaderDir = Directory('assets/shaders/anime4k');
      final controller = Anime4kController(
        platformOverride: TargetPlatform.macOS,
        cacheDirResolver: () async => tempDir,
        assetLoader: (assetKey) async {
          final fileName = assetKey.split('/').last;
          final bytes = await File(
            '${shaderDir.path}${Platform.pathSeparator}$fileName',
          ).readAsBytes();
          return ByteData.sublistView(bytes);
        },
      );
      addTearDown(controller.dispose);

      final bridge = await createBridge(
        anime4kController: controller,
        initialPrefs: const <String, Object>{
          // Simulate a v0.7.0 user whose HUD toggle-off left a sticky preset on disk.
          Anime4kController.prefKeyPreset: 'balanced',
        },
      );

      // v0.7.1 bootstrap one-time migration resets sticky legacy Anime4K preset back to off.
      final bootSnap = await rpcOk(bridge, 'bootstrap') as Map<String, dynamic>;
      expect((bootSnap['settings'] as Map)['anime4kPreset'], 'off');

      final offRes = await rpcOk(bridge, 'getAnime4kShaders', {'preset': 'off'})
          as Map<String, dynamic>;
      expect(offRes['preset'], 'off');
      expect(offRes['shaderPaths'], isEmpty);

      // Session-only HUD shader fetch (persist omitted/false) must NOT overwrite global default.
      final perfRes = await rpcOk(
        bridge,
        'getAnime4kShaders',
        {'preset': 'performance'},
      ) as Map<String, dynamic>;
      expect(perfRes['preset'], 'performance');
      final paths = (perfRes['shaderPaths'] as List).cast<String>();
      expect(paths.length, 2);
      for (final p in paths) {
        expect(File(p).existsSync(), isTrue);
      }
      final snapAfterSessionFetch =
          await rpcOk(bridge, 'bootstrap') as Map<String, dynamic>;
      expect((snapAfterSessionFetch['settings'] as Map)['anime4kPreset'], 'off');

      // Subtitle geometry: HUD hidden -> 100, HUD visible -> lifted < 100.
      final baseline = await rpcOk(bridge, 'computeMpvSubtitlePos', {
        'viewportW': 1280,
        'viewportH': 720,
        'videoW': 1920,
        'videoH': 1080,
        'fit': 'contain',
        'hudVisible': false,
        'bottomBarHeight': 0,
      }) as Map<String, dynamic>;
      expect(baseline['subPos'], 100);

      final lifted = await rpcOk(bridge, 'computeMpvSubtitlePos', {
        'viewportW': 1280,
        'viewportH': 720,
        'videoW': 1920,
        'videoH': 1080,
        'fit': 'contain',
        'hudVisible': true,
        'bottomBarHeight': 96,
      }) as Map<String, dynamic>;
      expect(lifted['subPos'] as int, lessThan(100));
      expect(lifted['subPos'] as int, greaterThanOrEqualTo(45));
    });

    test('Danmaku settings, block rule validation, match/open, search & fetchByEpisodeId',
        () async {
      final boundId = DandanplayProvider.encodeBoundEpisodeId(
        'https://api.dandanplay.net',
        '100010001',
      );
      final fakeProvider = _FakeDanmuProvider(
        candidates: [
          DanmuCandidate(
            sourceOrigin: 'https://api.dandanplay.net',
            animeId: '10001',
            animeTitle: '测试番剧',
            boundEpisodeId: boundId,
            episodeTitle: '第1话',
            confidence: 0.95,
          ),
        ],
        commentsByBoundId: {
          boundId: const [
            DanmuItem(
              id: 'c1',
              timeMs: 12500,
              mode: 1,
              rgbColor: 0xFFCC00,
              text: '前方高能',
            ),
            DanmuItem(
              id: 'c2',
              timeMs: 15000,
              mode: 5,
              rgbColor: 0xFFFFFF,
              text: '剧透预警：主角赢了',
            ),
          ],
        },
      );

      final bridge = await createBridge(
        danmuProviderFactory: (_) => fakeProvider,
      );

      // Save settings with block rule "剧透"
      final saved = await rpcOk(bridge, 'danmuSaveSettings', {
        'settings': {
          'enabled': true,
          'serverUrls': 'https://api.dandanplay.net',
          'opacity': 0.8,
          'displayArea': 0.5,
          'fontSize': 22.0,
          'speedMultiplier': 1.25,
          'timeOffsetMs': 500,
          'showScroll': true,
          'showTop': true,
          'showBottom': false,
          'maxRows': 10,
          'blockRules': ['剧透'],
        },
      }) as Map<String, dynamic>;
      expect(saved['enabled'], isTrue);
      expect(saved['showBottom'], isFalse);
      expect(saved['blockRules'], ['剧透']);

      final fetchedSettings =
          await rpcOk(bridge, 'danmuGetSettings') as Map<String, dynamic>;
      expect(fetchedSettings['fontSize'], 22.0);

      // Validate block rule: safe OK, nested-quantifier ReDoS rejected.
      final validRule = await rpcOk(
        bridge,
        'danmuValidateBlockRule',
        {'pattern': 're:^弹幕[0-9]{1,3}'},
      ) as Map<String, dynamic>;
      expect(validRule['valid'], isTrue);

      final redosRule = await rpcOk(
        bridge,
        'danmuValidateBlockRule',
        {'pattern': 're:(a+)+b'},
      ) as Map<String, dynamic>;
      expect(redosRule['valid'], isFalse);

      // Match & Open filters blocked comment ("剧透") out!
      final session = await rpcOk(bridge, 'danmuMatchAndOpen', {
        'queryTitle': '测试番剧',
        'episodeNumber': 1,
        'durationSec': 1440,
      }) as Map<String, dynamic>;
      expect(session['matchedTitle'], '测试番剧');
      expect(session['totalCount'], 1);
      final comments = session['comments'] as List;
      expect(comments.length, 1);
      expect((comments.first as Map)['text'], '前方高能');
      expect((comments.first as Map)['timeSec'], 12.5);
      expect((comments.first as Map)['colorHex'], 0xFFCC00);

      final searchRes = await rpcOk(
        bridge,
        'danmuSearchCandidates',
        {'keyword': '测试番剧'},
      ) as Map<String, dynamic>;
      expect((searchRes['candidates'] as List).length, 1);

      final byEp = await rpcOk(bridge, 'danmuFetchByEpisodeId', {
        'episodeId': 100010001,
        'sourceOrigin': 'https://api.dandanplay.net',
      }) as Map<String, dynamic>;
      expect((byEp['comments'] as List).length, 1);
    });
  });

  group('Downloads, Netdisk, Sync, Backup, Spider, Settings, Update & Diagnostics', () {
    test('downloads enqueue preserves episodeIndex + emits throttled downloadsUpdated',
        () async {
      final bridge = await createBridge();
      events.clear();

      final res = await rpcOk(bridge, 'downloadEnqueue', {
        'siteKey': 'demo_site',
        'videoId': 'v99',
        'title': '离线测试剧集',
        'poster': '',
        'lineName': '高清线',
        'episodes': [
          {
            'index': 5,
            'episode': {
              'name': '第6集',
              'url': 'http://127.0.0.1:1/ep6.mp4',
            },
          },
        ],
      }) as Map<String, dynamic>;
      final dls = res['downloads'] as List;
      expect(dls.length, 1);
      final task = dls.first as Map<String, dynamic>;
      expect(task['episodeIndex'], 5);
      expect(task['episodeName'], '第6集');
      final taskId = task['id'] as String;

      await rpcOk(bridge, 'downloadPause', {'id': taskId});
      await rpcOk(bridge, 'downloadResume', {'id': taskId});
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(events.any((e) => e['event'] == 'downloadsUpdated'), isTrue);

      final afterRemove =
          await rpcOk(bridge, 'downloadRemove', {'id': taskId})
              as Map<String, dynamic>;
      expect(afterRemove['downloads'], isEmpty);
    });

    test('netdisk credentials, drive order, WebDAV password preservation, LAN server, backup & spider',
        () async {
      final bridge = await createBridge();

      // Netdisk
      final savedCred = await rpcOk(bridge, 'netdiskSaveCredential', {
        'drive': 'ali',
        'credential': 'ali_token=dummy_refresh_token_123456',
      }) as Map<String, dynamic>;
      final aliStatus = (savedCred['netdiskStatus'] as List)
          .firstWhere((e) => (e as Map)['drive'] == 'ali') as Map;
      expect(aliStatus['loggedIn'], isTrue);

      final reordered = await rpcOk(bridge, 'netdiskSetOrder', {
        'order': ['ali', 'quark', 'uc', 'baidu'],
      }) as Map<String, dynamic>;
      expect((reordered['driveOrder'] as List).first, 'ali');

      final cleared = await rpcOk(bridge, 'netdiskClearCredential', {
        'drive': 'ali',
      }) as Map<String, dynamic>;
      final aliAfter = (cleared['netdiskStatus'] as List)
          .firstWhere((e) => (e as Map)['drive'] == 'ali') as Map;
      expect(aliAfter['loggedIn'], isFalse);

      await rpcOk(bridge, 'netdiskAbortPoll', {'drive': 'baidu'});

      // WebDAV save preserves password when omitted on subsequent update!
      final wd1 = await rpcOk(bridge, 'syncSaveWebdav', {
        'url': 'https://dav.jianguoyun.com/dav/marco',
        'user': 'user@example.test',
        'password': 'secret_app_password',
        'autoSync': true,
        'syncSubs': true,
        'syncHistory': true,
        'syncDanmu': false,
      }) as Map<String, dynamic>;
      expect(wd1['hasWebdavPassword'], isTrue);

      final wd2 = await rpcOk(bridge, 'syncSaveWebdav', {
        'url': 'https://dav.jianguoyun.com/dav/marco',
        'user': 'user@example.test',
        'autoSync': false,
        'syncSubs': true,
        'syncHistory': true,
        'syncDanmu': true,
      }) as Map<String, dynamic>;
      expect(wd2['hasWebdavPassword'], isTrue);
      expect(wd2['autoSync'], isFalse);
      expect(storage.webdavPass, 'secret_app_password');

      await rpcOk(bridge, 'syncAuthorizeDanmuOrigin', {
        'origin': 'https://api.dandanplay.net',
        'authorized': true,
      });

      // LAN sync server start & stop
      final lanStart =
          await rpcOk(bridge, 'lanSyncStartServer') as Map<String, dynamic>;
      expect(lanStart['running'], isTrue);
      expect((lanStart['url'] as String), startsWith('http://'));
      expect((lanStart['qrPayload'] as String), isNotEmpty);

      final lanStop =
          await rpcOk(bridge, 'lanSyncStopServer') as Map<String, dynamic>;
      expect(lanStop['running'], isFalse);

      // Backup export & import round-trip
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'bk_site',
              'name': '备份片源',
              'type': 1,
              'api': 'http://127.0.0.1:9001/vod',
            },
          ],
        }),
      });
      final exported =
          await rpcOk(bridge, 'backupExportJson') as Map<String, dynamic>;
      final backupJson = exported['json'] as String;
      expect(backupJson, contains('bk_site'));

      final importedSnap = await rpcOk(bridge, 'backupImportJson', {
        'json': backupJson,
      }) as Map<String, dynamic>;
      expect(
        (importedSnap['sites'] as List)
            .any((s) => (s as Map)['key'] == 'bk_site'),
        isTrue,
      );

      // Spider adapter pack & gateway
      final packJson = jsonEncode({
        'schema': 'marco-adapter-pack-v1',
        'id': 'test_pack_1',
        'name': '测试扩展包',
        'version': '1.2.0',
        'rules': [
          {
            'id': 'r1',
            'matchApis': ['csp_CustomDemo'],
            'kind': 't4',
            'scriptUrl': 'http://127.0.0.1:8888/t4',
          },
        ],
      });
      final sp1 = await rpcOk(bridge, 'spiderImportPack', {'json': packJson})
          as Map<String, dynamic>;
      expect((sp1['packs'] as List).length, 1);

      final sp2 = await rpcOk(bridge, 'spiderTogglePack', {
        'id': 'test_pack_1',
        'enabled': false,
      }) as Map<String, dynamic>;
      expect(((sp2['packs'] as List).first as Map)['enabled'], isFalse);

      final sp3 = await rpcOk(bridge, 'spiderRemovePack', {
        'id': 'test_pack_1',
      }) as Map<String, dynamic>;
      expect(sp3['packs'], isEmpty);

      final gw1 = await rpcOk(bridge, 'spiderSaveGateway', {
        'enabled': true,
        'url': 'http://127.0.0.1:9981',
        'token': 'gw_secret_token',
        'deviceName': '测试电视盒子',
      }) as Map<String, dynamic>;
      expect(gw1['gatewayEnabled'], isTrue);
      expect(gw1['hasGatewayToken'], isTrue);

      final gw2 = await rpcOk(bridge, 'spiderSaveGateway', {
        'enabled': true,
        'url': 'http://127.0.0.1:9981',
        'deviceName': '测试电视盒子2',
      }) as Map<String, dynamic>;
      expect(gw2['hasGatewayToken'], isTrue);
      expect(gw2['gatewayDeviceName'], '测试电视盒子2');
    });

    test('settingsUpdate, cacheClear, updateCheck, updateDownload & diagnosticsExport',
        () async {
      final payloadBytes = utf8.encode('fake-macos-zip-payload-v0.7.2');
      final checksum = sha256.convert(payloadBytes).toString();
      final mockUpdateClient = MockClient((http.Request req) async {
        if (req.url.path.endsWith('/macos.json')) {
          return http.Response(
            jsonEncode({
              'platform': 'macos',
              'versionName': '0.7.2',
              'notes': '- 全新原生 SwiftUI 体验',
              'macos': {
                'url':
                    'https://github.com/Pilipala9919/MarcoMovie/releases/download/macos-v0.7.2/MarcoMovie-0.7.2-macos-desktop.zip',
                'size': payloadBytes.length,
                'sha256': checksum,
              },
              'releaseUrl':
                  'https://github.com/Pilipala9919/MarcoMovie/releases/tag/macos-v0.7.2',
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response.bytes(payloadBytes, 200);
      });

      final bridge = await createBridge(updateHttpClient: mockUpdateClient);

      // settingsUpdate
      final updated = await rpcOk(bridge, 'settingsUpdate', {
        'patch': {
          'appThemeMode': 'dark',
          'gridDensity': 'compact',
          'playSpeed': 1.5,
          'skipIntroSec': 45,
          'skipOutroSec': 90,
          'hlsAdStripEnabled': false,
          'diskCacheMaxMb': 256,
          'macosVideoSyncMode': 'smooth_interpolation',
          'macosVideoSyncTscale': 'mitchell',
          'anime4kPreset': 'balanced',
          'liveAutoCategorize': false,
          'liveHideUnreachable': true,
        },
      }) as Map<String, dynamic>;
      final s = updated['settings'] as Map<String, dynamic>;
      expect(s['appThemeMode'], 'dark');
      expect(s['gridDensity'], 'compact');
      expect(s['playSpeed'], 1.5);
      expect(s['skipIntroSec'], 45);
      expect(s['skipOutroSec'], 90);
      expect(s['hlsAdStripEnabled'], isFalse);
      expect(s['diskCacheMaxMb'], 256);
      expect(s['macosVideoSyncMode'], 'smooth_interpolation');
      expect(s['macosVideoSyncTscale'], 'mitchell');
      expect(s['anime4kPreset'], 'balanced');
      expect(s['liveAutoCategorize'], isFalse);
      expect(s['liveHideUnreachable'], isTrue);

      // cacheClear
      final cleared =
          await rpcOk(bridge, 'cacheClear', {'scope': 'all'})
              as Map<String, dynamic>;
      expect((cleared['cacheStats'] as Map)['searchHistoryCount'], 0);

      // updateCheck
      final up = await rpcOk(bridge, 'updateCheck') as Map<String, dynamic>;
      expect(up['currentVersion'], '0.7.1');
      expect(up['remoteVersion'], '0.7.2');
      expect(up['hasUpdate'], isTrue);
      expect(up['isLocalNewer'], isFalse);
      expect(up['checksum'], checksum);
      expect(up['sizeBytes'], payloadBytes.length);

      // updateDownload emits progress & verifies SHA-256
      events.clear();
      final dl = await rpcOk(bridge, 'updateDownload') as Map<String, dynamic>;
      final dlFile = File(dl['filePath'] as String);
      expect(await dlFile.exists(), isTrue);
      expect(events.any((e) => e['event'] == 'updateDownloadProgress'), isTrue);

      // diagnosticsExport writes redacted bundle
      final diag =
          await rpcOk(bridge, 'diagnosticsExport') as Map<String, dynamic>;
      final diagFile = File(diag['filePath'] as String);
      expect(await diagFile.exists(), isTrue);
      expect(
        diag['preview'] as String,
        contains('MARCO MOVIE DIAGNOSTICS BUNDLE'),
      );
    });
  });

  group('Audit Regression Fixes (C-2, C-3, C-5, H-7, M-2)', () {
    test('[C-2] clearVideoSkipRecords aliases clearAllVideoSkips and respects privacy space',
        () async {
      final bridge = await createBridge();

      await rpcOk(bridge, 'setVideoSkip', {
        'siteKey': 'pub_site',
        'videoId': 'v1',
        'introSec': 40,
        'outroSec': 80,
      });
      await rpcOk(bridge, 'setVideoSkip', {
        'siteKey': 'pub_site',
        'videoId': 'v2',
        'introSec': 25,
        'outroSec': 50,
      });
      expect(storage.countVideoSkipRecords(forPrivate: false), 2);

      // Alias clearVideoSkipRecords clears active-space skip records.
      final clearedAlias =
          await rpcOk(bridge, 'clearVideoSkipRecords') as Map<String, dynamic>;
      expect(clearedAlias['cleared'], isTrue);
      expect(clearedAlias['videoSkipRecordCount'], 0);
      expect(storage.countVideoSkipRecords(forPrivate: false), 0);

      // Original clearAllVideoSkips also returns cleared == true.
      await rpcOk(bridge, 'setVideoSkip', {
        'siteKey': 'pub_site',
        'videoId': 'v3',
        'introSec': 15,
      });
      expect(storage.countVideoSkipRecords(forPrivate: false), 1);

      // Clearing inside Privacy Space must NOT wipe public skip records.
      await rpcOk(bridge, 'privacySetPin', {'pin': '2580'});
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'priv_site',
              'name': '私密测试站',
              'type': 1,
              'api': 'http://127.0.0.1:9998/priv',
            },
          ],
        }),
        'isPrivate': true,
        'name': '私密跳过测试订阅',
      });
      await rpcOk(bridge, 'setVideoSkip', {
        'siteKey': 'priv_site',
        'videoId': 'pv1',
        'introSec': 90,
      });
      expect(storage.countVideoSkipRecords(forPrivate: true), 1);

      final clearedPriv =
          await rpcOk(bridge, 'clearVideoSkipRecords') as Map<String, dynamic>;
      expect(clearedPriv['cleared'], isTrue);
      expect(clearedPriv['videoSkipRecordCount'], 0);
      expect(storage.countVideoSkipRecords(forPrivate: true), 0);
      expect(storage.countVideoSkipRecords(forPrivate: false), 1);

      await rpcOk(bridge, 'privacyLock');
      final clearedPub =
          await rpcOk(bridge, 'clearAllVideoSkips') as Map<String, dynamic>;
      expect(clearedPub['cleared'], isTrue);
      expect(clearedPub['videoSkipRecordCount'], 0);
      expect(storage.countVideoSkipRecords(forPrivate: false), 0);
    });

    test('[C-3] cacheClear accepts scope=media and clears DiskBlockCache without touching search history',
        () async {
      final bridge = await createBridge();
      await storage.addSearchKeyword('保留搜索词');
      await DiskBlockCache.instance.setCapacityMb(64);
      await DiskBlockCache.instance.writeBlock(
        'media_cache_regression_key',
        0,
        Uint8List.fromList(List<int>.filled(4096, 0x5A)),
      );
      expect(await DiskBlockCache.instance.currentCacheBytes(), greaterThan(0));

      final res = await rpcOk(bridge, 'cacheClear', {'scope': 'media'})
          as Map<String, dynamic>;
      final stats = res['cacheStats'] as Map<String, dynamic>;
      expect(stats['diskCacheBytes'], 0);
      expect(await DiskBlockCache.instance.currentCacheBytes(), 0);
      expect(storage.getSearchHistory(), contains('保留搜索词'));
    });

    test('[C-5] private space watch history is recorded in isolation and clearHistory only clears active space',
        () async {
      final bridge = await createBridge();

      // 1. Import public site and record public watch history.
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'pub_hist_site',
              'name': '公开站',
              'type': 1,
              'api': 'http://127.0.0.1:9991/pub',
            },
          ],
        }),
        'isPrivate': false,
        'name': '公开订阅',
      });
      await rpcOk(bridge, 'reportPlaybackProgress', {
        'sessionId': 's_pub',
        'siteKey': 'pub_hist_site',
        'videoId': 'pub_v1',
        'title': '公开影片1',
        'poster': '',
        'lineName': '默认',
        'episodeName': '第1集',
        'episodeIndex': 0,
        'positionMs': 30000,
        'durationMs': 120000,
        'paused': true,
      });
      expect(storage.getWatchHistory(forPrivate: false).length, 1);

      // 2. Unlock privacy space, import private site, and record private playback progress.
      await rpcOk(bridge, 'privacySetPin', {'pin': '2580'});
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'priv_hist_site',
              'name': '私密站',
              'type': 1,
              'api': 'http://127.0.0.1:9992/priv',
            },
          ],
        }),
        'isPrivate': true,
        'name': '私密订阅',
      });
      await rpcOk(bridge, 'reportPlaybackProgress', {
        'sessionId': 's_priv',
        'siteKey': 'priv_hist_site',
        'videoId': 'priv_v1',
        'title': '私密影片1',
        'poster': '',
        'lineName': '默认',
        'episodeName': '第1集',
        'episodeIndex': 0,
        'positionMs': 55000,
        'durationMs': 240000,
        'paused': true,
      });

      // Private history MUST NOT leak into public history or WebDAV sync export.
      final pubEntries = storage.getWatchHistory(forPrivate: false);
      expect(pubEntries.map((e) => e.id).toList(), ['pub_v1']);
      expect(storage.exportSyncPayload().contains('priv_v1'), isFalse);

      // Snapshot in Privacy Space shows ONLY private history.
      final privSnap = await rpcOk(bridge, 'bootstrap') as Map<String, dynamic>;
      final privHistory = (privSnap['history'] as List).cast<Map<String, dynamic>>();
      expect(privHistory.length, 1);
      expect(privHistory.first['id'], 'priv_v1');
      expect(privHistory.first['position'], 55000);

      // Clearing history inside Privacy Space wipes ONLY private history, preserving public history.
      final clearedPriv =
          await rpcOk(bridge, 'clearHistory') as Map<String, dynamic>;
      expect(clearedPriv['history'], isEmpty);
      expect(
        storage.getWatchHistory(forPrivate: false).map((e) => e.id).toList(),
        ['pub_v1'],
      );

      // Record another private item, then lock and clear public history.
      await rpcOk(bridge, 'reportPlaybackProgress', {
        'sessionId': 's_priv2',
        'siteKey': 'priv_hist_site',
        'videoId': 'priv_v2',
        'title': '私密影片2',
        'poster': '',
        'lineName': '默认',
        'episodeName': '第2集',
        'episodeIndex': 1,
        'positionMs': 70000,
        'durationMs': 240000,
        'paused': true,
      });
      final lockedSnap =
          await rpcOk(bridge, 'privacyLock') as Map<String, dynamic>;
      expect(
        (lockedSnap['history'] as List).map((e) => (e as Map)['id']).toList(),
        ['pub_v1'],
      );

      // Clearing history inside Public Space wipes ONLY public history, preserving private history.
      final clearedPub =
          await rpcOk(bridge, 'clearHistory') as Map<String, dynamic>;
      expect(clearedPub['history'], isEmpty);
      expect(storage.getWatchHistory(forPrivate: false), isEmpty);

      final reopenedSnap = await rpcOk(bridge, 'privacyUnlock', {'pin': '2580'})
          as Map<String, dynamic>;
      final reopenedHistory =
          (reopenedSnap['history'] as List).cast<Map<String, dynamic>>();
      expect(reopenedHistory.map((e) => e['id']).toList(), ['priv_v2']);
    });

    test('[H-7] netdiskSaveCredential normalizes raw tokens/cookies and rejects unusable credentials',
        () async {
      final bridge = await createBridge();

      // 1. Ali raw 32-char refresh token without ali_token= gets prefixed automatically.
      const rawAliToken = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
      final aliSaved = await rpcOk(bridge, 'netdiskSaveCredential', {
        'drive': 'ali',
        'credential': rawAliToken,
      }) as Map<String, dynamic>;
      final aliStatus = (aliSaved['netdiskStatus'] as List)
          .firstWhere((e) => (e as Map)['drive'] == 'ali') as Map;
      expect(aliStatus['loggedIn'], isTrue);
      expect(storage.getNetdiskCred('ali'), 'ali_token=$rawAliToken');

      // Invalid Ali token returns error and does not wipe existing login.
      final badAli = await rpc(bridge, 'netdiskSaveCredential', {
        'drive': 'ali',
        'credential': 'too_short',
      });
      expect(badAli['ok'], isFalse);
      expect(badAli['code'], 'invalid_credential');
      expect(storage.isNetdiskLoggedIn('ali'), isTrue);

      final badAliKv = await rpc(bridge, 'netdiskSaveCredential', {
        'drive': 'ali',
        'credential': 'foo=bar_not_ali_token_1234567890',
      });
      expect(badAliKv['ok'], isFalse);
      expect(badAliKv['code'], 'invalid_credential');

      // 2. UC cookie normalization & invalid rejection.
      final badUc = await rpc(bridge, 'netdiskSaveCredential', {
        'drive': 'uc',
        'credential': 'not_a_uc_cookie',
      });
      expect(badUc['ok'], isFalse);
      expect(badUc['code'], 'invalid_credential');
      expect(storage.isNetdiskLoggedIn('uc'), isFalse);

      final ucSaved = await rpcOk(bridge, 'netdiskSaveCredential', {
        'drive': 'uc',
        'credential': 'Cookie: __pus=valid_uc_pus_token_12345',
      }) as Map<String, dynamic>;
      final ucStatus = (ucSaved['netdiskStatus'] as List)
          .firstWhere((e) => (e as Map)['drive'] == 'uc') as Map;
      expect(ucStatus['loggedIn'], isTrue);
      expect(storage.getNetdiskCred('uc'), '__pus=valid_uc_pus_token_12345');

      // 3. Baidu cookie normalization & invalid rejection.
      final badBaidu = await rpc(bridge, 'netdiskSaveCredential', {
        'drive': 'baidu',
        'credential': 'bduss=lowercase_ticket_should_fail',
      });
      expect(badBaidu['ok'], isFalse);
      expect(badBaidu['code'], 'invalid_credential');
      expect(storage.isNetdiskLoggedIn('baidu'), isFalse);

      final baiduSaved = await rpcOk(bridge, 'netdiskSaveCredential', {
        'drive': 'baidu',
        'credential': 'Cookie: BDUSS=valid_baidu_bduss_12345; STOKEN=valid_stoken',
      }) as Map<String, dynamic>;
      final baiduStatus = (baiduSaved['netdiskStatus'] as List)
          .firstWhere((e) => (e as Map)['drive'] == 'baidu') as Map;
      expect(baiduStatus['loggedIn'], isTrue);

      // 4. Quark validated session JSON accepted; unusable raw garbage rejected.
      final badQuark = await rpc(bridge, 'netdiskSaveCredential', {
        'drive': 'quark',
        'credential': 'garbage_without_pus',
      });
      expect(badQuark['ok'], isFalse);
      expect(badQuark['code'], 'invalid_credential');
      expect(storage.isNetdiskLoggedIn('quark'), isFalse);

      const pusValue = 'quark_pus_identity_123456';
      final validQuarkSession = QuarkAccountSession(
        cookie: '__pus=$pusValue; __puus=quark_puus_987654',
        driveSt: 'valid_drive_st_123',
        accountId: sha256.convert(utf8.encode(pusValue)).toString(),
        validatedAt: DateTime.now().toUtc(),
      );
      final quarkSaved = await rpcOk(bridge, 'netdiskSaveCredential', {
        'drive': 'quark',
        'credential': validQuarkSession.toCredential(),
      }) as Map<String, dynamic>;
      final quarkStatus = (quarkSaved['netdiskStatus'] as List)
          .firstWhere((e) => (e as Map)['drive'] == 'quark') as Map;
      expect(quarkStatus['loggedIn'], isTrue);
    });

    test('[M-2] fetchDetail returns recommendedLineIndex based on quality/drive preference and clamps safely',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));
      final baseUrl = 'http://127.0.0.1:${server.port}';
      server.listen((HttpRequest req) async {
        req.response.headers.contentType = ContentType.json;
        final ids = req.uri.queryParameters['ids'] ?? '';
        if (ids == 'multi_line') {
          req.response.write(jsonEncode({
            'code': 1,
            'page': 1,
            'pagecount': 1,
            'list': [
              {
                'vod_id': 'multi_line',
                'vod_name': '多线路测试片',
                'vod_play_from': r'非凡m3u8$$$夸父原画4K$$$阿狸原画4K',
                'vod_play_url':
                    '正片\$$baseUrl/hls.m3u8\$\$\$正片\$$baseUrl/quark.mp4\$\$\$正片\$$baseUrl/ali.mp4',
              },
            ],
          }));
        } else if (ids == 'no_lines') {
          req.response.write(jsonEncode({
            'code': 1,
            'page': 1,
            'pagecount': 1,
            'list': [
              {
                'vod_id': 'no_lines',
                'vod_name': '无线路测试片',
                'vod_play_from': '',
                'vod_play_url': '',
              },
            ],
          }));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final bridge = await createBridge();
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'rec_site',
              'name': '线路推荐测试站',
              'type': 1,
              'api': '$baseUrl/api.php/provide/vod',
            },
          ],
        }),
      });

      // Prefer 4k_netdisk with Ali logged in and prioritized first -> index 2 ('阿狸原画4K').
      await rpcOk(bridge, 'netdiskSaveCredential', {
        'drive': 'ali',
        'credential': 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
      });
      await rpcOk(bridge, 'netdiskSetOrder', {
        'order': ['ali', 'quark', 'uc', 'baidu'],
      });
      await rpcOk(bridge, 'settingsUpdate', {
        'patch': {'preferredQuality': '4k_netdisk'},
      });

      final detailAli = await rpcOk(bridge, 'fetchDetail', {
        'siteKey': 'rec_site',
        'videoId': 'multi_line',
        'title': '多线路测试片',
      }) as Map<String, dynamic>;
      expect(detailAli['recommendedLineIndex'], 2);

      // Prefer fast_hls -> index 0 ('非凡m3u8').
      await rpcOk(bridge, 'settingsUpdate', {
        'patch': {'preferredQuality': 'fast_hls'},
      });
      final detailHls = await rpcOk(bridge, 'fetchDetail', {
        'siteKey': 'rec_site',
        'videoId': 'multi_line',
        'title': '多线路测试片',
      }) as Map<String, dynamic>;
      expect(detailHls['recommendedLineIndex'], 0);

      // Empty lines -> safely clamped to 0.
      final detailEmpty = await rpcOk(bridge, 'fetchDetail', {
        'siteKey': 'rec_site',
        'videoId': 'no_lines',
        'title': '无线路测试片',
      }) as Map<String, dynamic>;
      expect(detailEmpty['recommendedLineIndex'], 0);
    });
  });

  group('Worker 1 Audited Regression Fixes', () {
    test(
        '[Upgrade Crash] legacy integer macos_official_notice_ack_version = 1 does NOT crash bootstrap and reports officialNoticeAcknowledged == true',
        () async {
      final bridge = await createBridge(
        initialPrefs: const <String, Object>{
          MacosHeadlessCoreBridge.keyOfficialNoticeAckVersion: 1,
        },
      );

      final snap = await rpcOk(bridge, 'bootstrap') as Map<String, dynamic>;
      expect(snap['officialNoticeAcknowledged'], isTrue);
      expect(snap['officialNoticeAckVersion'], '0.7.1');

      // Overwriting via acknowledgeOfficialNotice / ackOfficialNotice succeeds cleanly over prior int.
      final ackRes = await rpcOk(bridge, 'acknowledgeOfficialNotice', {
        'version': '0.7.1',
      }) as Map<String, dynamic>;
      expect(ackRes['success'], isTrue);
      expect(ackRes['officialNoticeAcknowledged'], isTrue);
      expect(ackRes['officialNoticeAckVersion'], '0.7.1');

      final snapAfter =
          await rpcOk(bridge, 'bootstrap') as Map<String, dynamic>;
      expect(snapAfter['officialNoticeAcknowledged'], isTrue);
      expect(snapAfter['officialNoticeAckVersion'], '0.7.1');

      // Legacy int 0 is treated as unacknowledged without crashing.
      final unackedBridge = await createBridge(
        initialPrefs: const <String, Object>{
          MacosHeadlessCoreBridge.keyOfficialNoticeAckVersion: 0,
        },
      );
      final snapZero =
          await rpcOk(unackedBridge, 'bootstrap') as Map<String, dynamic>;
      expect(snapZero['officialNoticeAcknowledged'], isFalse);
      expect(snapZero['officialNoticeAckVersion'], '');
    });

    test(
        '[#2C & #2D] reportPlaybackProgress ignores synthetic siteKeys and records public history & public skip/scrape overrides even when privacy mode is unlocked',
        () async {
      final bridge = await createBridge();
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'pub_vod_site',
              'name': '公开影视站',
              'type': 1,
              'api': 'http://127.0.0.1:9989/pub',
            },
          ],
        }),
        'isPrivate': false,
        'name': '公开订阅',
      });

      // Synthetic siteKeys must never pollute watch history.
      for (final syntheticKey in <String>[
        '__local_file__',
        '__offline_download__',
        '__quark_owned__',
        '__synthetic_other__',
      ]) {
        await rpcOk(bridge, 'reportPlaybackProgress', {
          'sessionId': 'sess_$syntheticKey',
          'siteKey': syntheticKey,
          'videoId': 'vid_syn',
          'title': '本地或离线文件',
          'poster': '',
          'lineName': '本地',
          'episodeName': '正片',
          'episodeIndex': 0,
          'positionMs': 42000,
          'durationMs': 180000,
          'paused': true,
        });
      }
      expect(storage.getWatchHistory(forPrivate: false), isEmpty);
      expect(storage.getWatchHistory(forPrivate: true), isEmpty);

      // Unlock Privacy Space, then play a PUBLIC site video -> public watch history MUST still be recorded!
      await rpcOk(bridge, 'privacySetPin', {'pin': '2468'});
      expect(bridge.isPrivateUnlocked, isTrue);

      await rpcOk(bridge, 'reportPlaybackProgress', {
        'sessionId': 'sess_pub_while_unlocked',
        'siteKey': 'pub_vod_site',
        'videoId': 'pub_vid_88',
        'title': '公开电影',
        'poster': '',
        'lineName': '蓝光',
        'episodeName': '正片',
        'episodeIndex': 0,
        'positionMs': 95000,
        'durationMs': 360000,
        'paused': true,
      });
      final pubHistory = storage.getWatchHistory(forPrivate: false);
      expect(pubHistory.length, 1);
      expect(pubHistory.first.site, 'pub_vod_site');
      expect(pubHistory.first.id, 'pub_vid_88');
      expect(pubHistory.first.position, 95000);

      // Public site skip & scrape override saved while privacy is unlocked go to persistent public bucket.
      await rpcOk(bridge, 'setVideoSkip', {
        'siteKey': 'pub_vod_site',
        'videoId': 'pub_vid_88',
        'introSec': 35,
        'outroSec': 75,
      });
      await rpcOk(bridge, 'saveScrapeOverride', {
        'siteKey': 'pub_vod_site',
        'videoId': 'pub_vid_88',
        'override': {
          'title': '公开电影校准',
          'seasonNumber': 1,
        },
      });
      await rpcOk(bridge, 'privacyLock');
      expect(
        storage.getVideoSkipIntroSec(
          'pub_vod_site',
          'pub_vid_88',
          isPrivate: false,
        ),
        35,
      );
      expect(
        storage
            .getSeriesScrapeOverride(
              'pub_vod_site',
              'pub_vid_88',
              isPrivate: false,
            )
            ?.matchedTitle,
        '公开电影校准',
      );
    });

    test(
        '[#2B & #3A] saveScrapeOverride preserves non-numeric danmuAnimeId String and clears seasonNumber / danmuAnimeId when null or empty/0',
        () async {
      final bridge = await createBridge();

      final saved1 = await rpcOk(bridge, 'saveScrapeOverride', {
        'siteKey': 'scrape_site',
        'videoId': 'vid_alpha',
        'override': {
          'title': '葬送的芙莉莲',
          'seasonNumber': 2,
          'episodeOffset': 4,
          'hideSpecials': true,
          'danmuAnimeId': 'bgm_subject_400602',
          'danmuAnimeTitle': 'Frieren S2',
        },
      }) as Map<String, dynamic>;

      final ov1 = saved1['override'] as Map<String, dynamic>;
      expect(ov1['danmuAnimeId'], 'bgm_subject_400602');
      expect(ov1['seasonNumber'], 2);
      expect(ov1['danmuAnimeTitle'], 'Frieren S2');

      // Clear via empty string & seasonNumber == 0 while keeping title.
      final saved2 = await rpcOk(bridge, 'saveScrapeOverride', {
        'siteKey': 'scrape_site',
        'videoId': 'vid_alpha',
        'override': {
          'title': '葬送的芙莉莲',
          'seasonNumber': 0,
          'danmuAnimeId': '',
        },
      }) as Map<String, dynamic>;
      final ov2 = saved2['override'] as Map<String, dynamic>;
      expect(ov2['seasonNumber'], isNull);
      expect(ov2['danmuAnimeId'], '');

      // Set again, then clear via explicit nulls.
      await rpcOk(bridge, 'saveScrapeOverride', {
        'siteKey': 'scrape_site',
        'videoId': 'vid_alpha',
        'override': {
          'title': '葬送的芙莉莲',
          'seasonNumber': 3,
          'danmuAnimeId': 'custom:anime:77',
        },
      });
      final saved3 = await rpcOk(bridge, 'saveScrapeOverride', {
        'siteKey': 'scrape_site',
        'videoId': 'vid_alpha',
        'override': {
          'title': '葬送的芙莉莲',
          'seasonNumber': null,
          'danmuAnimeId': null,
        },
      }) as Map<String, dynamic>;
      final ov3 = saved3['override'] as Map<String, dynamic>;
      expect(ov3['seasonNumber'], isNull);
      expect(ov3['danmuAnimeId'], '');
    });

    test(
        '[#5D & DownloadService Leak] releasePlaybackLease while resolvePlayback is in flight cancels and closes CloudMediaLease without leaking, and DownloadService closes CloudMediaLease',
        () async {
      final resolveStarted = Completer<void>();
      final allowResolveFinish = Completer<void>();
      CloudMediaLease? openedInFlightLease;

      final hookedClient = _HookedCmsClient(
        onResolveEpisode: (site, episode) async {
          if (!resolveStarted.isCompleted) {
            resolveStarted.complete();
          }
          await allowResolveFinish.future;
          final lease = await CloudMediaLease.open(
            target: Uri.parse('https://drive.quark.cn/stream/movie_4k.mp4'),
            headers: const {'Cookie': '__pus=test'},
            isCancelled: () => false,
            isCurrent: () async => true,
            provider: CloudMediaProvider.quark,
            client: MockClient((_) async => http.Response('', 200)),
          );
          openedInFlightLease = lease;
          return CmsEpisode(
            name: episode.name,
            url: lease.url.toString(),
            playbackSession: <String, Object?>{'cloudMediaLease': lease},
          );
        },
      );

      final bridge = await createBridge(cmsClient: hookedClient);
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'slow_cloud_site',
              'name': '慢速云盘站',
              'type': 1,
              'api': 'http://127.0.0.1:9987/vod',
            },
          ],
        }),
      });

      final resolveFuture = rpc(bridge, 'resolvePlayback', {
        'sessionId': 'inflight_sess_1',
        'siteKey': 'slow_cloud_site',
        'videoId': 'v_cloud',
        'title': '测试4K',
        'lineName': '夸克原画',
        'episodeIndex': 0,
        'isLive': false,
        'episode': {
          'name': '正片',
          'url': 'https://pan.quark.cn/s/abcdef123456',
        },
      });

      await resolveStarted.future;
      expect(bridge.inFlightResolutionCount, 1);

      // Release lease BEFORE resolveEpisodeForPlayback finishes!
      await rpcOk(bridge, 'releasePlaybackLease', {
        'sessionId': 'inflight_sess_1',
      });
      allowResolveFinish.complete();

      final cancelEnv = await resolveFuture;
      expect(cancelEnv['ok'], isFalse);
      expect(bridge.activeLeaseCount, 0);
      expect(bridge.inFlightResolutionCount, 0);

      // Allow the background late-completion cleanup microtask to settle and verify CloudMediaLease is closed!
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(openedInFlightLease, isNotNull);
      expect(
        () => openedInFlightLease!
            .urlFor(Uri.parse('https://drive.quark.cn/stream/other.mp4')),
        throwsFormatException,
      );

      // Also verify DownloadService._run closes CloudMediaLease in finally when task completes/fails!
      CloudMediaLease? downloadCloudLease;
      final dlChecked = Completer<void>();
      final dlClient = _HookedCmsClient(
        onResolveEpisode: (site, episode) async {
          final lease = await CloudMediaLease.open(
            target: Uri.parse('https://drive.quark.cn/stream/dl_ep1.mp4'),
            headers: const {'Cookie': '__pus=test'},
            isCancelled: () => false,
            isCurrent: () async => true,
            provider: CloudMediaProvider.quark,
            client: MockClient((_) async => http.Response('', 200)),
          );
          downloadCloudLease = lease;
          return CmsEpisode(
            name: episode.name,
            url: 'not-an-http-url://force-fast-fail',
            playbackSession: <String, Object?>{'cloudMediaLease': lease},
          );
        },
      );
      final customDlService = DownloadService.forTesting(
        client: dlClient,
        rootDirectory: tempDir,
      );
      void listener() {
        final tasks = customDlService.tasks;
        if (tasks.isNotEmpty &&
            tasks.first.status == DownloadStatus.failed &&
            !dlChecked.isCompleted) {
          dlChecked.complete();
        }
      }
      customDlService.addListener(listener);
      addTearDown(() => customDlService.removeListener(listener));

      customDlService.enqueue(
        site: const CmsSite(
          key: 'cloud_dl_site',
          name: '云盘下载站',
          type: 1,
          api: 'http://127.0.0.1:9986/vod',
        ),
        video: const CmsVideo(id: 'dl_v1', title: '下载测试'),
        line: const CmsLine(
          name: '夸克线',
          episodes: [
            CmsEpisode(name: '第1集', url: 'https://pan.quark.cn/s/dl123'),
          ],
        ),
        episodeIndexes: const [0],
      );

      await dlChecked.future.timeout(const Duration(seconds: 5));
      expect(downloadCloudLease, isNotNull);
      expect(
        () => downloadCloudLease!
            .urlFor(Uri.parse('https://drive.quark.cn/stream/another.mp4')),
        throwsFormatException,
      );
    });

    test(
        '[#2A, #2E, #2F, #5C, #5E, #5F] danmu sourceOrigin & ambiguous candidate guard, provider.close(), downloadEnqueue addedCount, updateDownload no auto-reveal, and prebuffer cache adoption',
        () async {
      final lowBound1 = DandanplayProvider.encodeBoundEpisodeId(
        'https://danmu-b.example.test',
        '2001',
      );
      final lowBound2 = DandanplayProvider.encodeBoundEpisodeId(
        'https://danmu-b.example.test',
        '2002',
      );
      final fakeDanmu = _FakeDanmuProvider(
        candidates: [
          DanmuCandidate(
            sourceOrigin: 'https://danmu-b.example.test',
            animeId: '88',
            animeTitle: '某番剧 第一季',
            boundEpisodeId: lowBound1,
            episodeTitle: '第1话',
            confidence: 0.40, // Below autoBindMinConfidence (0.55)
          ),
          DanmuCandidate(
            sourceOrigin: 'https://danmu-b.example.test',
            animeId: '89',
            animeTitle: '某番剧 第二季',
            boundEpisodeId: lowBound2,
            episodeTitle: '第1话',
            confidence: 0.38,
          ),
        ],
        commentsByBoundId: {
          lowBound1: const [
            DanmuItem(
              id: 'wrong1',
              timeMs: 1000,
              mode: 1,
              rgbColor: 0xFFFFFF,
              text: '不该自动加载的弹幕',
            ),
          ],
        },
      );

      var revealCount = 0;
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      final nonLoopbackHost = interfaces
          .expand((iface) => iface.addresses)
          .where((addr) => !addr.isLoopback)
          .map((addr) => addr.address)
          .firstOrNull ??
          '0.0.0.0';
      final mediaServer = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      addTearDown(() async => mediaServer.close(force: true));
      String? seenPrebufferUa;
      mediaServer.listen((req) async {
        seenPrebufferUa = req.headers.value(HttpHeaders.userAgentHeader);
        req.response.statusCode = 200;
        req.response.add(List<int>.filled(2048, 0x33));
        await req.response.close();
      });

      final hookedClient = _HookedCmsClient(
        onResolveEpisode: (site, episode) async {
          return CmsEpisode(
            name: episode.name,
            url: Uri(
              scheme: 'http',
              host: nonLoopbackHost,
              port: mediaServer.port,
              path: '/resolved_next.mp4',
            ).toString(),
          );
        },
      );

      final payloadBytes = utf8.encode('fake-update-zip');
      final checksum = sha256.convert(payloadBytes).toString();
      final mockUpdateClient = MockClient((req) async {
        if (req.url.path.endsWith('/macos.json')) {
          return http.Response(
            jsonEncode({
              'platform': 'macos',
              'versionName': '0.7.2',
              'notes': 'notes',
              'macos': {
                'url':
                    'https://github.com/Pilipala9919/MarcoMovie/releases/download/macos-v0.7.2/MarcoMovie-0.7.2-macos-desktop.zip',
                'size': payloadBytes.length,
                'sha256': checksum,
              },
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response.bytes(payloadBytes, 200);
      });

      final bridge = await createBridge(
        cmsClient: hookedClient,
        danmuProviderFactory: (_) => fakeDanmu,
        updateHttpClient: mockUpdateClient,
        revealInFinderFn: (_) async {
          revealCount++;
          return true;
        },
      );

      await rpcOk(bridge, 'danmuSaveSettings', {
        'settings': {
          'enabled': true,
          'serverUrls':
              'https://danmu-a.example.test\nhttps://danmu-b.example.test',
        },
      });

      // 1. Ambiguous / low-confidence candidates MUST NOT auto-bind to candidates.first!
      final unmatched = await rpcOk(bridge, 'danmuMatchAndOpen', {
        'queryTitle': '某番剧',
        'episodeNumber': 1,
        'sourceOrigin': 'https://danmu-b.example.test',
      }) as Map<String, dynamic>;
      expect(fakeDanmu.lastMatchQuery?.originOverride, 'https://danmu-b.example.test');
      expect(unmatched['matched'], isFalse);
      expect(unmatched['sessionId'], '');
      expect(unmatched['comments'], isEmpty);
      expect((unmatched['candidates'] as List).length, 2);
      expect(fakeDanmu.closeCount, greaterThanOrEqualTo(1));

      // 2. downloadEnqueue includes addedCount alongside downloads.
      final dlRes = await rpcOk(bridge, 'downloadEnqueue', {
        'siteKey': 'demo_dl',
        'videoId': 'v100',
        'title': '测试剧',
        'poster': '',
        'lineName': '默认',
        'episodes': [
          {
            'index': 0,
            'episode': {
              'name': '第1集',
              'url': 'http://127.0.0.1:1/test.mp4',
            },
          },
        ],
      }) as Map<String, dynamic>;
      expect(dlRes['addedCount'], 1);

      // 3. updateDownload does NOT auto-reveal in Finder (revealCount stays 0).
      await rpcOk(bridge, 'updateCheck');
      final upDl = await rpcOk(bridge, 'updateDownload') as Map<String, dynamic>;
      expect((upDl['filePath'] as String), isNotEmpty);
      expect(revealCount, 0);

      // 4. prebufferNextEpisode caches resolved episode (~90s TTL) & injects default User-Agent,
      //    so subsequent resolvePlayback adopts it without calling resolveEpisodeForPlayback twice!
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'prebuf_site',
              'name': '预缓冲测试站',
              'type': 1,
              'api': 'http://127.0.0.1:9985/vod',
            },
          ],
        }),
      });
      await rpcOk(bridge, 'settingsUpdate', {
        'patch': {
          'nextEpisodePrebufferEnabled': true,
          'nextEpisodePrebufferMaxMb': 4,
          'diskCacheMaxMb': 64,
        },
      });
      hookedClient.resolveEpisodeCallCount = 0;

      final prebufRes = await rpcOk(bridge, 'prebufferNextEpisode', {
        'siteKey': 'prebuf_site',
        'episode': {
          'name': '第2集',
          'url': 'https://cms-parse.example.test/play/ep2.html',
        },
      }) as Map<String, dynamic>;
      expect(prebufRes['started'], isTrue);
      expect(seenPrebufferUa, isNotNull);
      expect(seenPrebufferUa, contains('Mozilla/5.0'));
      expect(hookedClient.resolveEpisodeCallCount, 1);

      // Now resolvePlayback for the exact same next episode -> adopts cached CmsEpisode (callCount stays 1)!
      final adopted = await rpcOk(bridge, 'resolvePlayback', {
        'sessionId': 'sess_adopted',
        'siteKey': 'prebuf_site',
        'videoId': 'vid_prebuf',
        'title': '预缓冲剧集',
        'lineName': '默认',
        'episodeIndex': 1,
        'isLive': false,
        'episode': {
          'name': '第2集',
          'url': 'https://cms-parse.example.test/play/ep2.html',
        },
      }) as Map<String, dynamic>;
      expect(hookedClient.resolveEpisodeCallCount, 1);
      expect((adopted['playUrl'] as String), isNotEmpty);
      await rpcOk(bridge, 'releasePlaybackLease', {'sessionId': 'sess_adopted'});
    });
  });

  group('Task 4: Fast Detail RPC, Direct Playback Fast-Path & Concurrent PlayableDetail',
      () {
    test(
        'fetchDetail returns immediately without blocking on slow background enrichment and emits detailEnriched asynchronously',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));
      final baseUrl = 'http://127.0.0.1:${server.port}';
      server.listen((HttpRequest req) async {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'code': 1,
          'page': 1,
          'pagecount': 1,
          'list': [
            {
              'vod_id': 'fast_101',
              'vod_name': '星际穿越',
              'vod_pic': '$baseUrl/poster.jpg',
              'vod_remarks': '4K HDR',
              'vod_year': '2014',
              'vod_actor': '马修·麦康纳, 安妮·海瑟薇',
              'vod_play_from': '极速直链',
              'vod_play_url': '正片\$$baseUrl/media/interstellar.m3u8',
            },
          ],
        }));
        await req.response.close();
      });

      final enrichStarted = Completer<void>();
      final allowEnrichFinish = Completer<void>();

      final bridge = await createBridge(
        detailEnricher: ({
          required CmsSite site,
          required CmsVideo video,
          required bool Function() isCancelled,
        }) async {
          if (!enrichStarted.isCompleted) enrichStarted.complete();
          await allowEnrichFinish.future;
          if (isCancelled()) return null;
          return <String, dynamic>{
            'doubanScore': 9.4,
            'badges': const <String>['4K', 'HDR', 'IMAX'],
            'cast': const <Map<String, dynamic>>[
              {'name': '马修·麦康纳', 'role': '主演', 'avatarUrl': ''},
            ],
          };
        },
      );

      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'fast_detail_site',
              'name': '极速详情站',
              'type': 1,
              'api': '$baseUrl/api.php/provide/vod',
            },
          ],
        }),
      });

      events.clear();
      final sw = Stopwatch()..start();
      final detail = await rpcOk(bridge, 'fetchDetail', {
        'siteKey': 'fast_detail_site',
        'videoId': 'fast_101',
        'title': '星际穿越',
      }) as Map<String, dynamic>;
      sw.stop();

      // Detail payload with play lines returns immediately while enricher is still blocked!
      expect(allowEnrichFinish.isCompleted, isFalse);
      expect(sw.elapsedMilliseconds, lessThan(1500));
      final video = detail['video'] as Map<String, dynamic>;
      expect(video['title'], '星际穿越');
      final lines = video['lines'] as List;
      expect(lines, hasLength(1));
      expect(
        ((lines.first as Map)['episodes'] as List),
        hasLength(1),
      );
      expect(
        events.any((e) => e['event'] == 'detailEnriched'),
        isFalse,
      );

      // Once slow enrichment finishes in background, detailEnriched event is pushed via onCoreEvent.
      await enrichStarted.future.timeout(const Duration(seconds: 2));
      allowEnrichFinish.complete();
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (!events.any((e) => e['event'] == 'detailEnriched') &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      final enrichedEvent = events.firstWhere(
        (e) => e['event'] == 'detailEnriched',
      );
      final payload = enrichedEvent['payload'] as Map<String, dynamic>;
      expect(payload['siteKey'], 'fast_detail_site');
      expect(payload['videoId'], 'fast_101');
      expect(payload['doubanScore'], 9.4);
      expect(payload['badges'], contains('IMAX'));
      expect((payload['cast'] as List), hasLength(1));
    });

    test(
        'resolvePlayback fast-paths direct .m3u8 and .mp4 streams with headers without invoking resolveEpisodeForPlayback or serial probes',
        () async {
      final hookedClient = _HookedCmsClient(
        onResolveEpisode: (site, episode) async {
          fail(
            'resolveEpisodeForPlayback must be bypassed for direct playable stream: ${episode.url}',
          );
        },
      );

      final bridge = await createBridge(cmsClient: hookedClient);
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'direct_fast_site',
              'name': '直连极速站',
              'type': 1,
              'api': 'http://127.0.0.1:9981/api.php/provide/vod',
            },
          ],
        }),
      });

      // Disable HLS ad-stripping & disk block cache so direct streams pass straight through with headers.
      await rpcOk(bridge, 'settingsUpdate', {
        'patch': {
          'hlsAdStripEnabled': false,
          'diskCacheMaxMb': 0,
        },
      });

      // 1. Direct .m3u8 stream with Referer header -> immediate direct URL + headers, zero lease, zero resolveEpisodeForPlayback!
      final m3u8Sw = Stopwatch()..start();
      final m3u8Res = await rpcOk(bridge, 'resolvePlayback', {
        'sessionId': 'sess_fast_m3u8',
        'siteKey': 'direct_fast_site',
        'videoId': 'v_hls',
        'title': '直连HLS测试',
        'lineName': '直连线路',
        'episodeIndex': 0,
        'isLive': false,
        'episode': {
          'name': '第1集',
          'url': 'https://cdn.example.test/vod/stream/index.m3u8?token=abc',
          'headers': {'Referer': 'https://player.example.test/'},
        },
      }) as Map<String, dynamic>;
      m3u8Sw.stop();

      expect(hookedClient.resolveEpisodeCallCount, 0);
      expect(m3u8Sw.elapsedMilliseconds, lessThan(500));
      expect(
        m3u8Res['playUrl'],
        'https://cdn.example.test/vod/stream/index.m3u8?token=abc',
      );
      final m3u8Headers = m3u8Res['headers'] as Map<String, dynamic>;
      expect(m3u8Headers['Referer'], 'https://player.example.test/');
      expect(m3u8Headers['User-Agent'], isNotEmpty);

      // 2. Direct .mp4 stream -> immediate direct URL + headers, zero resolveEpisodeForPlayback!
      final mp4Res = await rpcOk(bridge, 'resolvePlayback', {
        'sessionId': 'sess_fast_mp4',
        'siteKey': 'direct_fast_site',
        'videoId': 'v_mp4',
        'title': '直连MP4测试',
        'lineName': '直连线路',
        'episodeIndex': 0,
        'isLive': false,
        'episode': {
          'name': '正片 4K',
          'url': 'https://cdn.example.test/vod/movie_4k.mp4',
          'headers': {'Referer': 'https://vod.example.test/'},
        },
      }) as Map<String, dynamic>;

      expect(hookedClient.resolveEpisodeCallCount, 0);
      expect(mp4Res['playUrl'], 'https://cdn.example.test/vod/movie_4k.mp4');
      final mp4Headers = mp4Res['headers'] as Map<String, dynamic>;
      expect(mp4Headers['Referer'], 'https://vod.example.test/');
      expect(mp4Headers['User-Agent'], isNotEmpty);

      await rpcOk(bridge, 'releasePlaybackLease', {'sessionId': 'sess_fast_m3u8'});
      await rpcOk(bridge, 'releasePlaybackLease', {'sessionId': 'sess_fast_mp4'});
    });

    test(
        'concurrent playableDetail returns immediately on first high-confidence match without waiting for hanging slow sources',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));
      final baseUrl = 'http://127.0.0.1:${server.port}';
      final hangingGate = Completer<void>();
      addTearDown(() {
        if (!hangingGate.isCompleted) hangingGate.complete();
      });

      var slowSiteHits = 0;
      var fastSiteHits = 0;

      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        final params = req.uri.queryParameters;
        final ids = params['ids'] ?? '';
        req.response.headers.contentType = ContentType.json;

        if (path == '/slow/vod') {
          slowSiteHits++;
          // Simulate a broken/hanging source that would stall Future.wait for 10 seconds!
          await Future.any<void>([
            hangingGate.future,
            Future<void>.delayed(const Duration(seconds: 10)),
          ]);
          req.response.write(jsonEncode({'code': 1, 'list': []}));
        } else if (path == '/fuzzy/vod') {
          if (ids.isNotEmpty) {
            req.response.write(jsonEncode({
              'code': 1,
              'list': [
                {
                  'vod_id': ids,
                  'vod_name': '沙丘2 幕后花絮特辑',
                  'vod_play_from': '花絮线',
                  'vod_play_url': '花絮\$$baseUrl/media/bonus.m3u8',
                },
              ],
            }));
          } else {
            req.response.write(jsonEncode({
              'code': 1,
              'list': [
                {
                  'vod_id': 'fuzzy_1',
                  'vod_name': '沙丘2 幕后花絮特辑',
                },
              ],
            }));
          }
        } else if (path == '/fast_exact/vod') {
          fastSiteHits++;
          // Slight delay (40ms) so fuzzy site responds earlier, verifying exact match still wins cleanly!
          await Future<void>.delayed(const Duration(milliseconds: 40));
          if (ids.isNotEmpty) {
            req.response.write(jsonEncode({
              'code': 1,
              'list': [
                {
                  'vod_id': ids,
                  'vod_name': '沙丘：2',
                  'vod_year': '2024',
                  'vod_play_from': '蓝光极速',
                  'vod_play_url': '正片\$$baseUrl/media/dune2_exact.m3u8',
                },
              ],
            }));
          } else {
            req.response.write(jsonEncode({
              'code': 1,
              'list': [
                {
                  'vod_id': 'exact_77',
                  'vod_name': '沙丘：2',
                  'vod_year': '2024',
                },
              ],
            }));
          }
        } else {
          req.response.statusCode = 404;
        }
        try {
          await req.response.close();
        } catch (_) {}
      });

      final bridge = await createBridge();
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'slow_hanging_site',
              'name': '超慢卡死源',
              'type': 1,
              'api': '$baseUrl/slow/vod',
              'searchable': 1,
            },
            {
              'key': 'fuzzy_site',
              'name': '模糊匹配源',
              'type': 1,
              'api': '$baseUrl/fuzzy/vod',
              'searchable': 1,
            },
            {
              'key': 'fast_exact_site',
              'name': '精准高速源',
              'type': 1,
              'api': '$baseUrl/fast_exact/vod',
              'searchable': 1,
            },
          ],
        }),
      });

      final sw = Stopwatch()..start();
      final detail = await rpcOk(bridge, 'fetchDetail', {
        'siteKey': '__curated__',
        'videoId': 'curated:dune2',
        'title': '沙丘2',
        'resolveCurated': true,
      }) as Map<String, dynamic>;
      sw.stop();

      // Must return immediately on the exact/normalized title hit (`沙丘：2` -> `沙丘2`)
      // well before slow_hanging_site's 10s delay!
      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(slowSiteHits, greaterThanOrEqualTo(1));
      expect(fastSiteHits, greaterThanOrEqualTo(1));
      expect(detail['siteKey'], 'fast_exact_site');
      final video = detail['video'] as Map<String, dynamic>;
      expect(video['id'], 'exact_77');
      final lines = video['lines'] as List;
      expect(lines, hasLength(1));
      expect(
        (((lines.first as Map)['episodes'] as List).first as Map)['url'],
        '$baseUrl/media/dune2_exact.m3u8',
      );
    });
  });

  group('Wave 2: TMDB Artwork RPCs, Netdisk Auto-Sync/Audit & Fast Search Streaming',
      () {
    test(
        'tmdbSaveConfig, tmdbGetConfig, tmdbTestConnection, tmdbResolvePoster, tmdbClearCache, and non-blocking artwork enrichment',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        TmdbArtworkService.currentConfig = const TmdbConfig();
        await TmdbArtworkService.instance.clearCache();
        TmdbArtworkService.instance.configureCacheFile(null);
        await server.close(force: true);
      });
      final baseUrl = 'http://127.0.0.1:${server.port}';
      const validKey = 'tmdb_v3_test_key_0123456789abcdef';

      server.listen((HttpRequest req) async {
        req.response.headers.contentType = ContentType.json;
        final path = req.uri.path;
        final params = req.uri.queryParameters;

        if (path == '/3/configuration') {
          if (params['api_key'] != validKey) {
            req.response.statusCode = 401;
            req.response.write(jsonEncode({'status_message': 'Invalid API key'}));
          } else {
            req.response.write(jsonEncode({
              'images': {
                'secure_base_url': '$baseUrl/img/t/p/',
                'poster_sizes': ['w500', 'original'],
                'backdrop_sizes': ['w1280', 'original'],
              },
            }));
          }
        } else if (path == '/3/search/multi' ||
            path == '/3/search/movie' ||
            path == '/3/search/tv') {
          if (params['api_key'] != validKey) {
            req.response.statusCode = 401;
            req.response.write(jsonEncode({'results': []}));
          } else {
            req.response.write(jsonEncode({
              'results': [
                {
                  'id': 693134,
                  'media_type': 'movie',
                  'title': '沙丘2',
                  'original_title': 'Dune: Part Two',
                  'release_date': '2024-02-27',
                  'poster_path': '/dune2_poster.jpg',
                  'backdrop_path': '/dune2_backdrop.jpg',
                  'overview': '保罗·厄崔迪与弗雷曼人携手踏上复仇之路。',
                  'vote_average': 8.3,
                  'popularity': 312.5,
                },
              ],
            }));
          }
        } else if (path == '/cms/vod') {
          final ids = params['ids'] ?? '';
          if (ids.isNotEmpty) {
            req.response.write(jsonEncode({
              'code': 1,
              'page': 1,
              'pagecount': 1,
              'list': [
                {
                  'vod_id': ids,
                  'vod_name': '沙丘2',
                  'vod_pic': '',
                  'vod_year': '2024',
                  'vod_content': '',
                  'vod_play_from': '直连',
                  'vod_play_url': '正片\$$baseUrl/media/dune2.m3u8',
                },
              ],
            }));
          } else {
            req.response.write(jsonEncode({
              'code': 1,
              'page': 1,
              'pagecount': 1,
              'class': [
                {'type_id': 1, 'type_name': '电影'},
              ],
              'list': [
                {
                  'vod_id': 'v_missing_poster',
                  'vod_name': '沙丘2',
                  'vod_pic': '',
                  'vod_year': '2024',
                },
              ],
            }));
          }
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final bridge = await createBridge();
      await TmdbArtworkService.instance.clearCache();

      // 1. Save TMDB config -> tmdbGetConfig returns raw key, bootstrap masks raw key.
      final saved = await rpcOk(bridge, 'tmdbSaveConfig', {
        'enabled': true,
        'apiKey': validKey,
        'apiBaseUrl': baseUrl,
        'imageBaseUrl': '$baseUrl/img',
        'language': 'zh-CN',
      }) as Map<String, dynamic>;
      expect(saved['enabled'], isTrue);
      expect(saved['apiKey'], validKey);
      expect((saved['apiKeyMasked'] as String), isNotEmpty);
      expect((saved['apiKeyMasked'] as String), isNot(validKey));
      expect(saved['configured'], isTrue);
      expect(saved['apiBaseUrl'], baseUrl);
      expect(saved['imageBaseUrl'], '$baseUrl/img');
      expect(saved['language'], 'zh-CN');

      final fetched = await rpcOk(bridge, 'tmdbGetConfig') as Map<String, dynamic>;
      expect(fetched['apiKey'], validKey);
      expect(fetched['configured'], isTrue);

      final snap = await rpcOk(bridge, 'bootstrap') as Map<String, dynamic>;
      final snapTmdb = snap['tmdbConfig'] as Map<String, dynamic>;
      expect(snapTmdb['configured'], isTrue);
      expect(snapTmdb['apiKey'], '');
      expect((snapTmdb['apiKeyMasked'] as String), isNotEmpty);

      // 2. tmdbTestConnection succeeds with saved key and fails on invalid draft key.
      final connOk =
          await rpcOk(bridge, 'tmdbTestConnection') as Map<String, dynamic>;
      expect(connOk['ok'], isTrue);
      expect(connOk['statusCode'], 200);
      expect((connOk['latencyMs'] as int), greaterThanOrEqualTo(0));
      expect(connOk['imageBaseUrl'], '$baseUrl/img');

      final connBad = await rpcOk(bridge, 'tmdbTestConnection', {
        'apiKey': 'wrong_key_12345',
        'apiBaseUrl': baseUrl,
      }) as Map<String, dynamic>;
      expect(connBad['ok'], isFalse);
      expect(connBad['statusCode'], 401);

      // 3. tmdbResolvePoster resolves poster/backdrop/rating and populates cache.
      final resolved = await rpcOk(bridge, 'tmdbResolvePoster', {
        'title': '沙丘2',
        'year': '2024',
        'preferTv': false,
      }) as Map<String, dynamic>;
      expect(resolved['found'], isTrue);
      expect(resolved['tmdbId'], 693134);
      expect(resolved['mediaType'], 'movie');
      expect(resolved['posterUrl'], '$baseUrl/img/t/p/w500/dune2_poster.jpg');
      expect(
        resolved['backdropUrl'],
        '$baseUrl/img/t/p/w1280/dune2_backdrop.jpg',
      );
      expect(resolved['rating'], 8.3);
      expect((resolved['overview'] as String), contains('保罗'));

      final afterResolveCfg =
          await rpcOk(bridge, 'tmdbGetConfig') as Map<String, dynamic>;
      expect((afterResolveCfg['cacheCount'] as int), greaterThanOrEqualTo(1));

      // 4. tmdbClearCache empties cache cleanly.
      final cleared =
          await rpcOk(bridge, 'tmdbClearCache') as Map<String, dynamic>;
      expect(cleared['success'], isTrue);
      expect(cleared['cacheCount'], 0);

      // 5. Non-blocking fetchHome emits tmdbPostersUpdated & fetchDetail emits detailEnriched.
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'tmdb_cms_site',
              'name': 'TMDB测试站',
              'type': 1,
              'api': '$baseUrl/cms/vod',
            },
          ],
        }),
      });
      events.clear();
      await rpcOk(bridge, 'fetchHome', {'siteKey': 'tmdb_cms_site'});
      final homeDeadline = DateTime.now().add(const Duration(seconds: 3));
      while (!events.any((e) => e['event'] == 'tmdbPostersUpdated') &&
          DateTime.now().isBefore(homeDeadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final posterEv = events.firstWhere(
        (e) => e['event'] == 'tmdbPostersUpdated',
      );
      final updates = (posterEv['payload'] as Map)['updates'] as List;
      expect(updates, hasLength(1));
      final firstUp = updates.first as Map<String, dynamic>;
      expect(firstUp['siteKey'], 'tmdb_cms_site');
      expect(firstUp['videoId'], 'v_missing_poster');
      expect(firstUp['poster'], '$baseUrl/img/t/p/w500/dune2_poster.jpg');
      expect(firstUp['backdrop'], '$baseUrl/img/t/p/w1280/dune2_backdrop.jpg');

      // fetchDetail triggers non-blocking TMDB detailEnriched with backdrop/overview/rating.
      events.clear();
      await rpcOk(bridge, 'fetchDetail', {
        'siteKey': 'tmdb_cms_site',
        'videoId': 'v_missing_poster',
        'title': '沙丘2',
      });
      final detailDeadline = DateTime.now().add(const Duration(seconds: 3));
      while (!events.any((e) => e['event'] == 'detailEnriched') &&
          DateTime.now().isBefore(detailDeadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final detailEv = events.firstWhere((e) => e['event'] == 'detailEnriched');
      final detailPayload = detailEv['payload'] as Map<String, dynamic>;
      expect(detailPayload['siteKey'], 'tmdb_cms_site');
      expect(detailPayload['videoId'], 'v_missing_poster');
      expect(detailPayload['poster'], '$baseUrl/img/t/p/w500/dune2_poster.jpg');
      expect(
        detailPayload['backdrop'],
        '$baseUrl/img/t/p/w1280/dune2_backdrop.jpg',
      );
      expect((detailPayload['overview'] as String), contains('保罗'));
      expect(detailPayload['tmdbRating'], 8.3);
      expect(detailPayload['doubanScore'], 8.3);

      // 6. cacheClear(scope: 'poster') also clears TMDB cache, and clearApiKey resets config.
      await rpcOk(bridge, 'cacheClear', {'scope': 'poster'});
      expect(TmdbArtworkService.instance.cacheEntryCount, 0);

      final clearedKey = await rpcOk(bridge, 'tmdbSaveConfig', {
        'clearApiKey': true,
      }) as Map<String, dynamic>;
      expect(clearedKey['configured'], isFalse);
      expect(clearedKey['apiKey'], '');
      expect(clearedKey['apiKeyMasked'], '');
    });

    test(
        'netdiskSaveCredential auto-syncs to all sources and netdiskAuditSync returns verified masked report',
        () async {
      final bridge = await createBridge();
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'wogg_pan_site',
              'name': '玩偶网盘测试',
              'type': 3,
              'api': 'csp_Wogg',
              'ext': {'site': 'https://wogg.example.test'},
            },
            {
              'key': 'cms_http_site',
              'name': '普通片源',
              'type': 1,
              'api': 'http://127.0.0.1:9990/api.php/provide/vod',
            },
          ],
        }),
      });

      const pusValue = 'audit_quark_pus_secret_987654';
      const rawAliToken = 'audit_ali_refresh_secret_654321';
      final validQuarkSession = QuarkAccountSession(
        cookie: '__pus=$pusValue; __puus=audit_puus_secret_111',
        driveSt: 'audit_drive_st_222',
        accountId: sha256.convert(utf8.encode(pusValue)).toString(),
        validatedAt: DateTime.now().toUtc(),
      );

      // Save Quark & Ali credentials -> each auto-syncs and returns syncResult.
      final quarkSave = await rpcOk(bridge, 'netdiskSaveCredential', {
        'drive': 'quark',
        'credential': validQuarkSession.toCredential(),
      }) as Map<String, dynamic>;
      expect(quarkSave['syncResult'], isA<Map<String, dynamic>>());
      expect(
        (quarkSave['syncResult'] as Map)['syncedDriveCount'],
        1,
      );

      final aliSave = await rpcOk(bridge, 'netdiskSaveCredential', {
        'drive': 'ali',
        'credential': 'ali_token=$rawAliToken',
      }) as Map<String, dynamic>;
      final aliSync = aliSave['syncResult'] as Map<String, dynamic>;
      expect(aliSync['syncedDriveCount'], 2);
      expect((aliSync['syncedSubscriptionCount'] as int), greaterThanOrEqualTo(1));

      // Verify in-memory loaded site ext immediately carries synced credentials.
      final loadedSites = storage.loadSavedConfig()?.sites ?? const <CmsSite>[];
      final woggSite = loadedSites.firstWhere((s) => s.key == 'wogg_pan_site');
      expect(woggSite.ext, contains(pusValue));
      expect(woggSite.ext, contains(rawAliToken));

      // netdiskAuditSync returns verified report with masked fingerprints and ZERO raw secrets!
      final audit =
          await rpcOk(bridge, 'netdiskAuditSync') as Map<String, dynamic>;
      expect(audit['allSynced'], isTrue);
      expect(audit['configuredDriveCount'], 2);
      expect(audit['snapshotMatched'], isTrue);
      expect(audit['syncedSubscriptionCount'], audit['subscriptionCount']);
      expect(audit['verifiedSiteCount'], audit['activeSiteCount']);

      final drives = (audit['drives'] as List).cast<Map<String, dynamic>>();
      final quarkReport = drives.firstWhere((d) => d['drive'] == 'quark');
      expect(quarkReport['configured'], isTrue);
      expect((quarkReport['fingerprint'] as String).length, 8);
      expect((quarkReport['maskedPreview'] as String), contains('#'));

      final encodedAudit = jsonEncode(audit);
      expect(encodedAudit, isNot(contains(pusValue)));
      expect(encodedAudit, isNot(contains(rawAliToken)));

      // netdiskSyncToAllSources also returns embedded audit report.
      final manualSync =
          await rpcOk(bridge, 'netdiskSyncToAllSources') as Map<String, dynamic>;
      expect(manualSync['audit'], isA<Map<String, dynamic>>());
      expect((manualSync['audit'] as Map)['allSynced'], isTrue);

      // Clearing a credential auto-syncs and removes stale credentials cleanly.
      final cleared = await rpcOk(bridge, 'netdiskClearCredential', {
        'drive': 'ali',
      }) as Map<String, dynamic>;
      expect((cleared['syncResult'] as Map)['syncedDriveCount'], 1);

      final auditAfterClear =
          await rpcOk(bridge, 'netdiskAuditSync') as Map<String, dynamic>;
      expect(auditAfterClear['allSynced'], isTrue);
      expect(auditAfterClear['configuredDriveCount'], 1);
      final woggAfterClear = (storage.loadSavedConfig()?.sites ?? const <CmsSite>[])
          .firstWhere((s) => s.key == 'wogg_pan_site');
      expect(woggAfterClear.ext, contains(pusValue));
      expect(woggAfterClear.ext, isNot(contains(rawAliToken)));
    });

    test(
        'searchStart emits throttled searchProgress, sync searchBatch, and searchDone with elapsedMs and honors forceRefresh',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));
      final baseUrl = 'http://127.0.0.1:${server.port}';
      var hitRequests = 0;

      server.listen((HttpRequest req) async {
        req.response.headers.contentType = ContentType.json;
        hitRequests++;
        final path = req.uri.path;
        final wd = req.uri.queryParameters['wd'] ?? '';
        if (path == '/s1/vod') {
          req.response.write(jsonEncode({
            'code': 1,
            'page': 1,
            'pagecount': 1,
            'list': [
              {
                'vod_id': 's1_1',
                'vod_name': '$wd 4K 蓝光',
                'vod_pic': '$baseUrl/p1.jpg',
                'vod_remarks': '4K HDR',
              },
            ],
          }));
        } else if (path == '/s2/vod') {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          req.response.write(jsonEncode({
            'code': 1,
            'page': 1,
            'pagecount': 1,
            'list': [
              {
                'vod_id': 's2_1',
                'vod_name': '$wd 导演剪辑版',
                'vod_pic': '$baseUrl/p2.jpg',
                'vod_remarks': '1080p',
              },
            ],
          }));
        } else if (path == '/s3/vod') {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          req.response.write(jsonEncode({
            'code': 1,
            'page': 1,
            'pagecount': 1,
            'list': [],
          }));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final bridge = await createBridge();
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'fast_s1',
              'name': '极速源1',
              'type': 1,
              'api': '$baseUrl/s1/vod',
              'searchable': 1,
            },
            {
              'key': 'fast_s2',
              'name': '极速源2',
              'type': 1,
              'api': '$baseUrl/s2/vod',
              'searchable': 1,
            },
            {
              'key': 'fast_s3',
              'name': '极速源3',
              'type': 1,
              'api': '$baseUrl/s3/vod',
              'searchable': 1,
            },
          ],
        }),
      });

      Future<void> waitSearchDone(String sid) async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (!events.any(
              (e) =>
                  e['event'] == 'searchDone' &&
                  (e['payload'] as Map)['searchId'] == sid,
            ) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 15));
        }
      }

      // 1. Cold search -> emits searchProgress, searchBatch, and searchDone with elapsedMs.
      events.clear();
      final startRes = await rpcOk(bridge, 'searchStart', {
        'searchId': 'fast_cold',
        'keyword': '星际穿越',
      }) as Map<String, dynamic>;
      expect(startRes['totalSites'], 3);
      await waitSearchDone('fast_cold');

      final progressEvents = events
          .where(
            (e) =>
                e['event'] == 'searchProgress' &&
                (e['payload'] as Map)['searchId'] == 'fast_cold',
          )
          .toList();
      final batchEvents = events
          .where(
            (e) =>
                e['event'] == 'searchBatch' &&
                (e['payload'] as Map)['searchId'] == 'fast_cold',
          )
          .toList();
      final doneEvent = events.firstWhere(
        (e) =>
            e['event'] == 'searchDone' &&
            (e['payload'] as Map)['searchId'] == 'fast_cold',
      );
      final donePayload = doneEvent['payload'] as Map<String, dynamic>;

      expect(progressEvents, isNotEmpty);
      final lastProgress = progressEvents.last['payload'] as Map<String, dynamic>;
      expect(lastProgress['completed'], 3);
      expect(lastProgress['total'], 3);
      expect(lastProgress['hitSites'], 2);
      expect(lastProgress['elapsedMs'], isA<int>());

      expect(batchEvents.length, 2);
      expect(donePayload['totalSites'], 3);
      expect(donePayload['elapsedMs'], isA<int>());
      expect((donePayload['elapsedMs'] as int), greaterThanOrEqualTo(0));
      final hitsAfterCold = hitRequests;
      expect(hitsAfterCold, 3);

      // 2. Warm cached search (forceRefresh: false) -> 0 new HTTP requests, still emits all events!
      events.clear();
      await rpcOk(bridge, 'searchStart', {
        'searchId': 'fast_cached',
        'keyword': '星际穿越',
        'forceRefresh': false,
      });
      await waitSearchDone('fast_cached');
      expect(hitRequests, hitsAfterCold);
      expect(
        events.any(
          (e) =>
              e['event'] == 'searchProgress' &&
              (e['payload'] as Map)['searchId'] == 'fast_cached',
        ),
        isTrue,
      );
      expect(
        events
            .where(
              (e) =>
                  e['event'] == 'searchBatch' &&
                  (e['payload'] as Map)['searchId'] == 'fast_cached',
            )
            .length,
        2,
      );
      final cachedDone = events.firstWhere(
        (e) =>
            e['event'] == 'searchDone' &&
            (e['payload'] as Map)['searchId'] == 'fast_cached',
      )['payload'] as Map<String, dynamic>;
      expect(cachedDone['elapsedMs'], isA<int>());

      // 3. Forced refresh (forceRefresh: true) -> bypasses cache and re-queries all 3 sites!
      events.clear();
      await rpcOk(bridge, 'searchStart', {
        'searchId': 'fast_refresh',
        'keyword': '星际穿越',
        'forceRefresh': true,
      });
      await waitSearchDone('fast_refresh');
      expect(hitRequests, hitsAfterCold + 3);
      final refreshDone = events.firstWhere(
        (e) =>
            e['event'] == 'searchDone' &&
            (e['payload'] as Map)['searchId'] == 'fast_refresh',
      )['payload'] as Map<String, dynamic>;
      expect(refreshDone['elapsedMs'], isA<int>());
    });

    test(
        '[P-11] resolvePlayback returns directPlayUrl and directHeaders when non-netdisk stream uses LocalMediaLease',
        () async {
      final bridge = await createBridge();
      final res = await rpcOk(bridge, 'resolvePlayback', {
        'sessionId': 'sess_direct_fb_1',
        'siteKey': 'direct_m3u8',
        'videoId': 'vid_100',
        'title': '测试非网盘片源',
        'lineName': '非凡资源',
        'episodeIndex': 0,
        'isLive': false,
        'episode': {
          'name': '第01集',
          'url': 'https://vod-cdn.test/2026/ep01/index.m3u8',
          'headers': {
            'Referer': 'https://player.test/',
            'Origin': 'https://player.test',
          },
        },
      }) as Map<String, dynamic>;

      expect(res['playUrl'], startsWith('http://127.0.0.1:'));
      expect(res['directPlayUrl'], 'https://vod-cdn.test/2026/ep01/index.m3u8');
      final directHeaders = Map<String, dynamic>.from(res['directHeaders'] as Map);
      expect(directHeaders['Referer'], 'https://player.test/');
      expect(directHeaders['Origin'], 'https://player.test');
      expect(res['headers'], isEmpty);

      await rpcOk(bridge, 'releasePlaybackLease', {'sessionId': 'sess_direct_fb_1'});
    });
  });
}
