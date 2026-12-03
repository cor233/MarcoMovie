// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/macos_headless_core.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/stylized_clearlogo_service.dart';
import 'package:marco_movie/core/tmdb_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_storage_helper.dart';

String _healthyVodJson(String namePrefix) => jsonEncode({
      'code': 1,
      'page': 1,
      'pagecount': 1,
      'class': [
        {'type_id': 1, 'type_name': '电影'},
        {'type_id': 2, 'type_name': '剧集'},
      ],
      'list': [
        {
          'vod_id': 'v1',
          'vod_name': '$namePrefix 示例影片',
          'vod_pic': '',
          'vod_year': '2025',
        },
      ],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // Exercise real loopback 127.0.0.1 HTTP servers.

  group('CmsClient.probeSiteConnectivity & probeSitesConnectivity', () {
    late HttpServer server;
    late String baseUrl;
    final List<Completer<void>> hangingCompleters = [];

    setUp(() async {
      hangingCompleters.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';
      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        if (path == '/ok' || path.startsWith('/ok_slow_')) {
          if (path.startsWith('/ok_slow_')) {
            await Future<void>.delayed(const Duration(milliseconds: 90));
          }
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(_healthyVodJson(path));
          await req.response.close();
          return;
        }
        if (path == '/empty') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'code': 1,
              'page': 1,
              'pagecount': 1,
              'class': <dynamic>[],
              'list': <dynamic>[],
            }));
          await req.response.close();
          return;
        }
        if (path == '/err502') {
          req.response
            ..statusCode = HttpStatus.badGateway
            ..write('Bad Gateway');
          await req.response.close();
          return;
        }
        if (path == '/err404') {
          req.response
            ..statusCode = HttpStatus.notFound
            ..write('Not Found');
          await req.response.close();
          return;
        }
        if (path == '/hang') {
          final gate = Completer<void>();
          hangingCompleters.add(gate);
          try {
            await gate.future.timeout(const Duration(seconds: 5));
          } catch (_) {}
          try {
            req.response.statusCode = HttpStatus.ok;
            await req.response.close();
          } catch (_) {}
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });
    });

    tearDown(() async {
      for (final c in hangingCompleters) {
        if (!c.isCompleted) c.complete();
      }
      hangingCompleters.clear();
      await server.close(force: true);
    });

    test('probes healthy, empty, HTTP 502/404, timeout, builtin and unsupported sites accurately',
        () async {
      final client = CmsClient(timeout: const Duration(seconds: 5));

      // 1. Healthy CMS JSON site.
      final healthy = await client.probeSiteConnectivity(
        CmsSite(
          key: 'healthy_site',
          name: '正常片源',
          type: 1,
          api: '$baseUrl/ok',
          subscriptionId: 'sub_1',
        ),
      );
      expect(healthy.reachable, isTrue);
      expect(healthy.latencyMs, greaterThanOrEqualTo(0));
      expect(healthy.statusCode, 200);
      expect(healthy.reason, '联通正常');
      expect(healthy.category, 'live');
      expect(healthy.toJson()['siteKey'], 'healthy_site');
      expect(healthy.toJson()['subscriptionId'], 'sub_1');

      // 2. Empty listing site.
      final empty = await client.probeSiteConnectivity(
        CmsSite(
          key: 'empty_site',
          name: '空列表站',
          type: 1,
          api: '$baseUrl/empty',
        ),
      );
      expect(empty.reachable, isFalse);
      expect(empty.reason, '接口返回空列表');

      // 3. HTTP 502 site.
      final err502 = await client.probeSiteConnectivity(
        CmsSite(
          key: 'err_502',
          name: '502故障站',
          type: 1,
          api: '$baseUrl/err502',
        ),
      );
      expect(err502.reachable, isFalse);
      expect(err502.statusCode, 502);
      expect(err502.reason, 'HTTP 502');

      // 4. HTTP 404 site.
      final err404 = await client.probeSiteConnectivity(
        CmsSite(
          key: 'err_404',
          name: '404失效站',
          type: 1,
          api: '$baseUrl/err404',
        ),
      );
      expect(err404.reachable, isFalse);
      expect(err404.statusCode, 404);
      expect(err404.reason, 'HTTP 404');

      // 5. Timeout hanging site.
      final timedOut = await client.probeSiteConnectivity(
        CmsSite(
          key: 'hang_site',
          name: '超时卡死站',
          type: 1,
          api: '$baseUrl/hang',
        ),
        timeout: const Duration(milliseconds: 280),
      );
      expect(timedOut.reachable, isFalse);
      expect(timedOut.statusCode, 0);
      expect(timedOut.reason, '连接超时');

      // 6. Built-in / local sites return immediately as reachable builtin.
      const embySite = CmsSite(
        key: 'emby_local',
        name: 'Emby 媒体库',
        type: 3,
        api: 'emby://account/test_acc',
      );
      final embyRes = await client.probeSiteConnectivity(embySite);
      expect(embyRes.reachable, isTrue);
      expect(embyRes.latencyMs, 0);
      expect(embyRes.category, 'builtin');
      expect(embyRes.reason, '内置/本地源');

      // 7. Unsupported JAR-only site returns immediately without network I/O.
      const unsupportedSite = CmsSite(
        key: 'jar_only',
        name: '未适配JAR源',
        type: 3,
        api: 'csp_UnknownJarPluginOnly',
      );
      final unsupRes = await client.probeSiteConnectivity(unsupportedSite);
      expect(unsupRes.reachable, isFalse);
      expect(unsupRes.latencyMs, 0);
      expect(unsupRes.category, 'unsupported');
      expect(unsupRes.reason, isNotEmpty);
    });

    test('concurrent probeSitesConnectivity executes in parallel and aborts cleanly on cancel',
        () async {
      final client = CmsClient(timeout: const Duration(seconds: 5));
      final parallelSites = <CmsSite>[
        for (var i = 0; i < 8; i++)
          CmsSite(
            key: 'slow_$i',
            name: '并发站$i',
            type: 1,
            api: '$baseUrl/ok_slow_$i',
          ),
      ];

      final sw = Stopwatch()..start();
      final results = await client
          .probeSitesConnectivity(
            parallelSites,
            maxConcurrency: 8,
            perSiteTimeout: const Duration(seconds: 3),
          )
          .toList();
      sw.stop();

      expect(results.length, 8);
      expect(results.every((r) => r.reachable), isTrue);
      // 8 * 90ms sequentially = 720ms; parallel concurrency 8 finishes far faster.
      expect(sw.elapsedMilliseconds, lessThan(500));

      // Stream cancellation aborts hanging sites immediately without late results.
      final cancelSites = <CmsSite>[
        CmsSite(key: 'fast_ok', name: '快站', type: 1, api: '$baseUrl/ok'),
        for (var i = 0; i < 4; i++)
          CmsSite(
            key: 'hang_$i',
            name: '卡死站$i',
            type: 1,
            api: '$baseUrl/hang',
          ),
      ];

      final received = <SiteConnectivityProbeResult>[];
      final firstReady = Completer<void>();
      final sub = client
          .probeSitesConnectivity(
            cancelSites,
            maxConcurrency: 4,
            perSiteTimeout: const Duration(seconds: 5),
          )
          .listen((r) {
        received.add(r);
        if (!firstReady.isCompleted) firstReady.complete();
      });

      await firstReady.future.timeout(const Duration(seconds: 2));
      final cancelSw = Stopwatch()..start();
      await sub.cancel();
      cancelSw.stop();
      expect(cancelSw.elapsedMilliseconds, lessThan(500));

      final countAtCancel = received.length;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(received.length, countAtCancel);
    });
  });

  group('MacosHeadlessCoreBridge site probe, one-click batch cleanup & TMDB landscape contract',
      () {
    late HttpServer server;
    late String baseUrl;
    final List<Completer<void>> hangingCompleters = [];

    Future<Map<String, dynamic>> rpc(
      MacosHeadlessCoreBridge bridge,
      String method, [
      Object? args,
    ]) async {
      final raw = await bridge.dispatchJson(
        method,
        args is Map ? jsonEncode(args) : args,
      );
      return jsonDecode(raw) as Map<String, dynamic>;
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

    setUp(() async {
      hangingCompleters.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';
      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        if (path == '/cms/ok1' || path == '/cms/ok2') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'code': 1,
              'page': 1,
              'pagecount': 1,
              'class': [
                {'type_id': 1, 'type_name': '热播'},
              ],
              'list': [
                {
                  'vod_id': 'v_santi',
                  'vod_name': '三体',
                  'vod_pic': '',
                  'vod_year': '2023',
                  'vod_remarks': '全30集',
                },
              ],
            }));
          await req.response.close();
          return;
        }
        if (path == '/cms/err502') {
          req.response
            ..statusCode = HttpStatus.badGateway
            ..write('Bad Gateway');
          await req.response.close();
          return;
        }
        if (path == '/cms/err404') {
          req.response
            ..statusCode = HttpStatus.notFound
            ..write('Not Found');
          await req.response.close();
          return;
        }
        if (path == '/cms/hang') {
          final gate = Completer<void>();
          hangingCompleters.add(gate);
          try {
            await gate.future.timeout(const Duration(seconds: 5));
          } catch (_) {}
          try {
            req.response.statusCode = HttpStatus.ok;
            await req.response.close();
          } catch (_) {}
          return;
        }
        if (path == '/3/search/multi') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'results': [
                {
                  'id': 8801,
                  'media_type': 'tv',
                  'name': '三体',
                  'original_name': 'Three-Body',
                  'first_air_date': '2023-01-15',
                  'poster_path': '/santi_v_poster.jpg',
                  'backdrop_path': '/santi_still.jpg',
                  'overview': '地球往事三部曲第一部。',
                  'vote_average': 8.5,
                  'popularity': 180.0,
                },
              ],
            }));
          await req.response.close();
          return;
        }
        if (path == '/3/tv/8801/images') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [
                {
                  'file_path': '/santi_zh_landscape_16x9.jpg',
                  'iso_639_1': 'zh',
                  'aspect_ratio': 1.778,
                  'width': 1920,
                  'height': 1080,
                  'vote_average': 9.1,
                  'vote_count': 60,
                },
              ],
            }));
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });
    });

    tearDown(() async {
      TmdbArtworkService.currentConfig = const TmdbConfig();
      await TmdbArtworkService.instance.clearCache();
      TmdbArtworkService.instance.configureCacheFile(null);
      await StylizedClearLogoService.instance.clearCache(deleteDiskFiles: true);
      StylizedClearLogoService.instance.configureCacheDirectory(null);
      for (final c in hangingCompleters) {
        if (!c.isCompleted) c.complete();
      }
      hangingCompleters.clear();
      await server.close(force: true);
    });

    test('probeSitesConnectivity -> sitesProbeProgress/sitesProbeDone -> removeSitesBatch -> restoreAllRemovedSites + cancelSitesProbe',
        () async {
      final storage = await initTestStorage();
      final client = CmsClient(timeout: const Duration(seconds: 5));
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
        curatedModuleLoader: (spec, {required forceRefresh}) async =>
            spec.seedItems,
      );
      addTearDown(() async {
        await bridge.dispose();
      });

      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'site_ok_1',
              'name': '高速片源1',
              'type': 1,
              'api': '$baseUrl/cms/ok1',
            },
            {
              'key': 'site_bad_502',
              'name': '502失效源',
              'type': 1,
              'api': '$baseUrl/cms/err502',
            },
            {
              'key': 'site_bad_404',
              'name': '404失效源',
              'type': 1,
              'api': '$baseUrl/cms/err404',
            },
            {
              'key': 'site_ok_2',
              'name': '高速片源2',
              'type': 1,
              'api': '$baseUrl/cms/ok2',
            },
          ],
        }),
      });

      // Select the broken 502 site so we can verify auto-reselection on removeSitesBatch.
      await rpcOk(bridge, 'selectSite', {'siteKey': 'site_bad_502'});
      expect(storage.selectedSiteKey, 'site_bad_502');

      events.clear();
      final started = await rpcOk(bridge, 'probeSitesConnectivity', {
        'probeId': 'probe_1',
        'timeoutMs': 3000,
      }) as Map<String, dynamic>;
      expect(started['probeId'], 'probe_1');
      expect(started['total'], 4);

      final deadline = DateTime.now().add(const Duration(seconds: 4));
      while (!events.any((e) => e['event'] == 'sitesProbeDone') &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      final progressEvents = events
          .where((e) => e['event'] == 'sitesProbeProgress')
          .toList();
      expect(progressEvents, isNotEmpty);
      final firstProg = progressEvents.first['payload'] as Map<String, dynamic>;
      expect(firstProg['probeId'], 'probe_1');
      expect(firstProg['total'], 4);
      final latest = firstProg['latest'] as Map<String, dynamic>;
      expect(latest.keys, containsAll(<String>[
        'siteKey',
        'siteName',
        'subscriptionId',
        'api',
        'reachable',
        'latencyMs',
        'statusCode',
        'reason',
        'category',
      ]));

      final doneEv = events.firstWhere((e) => e['event'] == 'sitesProbeDone');
      final donePayload = doneEv['payload'] as Map<String, dynamic>;
      expect(donePayload['probeId'], 'probe_1');
      expect(donePayload['total'], 4);
      expect(donePayload['reachableCount'], 2);
      expect(donePayload['unreachableCount'], 2);
      expect((donePayload['elapsedMs'] as int), greaterThanOrEqualTo(0));

      final results = (donePayload['results'] as List)
          .cast<Map<String, dynamic>>();
      expect(results.length, 4);
      // Unreachable sites sorted first for one-click cleanup UX.
      expect(results[0]['reachable'], isFalse);
      expect(results[1]['reachable'], isFalse);
      expect(results[2]['reachable'], isTrue);
      expect(results[3]['reachable'], isTrue);

      final unreachableKeys = results
          .where((r) => r['reachable'] == false)
          .map((r) => r['siteKey'] as String)
          .toList();
      expect(unreachableKeys.toSet(), {'site_bad_502', 'site_bad_404'});

      // One-click batch cleanup of unreachable sources.
      final removed = await rpcOk(bridge, 'removeSitesBatch', {
        'siteKeys': unreachableKeys,
      }) as Map<String, dynamic>;
      expect(removed['removedCount'], 2);
      final remainingSites = (removed['sites'] as List)
          .cast<Map<String, dynamic>>();
      expect(
        remainingSites.map((s) => s['key']).toList(),
        ['site_ok_1', 'site_ok_2'],
      );
      expect(
        (removed['removedSiteKeys'] as List).cast<String>().toSet(),
        {'site_bad_502', 'site_bad_404'},
      );
      // Selected site was removed, so core auto-selected the first remaining supported site.
      expect(removed['selectedSiteKey'], 'site_ok_1');
      expect(storage.selectedSiteKey, 'site_ok_1');

      // One-click restore via restoreAllRemovedSites brings all 4 sites back.
      final restoredSnap =
          await rpcOk(bridge, 'restoreAllRemovedSites') as Map<String, dynamic>;
      final restoredSites = (restoredSnap['sites'] as List)
          .cast<Map<String, dynamic>>();
      expect(restoredSites.length, 4);
      expect((restoredSnap['removedSiteKeys'] as List), isEmpty);

      // Verify cancelSitesProbe aborts an in-flight hanging probe cleanly without sitesProbeDone.
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'site_hang_cancel',
              'name': '卡死取消站',
              'type': 1,
              'api': '$baseUrl/cms/hang',
            },
          ],
        }),
      });
      events.clear();
      final cancelStarted = await rpcOk(bridge, 'probeSitesConnectivity', {
        'probeId': 'probe_cancel_1',
        'siteKeys': ['site_hang_cancel'],
        'timeoutMs': 5000,
      }) as Map<String, dynamic>;
      expect(cancelStarted['total'], 1);

      await Future<void>.delayed(const Duration(milliseconds: 40));
      final cancelRes = await rpcOk(bridge, 'cancelSitesProbe', {
        'probeId': 'probe_cancel_1',
      }) as Map<String, dynamic>;
      expect(cancelRes['success'], isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(
        events.any(
          (e) =>
              e['event'] == 'sitesProbeDone' &&
              (e['payload'] as Map)['probeId'] == 'probe_cancel_1',
        ),
        isFalse,
      );
    });

    test('stamps cached TMDB 16:9 HD landscape poster into fetchHome video JSON at 0ms synchronously and streams tmdbPostersUpdated',
        () async {
      final storage = await initTestStorage();
      final client = CmsClient(timeout: const Duration(seconds: 5));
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
        curatedModuleLoader: (spec, {required forceRefresh}) async =>
            spec.seedItems,
      );
      addTearDown(() async {
        await bridge.dispose();
      });

      await rpcOk(bridge, 'tmdbSaveConfig', {
        'enabled': true,
        'apiKey': '0123456789abcdef0123456789abcdef',
        'apiBaseUrl': baseUrl,
        'imageBaseUrl': '$baseUrl/img',
        'language': 'zh-CN',
      });
      await rpcOk(bridge, 'importConfig', {
        'rawText': jsonEncode({
          'sites': [
            {
              'key': 'hero_site',
              'name': '剧集站',
              'type': 1,
              'api': '$baseUrl/cms/ok1',
            },
          ],
        }),
      });

      // Cold cache: fetchHome emits backdrop='' synchronously and streams tmdbPostersUpdated
      // with the Tier 1 Chinese 16:9 landscape poster.
      events.clear();
      final home1 = await rpcOk(bridge, 'fetchHome', {
        'siteKey': 'hero_site',
        'forceRefresh': true,
      }) as Map<String, dynamic>;
      final videos1 =
          ((home1['listing'] as Map)['videos'] as List).cast<Map<String, dynamic>>();
      expect(videos1.first['backdrop'], '');

      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (!events.any((e) =>
              e['event'] == 'tmdbPostersUpdated' &&
              ((e['payload'] as Map)['updates'] as List).any(
                (u) =>
                    (u as Map)['landscapePoster'] ==
                    '$baseUrl/img/t/p/w1280/santi_zh_landscape_16x9.jpg',
              )) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      final landscapeEv = events.lastWhere(
        (e) => e['event'] == 'tmdbPostersUpdated',
      );
      final firstUpdate =
          ((landscapeEv['payload'] as Map)['updates'] as List).first
              as Map<String, dynamic>;
      expect(
        firstUpdate['backdrop'],
        '$baseUrl/img/t/p/w1280/santi_zh_landscape_16x9.jpg',
      );
      expect(
        firstUpdate['landscapePoster'],
        '$baseUrl/img/t/p/w1280/santi_zh_landscape_16x9.jpg',
      );

      // Warm cache: next fetchHome stamps cached 16:9 landscape poster & poster at 0ms synchronously!
      final home2 = await rpcOk(bridge, 'fetchHome', {
        'siteKey': 'hero_site',
      }) as Map<String, dynamic>;
      final videos2 =
          ((home2['listing'] as Map)['videos'] as List).cast<Map<String, dynamic>>();
      expect(
        videos2.first['backdrop'],
        '$baseUrl/img/t/p/w1280/santi_zh_landscape_16x9.jpg',
      );
      expect(
        videos2.first['poster'],
        '$baseUrl/img/t/p/w500/santi_v_poster.jpg',
      );

      // tmdbResolvePoster also returns landscapePosterUrl & effectiveLandscapeUrl.
      final resolved = await rpcOk(bridge, 'tmdbResolvePoster', {
        'title': '三体',
        'year': '2023',
        'preferTv': true,
      }) as Map<String, dynamic>;
      expect(resolved['found'], isTrue);
      expect(
        resolved['landscapePosterUrl'],
        '$baseUrl/img/t/p/w1280/santi_zh_landscape_16x9.jpg',
      );
      expect(
        resolved['effectiveLandscapeUrl'],
        '$baseUrl/img/t/p/w1280/santi_zh_landscape_16x9.jpg',
      );
    });
  });
}
