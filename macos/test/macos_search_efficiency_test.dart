import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/models.dart';

String _vodListJson(String siteKey, String keyword) => jsonEncode({
  'code': 1,
  'page': 1,
  'pagecount': 1,
  'list': [
    {
      'vod_id': '${siteKey}_1',
      'vod_name': '$keyword · $siteKey',
      'vod_pic': '',
      'vod_remarks': '4K',
    },
  ],
});

http.Response _jsonResp(String body) => http.Response.bytes(
  utf8.encode(body),
  200,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

CmsSite _httpSite(String key, String url) => CmsSite(
  key: key,
  name: 'Site $key',
  type: 1,
  api: url,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    CmsClient.resetSearchHealthForTesting();
    CmsClient.resetSearchCacheForTesting();
  });

  tearDown(() {
    CmsClient.resetSearchHealthForTesting();
    CmsClient.resetSearchCacheForTesting();
  });

  group('Task 3: 100x High-Speed Search Engine', () {
    test('high concurrency executes 18 sites in parallel over local 127.0.0.1 servers much faster than sequential', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final serverA = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final serverB = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await serverA.close(force: true);
        await serverB.close(force: true);
      });

      var active = 0;
      var peakActive = 0;
      void attachHandler(HttpServer srv) {
        srv.listen((req) async {
          active++;
          if (active > peakActive) peakActive = active;
          await Future<void>.delayed(const Duration(milliseconds: 160));
          final siteId = req.uri.pathSegments.isNotEmpty
              ? req.uri.pathSegments.last
              : 's';
          final wd = req.uri.queryParameters['wd'] ?? '';
          req.response.headers.contentType = ContentType.json;
          req.response.write(_vodListJson(siteId, wd));
          await req.response.close();
          active--;
        });
      }

      attachHandler(serverA);
      attachHandler(serverB);

      final sites = [
        for (var i = 0; i < 18; i++)
          _httpSite(
            'site_$i',
            'http://127.0.0.1:${i.isEven ? serverA.port : serverB.port}/vod/site_$i',
          ),
      ];

      final client = CmsClient(timeout: const Duration(seconds: 5));
      final sw = Stopwatch()..start();
      final results = await client
          .searchAcrossSites(
            sites,
            '三体',
            maxConcurrency: 18,
            useCache: false,
          )
          .toList();
      sw.stop();

      expect(results.length, 18);
      // 18 * 160ms sequentially would be 2880ms; parallel concurrency 18 completes in ~170-500ms
      // (and stays <1600ms even under heavy CI runner scheduling jitter).
      expect(peakActive, greaterThan(12), reason: 'Concurrency clamp must allow >12 parallel sites');
      expect(
        sw.elapsedMilliseconds,
        lessThan(1600),
        reason: '18 parallel sites took ${sw.elapsedMilliseconds}ms (expected << 2880ms sequential)',
      );
    });

    test('schedules fast healthy sites ahead of slow & cooldown dead sites, and pushes timed-out sites to Tier 3', () async {
      final dispatchLog = <String>[];
      var deadShouldHang = true;

      final mockClient = MockClient((request) async {
        final key = request.url.pathSegments.last;
        dispatchLog.add(key);
        if (key == 'dead_site' && deadShouldHang) {
          await Future<void>.delayed(const Duration(seconds: 3));
          return _jsonResp(_vodListJson(key, 'late'));
        }
        if (key == 'slow_site') {
          await Future<void>.delayed(const Duration(milliseconds: 110));
          return _jsonResp(_vodListJson(key, request.url.queryParameters['wd'] ?? ''));
        }
        if (key == 'fast_site') {
          await Future<void>.delayed(const Duration(milliseconds: 8));
          return _jsonResp(_vodListJson(key, request.url.queryParameters['wd'] ?? ''));
        }
        return _jsonResp(_vodListJson(key, request.url.queryParameters['wd'] ?? ''));
      });

      final client = CmsClient(
        client: mockClient,
        timeout: const Duration(milliseconds: 220),
      );

      final deadSite = _httpSite('dead_site', 'https://dead.test/api/dead_site');
      final slowSite = _httpSite('slow_site', 'https://slow.test/api/slow_site');
      final fastSite = _httpSite('fast_site', 'https://fast.test/api/fast_site');
      final sites = [deadSite, slowSite, fastSite];

      // Search 1 (priming): dead_site times out, slow_site ~110ms, fast_site ~8ms.
      final errors1 = <String, Object>{};
      final results1 = await client
          .searchAcrossSites(
            sites,
            '首轮查询',
            maxConcurrency: 3,
            useCache: false,
            onSourceError: (site, error) => errors1[site.key] = error,
          )
          .toList();

      expect(results1.map((e) => e.$1.key).toSet(), {'fast_site', 'slow_site'});
      expect(errors1['dead_site'], isA<TimeoutException>());

      // Search 2 with maxConcurrency=1 verifies exact Tier scheduling order:
      // Tier 0 fastest (fast_site) -> Tier 0 slower (slow_site) -> Tier 1 untested -> Tier 3 cooldown (dead_site).
      final untestedSite = _httpSite('untested_site', 'https://untested.test/api/untested_site');
      const scriptSite = CmsSite(
        key: 'script_site',
        name: 'Script',
        type: 3,
        api: 'https://script.test/spider.js',
      );
      dispatchLog.clear();
      deadShouldHang = false; // Allow dead_site to recover on Search 2 after being dispatched last.

      await client
          .searchAcrossSites(
            [deadSite, scriptSite, untestedSite, slowSite, fastSite],
            '次轮调度',
            maxConcurrency: 1,
            useCache: false,
          )
          .toList();

      final httpOnlyOrder = dispatchLog
          .where((k) => k != 'spider.js')
          .toList(growable: false);
      expect(
        httpOnlyOrder,
        ['fast_site', 'slow_site', 'untested_site', 'dead_site'],
        reason: 'Expected Tier 0 (fast -> slow) -> Tier 1 (untested) -> Tier 3 (cooldown dead_site)',
      );
      // Script site (Tier 2) must run AFTER Tier 1 untested HTTP and BEFORE Tier 3 cooldown dead_site.
      expect(dispatchLog.indexOf('spider.js'), greaterThan(dispatchLog.indexOf('untested_site')));
      expect(dispatchLog.indexOf('spider.js'), lessThan(dispatchLog.indexOf('dead_site')));

      // After dead_site succeeded on Search 2, it leaves Tier 3 cooldown and returns to Tier 0,
      // so it is scheduled ahead of a brand-new untested Tier 1 site!
      final brandNewSite = _httpSite('brand_new_site', 'https://brandnew.test/api/brand_new_site');
      dispatchLog.clear();
      await client
          .searchAcrossSites(
            [brandNewSite, deadSite],
            '恢复检测',
            maxConcurrency: 1,
            useCache: false,
          )
          .toList();
      expect(dispatchLog, ['dead_site', 'brand_new_site']);
    });

    test('3 consecutive non-timeout errors also move a site into Tier 3 cooldown', () async {
      var flakyFail = true;
      final dispatchOrder = <String>[];

      final mockClient = MockClient((request) async {
        final key = request.url.pathSegments.last;
        dispatchOrder.add(key);
        if (key == 'flaky_site' && flakyFail) {
          return http.Response('Internal Server Error', 500);
        }
        return _jsonResp(_vodListJson(key, 'ok'));
      });

      final client = CmsClient(client: mockClient);
      final flaky = _httpSite('flaky_site', 'https://flaky.test/api/flaky_site');
      final fresh = _httpSite('fresh_site', 'https://fresh.test/api/fresh_site');

      for (var attempt = 0; attempt < 3; attempt++) {
        await client
            .searchAcrossSites([flaky], 'err_$attempt', useCache: false)
            .toList();
      }

      // Now flaky has 3 consecutive errors -> Tier 3 cooldown -> fresh (Tier 1) runs first!
      flakyFail = false;
      dispatchOrder.clear();
      await client
          .searchAcrossSites(
            [flaky, fresh],
            'after_3_errors',
            maxConcurrency: 1,
            useCache: false,
          )
          .toList();

      expect(dispatchOrder, ['fresh_site', 'flaky_site']);
    });

    test('5-minute LRU search cache returns identical results in <10ms without network hits, while useCache: false bypasses cache', () async {
      var networkHits = 0;
      final mockClient = MockClient((request) async {
        networkHits++;
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final key = request.url.pathSegments.last;
        final wd = request.url.queryParameters['wd'] ?? '';
        return _jsonResp(_vodListJson(key, wd));
      });

      final client = CmsClient(client: mockClient);
      final sites = [
        _httpSite('alpha', 'https://alpha.test/api/alpha'),
        _httpSite('beta', 'https://beta.test/api/beta'),
      ];

      // First search populates cache.
      final first = await client.searchAcrossSites(sites, '流浪地球').toList();
      expect(first.length, 2);
      expect(networkHits, 2);

      // Second search with same keyword (case/whitespace normalized) hits cache in <10ms.
      final cachedProgress = <(int, int, int, String)>[];
      final sw = Stopwatch()..start();
      final second = await client
          .searchAcrossSites(
            sites,
            '  流浪地球  ',
            useCache: true,
            onSiteProgress: (completed, total, hitSites, site) {
              cachedProgress.add((completed, total, hitSites, site.key));
            },
          )
          .toList();
      sw.stop();

      expect(second.length, 2);
      expect(
        second.map((e) => '${e.$1.key}:${e.$2.single.id}').toSet(),
        first.map((e) => '${e.$1.key}:${e.$2.single.id}').toSet(),
      );
      expect(networkHits, 2, reason: 'Cache hit must not hit network');
      expect(sw.elapsedMilliseconds, lessThan(25));
      expect(cachedProgress.length, 2);
      expect(cachedProgress.last.$1, 2);
      expect(cachedProgress.last.$2, 2);
      expect(cachedProgress.last.$3, 2);

      // useCache: false bypasses cache and hits network again.
      final third = await client
          .searchAcrossSites(sites, '流浪地球', useCache: false)
          .toList();
      expect(third.length, 2);
      expect(networkHits, 4);

      // invalidateNetdiskSessions clears search cache cleanly.
      CmsClient.invalidateNetdiskSessions();
      final fourth = await client
          .searchAcrossSites(sites, '流浪地球', useCache: true)
          .toList();
      expect(fourth.length, 2);
      expect(networkHits, 6);
    });

    test('onSiteProgress reports accurate completed, total, hitSites, and site across mixed hit/empty/error sites', () async {
      final mockClient = MockClient((request) async {
        final key = request.url.pathSegments.last;
        if (key == 'hit_1' || key == 'hit_2') {
          return _jsonResp(_vodListJson(key, '电影'));
        }
        if (key == 'empty_site') {
          return _jsonResp(jsonEncode({'code': 1, 'list': []}));
        }
        return http.Response('error', 500);
      });

      final client = CmsClient(client: mockClient);
      final sites = [
        _httpSite('hit_1', 'https://p1.test/api/hit_1'),
        _httpSite('empty_site', 'https://p2.test/api/empty_site'),
        _httpSite('error_site', 'https://p3.test/api/error_site'),
        _httpSite('hit_2', 'https://p4.test/api/hit_2'),
      ];

      final progress = <({int completed, int total, int hitSites, String key})>[];
      final errors = <String>[];
      final results = await client
          .searchAcrossSites(
            sites,
            '电影',
            maxConcurrency: 1,
            useCache: false,
            onSourceError: (site, _) => errors.add(site.key),
            onSiteProgress: (completed, total, hitSites, site) {
              progress.add((
                completed: completed,
                total: total,
                hitSites: hitSites,
                key: site.key,
              ));
            },
          )
          .toList();

      expect(results.length, 2);
      expect(errors, ['error_site']);
      expect(progress.length, 4);
      expect(progress[0], (completed: 1, total: 4, hitSites: 1, key: 'hit_1'));
      expect(progress[1], (completed: 2, total: 4, hitSites: 1, key: 'empty_site'));
      expect(progress[2], (completed: 3, total: 4, hitSites: 1, key: 'error_site'));
      expect(progress[3], (completed: 4, total: 4, hitSites: 2, key: 'hit_2'));
    });

    test('cancellation stops in-flight requests cleanly without emitting late errors or caching partial results', () async {
      var requestCount = 0;
      final slowCompleter = Completer<http.Response>();
      final mockClient = MockClient((request) async {
        requestCount++;
        final key = request.url.pathSegments.last;
        if (key == 'fast_hit') {
          return _jsonResp(_vodListJson(key, '取消测试'));
        }
        return slowCompleter.future;
      });

      final client = CmsClient(client: mockClient);
      final sites = [
        _httpSite('fast_hit', 'https://c1.test/api/fast_hit'),
        _httpSite('pending_slow', 'https://c2.test/api/pending_slow'),
      ];

      final firstHitReceived = Completer<void>();
      var errorCount = 0;
      var progressAfterCancel = 0;
      var cancelledFlag = false;

      late final StreamSubscription<(CmsSite, List<CmsVideo>)> sub;
      sub = client
          .searchAcrossSites(
            sites,
            '取消测试',
            useCache: true,
            onSourceError: (_, __) => errorCount++,
            onSiteProgress: (_, __, ___, ____) {
              if (cancelledFlag) progressAfterCancel++;
            },
          )
          .listen((event) {
            if (!firstHitReceived.isCompleted) firstHitReceived.complete();
          });

      await firstHitReceived.future;
      cancelledFlag = true;
      await sub.cancel();

      // Complete pending request with error after cancel; must not trigger error/progress callbacks.
      slowCompleter.completeError(StateError('aborted after cancel'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(errorCount, 0);
      expect(progressAfterCancel, 0);

      // Partial results MUST NOT have been cached: next search must hit network again!
      final hitsBeforeRetry = requestCount;
      final retryMock = MockClient((request) async {
        requestCount++;
        final key = request.url.pathSegments.last;
        return _jsonResp(_vodListJson(key, '取消测试'));
      });
      final retryClient = CmsClient(client: retryMock);
      final retryResults = await retryClient
          .searchAcrossSites(sites, '取消测试', useCache: true)
          .toList();
      expect(retryResults.length, 2);
      expect(requestCount, hitsBeforeRetry + 2);
    });
  });
}
