import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/series_scraper.dart';
import 'package:marco_movie/core/tmdb_service.dart';

void main() {
  tearDown(() async {
    TmdbArtworkService.currentConfig = const TmdbConfig();
    await TmdbArtworkService.instance.clearCache();
  });

  group('Title normalization, year & TV-hint extraction', () {
    test('cleans noisy Chinese and English titles for TMDB search', () {
      expect(
        TmdbArtworkService.cleanSearchTitle(
          '庆余年 第二季 [4K HDR 国语 更新至36集] (2024)',
        ),
        '庆余年',
      );
      expect(
        TmdbArtworkService.cleanSearchTitle(
          '流浪地球2 (2023) [4K 杜比视界 国语中字 未删减版]',
        ),
        '流浪地球2',
      );
      expect(
        TmdbArtworkService.cleanSearchTitle(
          '【更新至24集】繁花 4K HDR 粤语 蓝光 抢先版',
        ),
        '繁花',
      );
      expect(
        TmdbArtworkService.cleanSearchTitle(
          'Breaking Bad S05 [2160P HDR10+ 完结]',
        ),
        'Breaking Bad',
      );
      expect(
        TmdbArtworkService.cleanSearchTitle(
          'The Bear Season 3 1080P HD TC BD 中字',
        ),
        'The Bear',
      );
      expect(
        TmdbArtworkService.cleanSearchTitle(
          'Dune.Part.Two.2024.2160p.WEB-DL.HDR',
        ),
        'Dune Part Two',
      );
      expect(
        TmdbArtworkService.cleanSearchTitle('《三体》第1季（国语）'),
        '三体',
      );
      expect(
        TmdbArtworkService.cleanSearchTitle('【奥本海默】'),
        '奥本海默',
      );
    });

    test('extracts season hints, year hints, and TV preferences accurately', () {
      expect(
        TmdbArtworkService.extractSeasonHint(
          '庆余年 第二季 [4K HDR 国语 更新至36集] (2024)',
        ),
        2,
      );
      expect(
        TmdbArtworkService.extractSeasonHint('Breaking Bad S05E16'),
        5,
      );
      expect(
        TmdbArtworkService.extractSeasonHint('The Bear Season 3'),
        3,
      );
      expect(TmdbArtworkService.extractSeasonHint('流浪地球2'), isNull);

      expect(
        TmdbArtworkService.extractYearHint(
          '庆余年 第二季 [4K HDR 国语 更新至36集] (2024)',
          '',
        ),
        '2024',
      );
      expect(
        TmdbArtworkService.extractYearHint('流浪地球2 (2022)', '2023-01-22'),
        '2023',
      );
      expect(
        TmdbArtworkService.extractYearHint('千与千寻', ''),
        '',
      );

      expect(
        TmdbArtworkService.inferPreferTv(
          '庆余年 第二季 [4K HDR 国语 更新至36集] (2024)',
        ),
        isTrue,
      );
      expect(TmdbArtworkService.inferPreferTv('Breaking Bad S01'), isTrue);
      expect(TmdbArtworkService.inferPreferTv('鬼灭之刃', '', '动漫'), isTrue);
      expect(TmdbArtworkService.inferPreferTv('歌手', '第12期', '综艺'), isTrue);
      expect(TmdbArtworkService.inferPreferTv('葬送的芙莉莲', '', '番剧'), isTrue);
      expect(TmdbArtworkService.inferPreferTv('狂飙', '全39', '国产剧'), isTrue);

      // Movie genres/audio terms must not falsely trigger TV preference.
      expect(
        TmdbArtworkService.inferPreferTv('流浪地球2', '4K 杜比全景声', '科幻片'),
        isFalse,
      );
      expect(
        TmdbArtworkService.inferPreferTv('肖申克的救赎', 'HD中字', '剧情片'),
        isFalse,
      );
      expect(
        TmdbArtworkService.inferPreferTv('功夫', 'BD1080P', '喜剧'),
        isFalse,
      );
      expect(
        TmdbArtworkService.inferPreferTv('名侦探柯南 剧场版', 'HD', '电影'),
        isFalse,
      );
    });

    test('TmdbConfig validates URLs, detects auth mode, and round-trips JSON',
        () {
      const defaults = TmdbConfig();
      expect(defaults.isConfigured, isFalse);
      expect(defaults.normalizedApiBaseUrl, 'https://api.themoviedb.org');
      expect(defaults.normalizedImageBaseUrl, 'https://image.tmdb.org');
      expect(defaults.normalizedLanguage, 'zh-CN');

      const v3 = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'https://api-proxy.test///',
        imageBaseUrl: 'https://img-proxy.test/t/p/',
        language: 'zh-CN',
      );
      expect(v3.isConfigured, isTrue);
      expect(v3.isBearerToken, isFalse);
      expect(v3.normalizedApiBaseUrl, 'https://api-proxy.test');
      expect(v3.normalizedImageBaseUrl, 'https://img-proxy.test/t/p');

      const invalidUrls = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'ftp://invalid.test',
        imageBaseUrl: 'not a url',
      );
      expect(invalidUrls.normalizedApiBaseUrl, 'https://api.themoviedb.org');
      expect(invalidUrls.normalizedImageBaseUrl, 'https://image.tmdb.org');

      const jwt = TmdbConfig(
        apiKey: 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0In0.sig_part',
      );
      expect(jwt.isConfigured, isTrue);
      expect(jwt.isBearerToken, isTrue);
      expect(
        jwt.bearerToken,
        'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0In0.sig_part',
      );

      const prefixedBearer = TmdbConfig(apiKey: 'Bearer short_v4_token');
      expect(prefixedBearer.isConfigured, isTrue);
      expect(prefixedBearer.isBearerToken, isTrue);
      expect(prefixedBearer.bearerToken, 'short_v4_token');

      const emptyBearer = TmdbConfig(apiKey: 'Bearer   ');
      expect(emptyBearer.isConfigured, isFalse);

      const disabled = TmdbConfig(
        enabled: false,
        apiKey: '0123456789abcdef0123456789abcdef',
      );
      expect(disabled.isConfigured, isFalse);

      final roundTripped = TmdbConfig.fromJson(v3.toJson());
      expect(roundTripped, v3);
    });
  });

  group('Authentication modes (v3 api_key vs v4 Bearer header)', () {
    late HttpServer server;
    final recordedRequests = <({
      String path,
      Map<String, String> query,
      String? authHeader,
    })>[];

    setUp(() async {
      recordedRequests.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        recordedRequests.add((
          path: req.uri.path,
          query: Map<String, String>.from(req.uri.queryParameters),
          authHeader: req.headers.value(HttpHeaders.authorizationHeader),
        ));
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'results': [
              {
                'id': 91834,
                'media_type': 'tv',
                'name': '庆余年',
                'original_name': '庆余年',
                'first_air_date': '2019-11-26',
                'poster_path': '/qyn_poster.jpg',
                'backdrop_path': '/qyn_backdrop.jpg',
                'overview': '范闲成长史',
                'vote_average': 8.4,
                'popularity': 120.0,
              },
            ],
          }));
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('uses api_key query param for v3 keys and Bearer header for v4 tokens',
        () async {
      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final base = 'http://127.0.0.1:${server.port}';

      const v3Key = '0123456789abcdef0123456789abcdef';
      final v3Match = await service.resolveArtwork(
        '庆余年',
        config: TmdbConfig(
          apiKey: v3Key,
          apiBaseUrl: base,
          imageBaseUrl: base,
        ),
      );
      expect(v3Match, isNotNull);
      expect(recordedRequests.length, 2);
      expect(recordedRequests[0].path, '/3/search/multi');
      expect(recordedRequests[1].path, '/3/tv/91834/images');
      expect(recordedRequests[0].query['language'], 'zh-CN');
      expect(recordedRequests[0].query['include_adult'], 'false');
      for (final req in recordedRequests) {
        expect(req.query['api_key'], v3Key);
        expect(req.authHeader, isNull);
      }

      await service.clearCache();
      recordedRequests.clear();

      const jwtToken =
          'eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiJtYXJjbyIsInN1YiI6InRlc3QifQ.fake_sig_123';
      final v4Match = await service.resolveArtwork(
        '庆余年',
        config: TmdbConfig(
          apiKey: jwtToken,
          apiBaseUrl: base,
          imageBaseUrl: base,
        ),
      );
      expect(v4Match, isNotNull);
      expect(recordedRequests.length, 2);
      for (final req in recordedRequests) {
        expect(req.query.containsKey('api_key'), isFalse);
        expect(req.authHeader, 'Bearer $jwtToken');
      }

      await service.clearCache();
      recordedRequests.clear();

      final prefixedMatch = await service.resolveArtwork(
        '庆余年',
        fetchLandscapePoster: false,
        config: TmdbConfig(
          apiKey: 'Bearer my_prefixed_token',
          apiBaseUrl: base,
          imageBaseUrl: base,
        ),
      );
      expect(prefixedMatch, isNotNull);
      expect(recordedRequests.length, 1);
      expect(recordedRequests.first.query.containsKey('api_key'), isFalse);
      expect(recordedRequests.first.authHeader, 'Bearer my_prefixed_token');
    });
  });

  group('Ranking, custom imageBaseUrl, targeted & en-US artwork fallback', () {
    late HttpServer server;
    final seenPaths = <String>[];

    setUp(() async {
      seenPaths.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final path = req.uri.path;
        final query = req.uri.queryParameters['query'] ?? '';
        final lang = req.uri.queryParameters['language'] ?? '';
        seenPaths.add('$path?q=$query&lang=$lang');

        Map<String, dynamic> payload = {'results': <dynamic>[]};
        if (query == '沙丘' && path == '/3/search/multi') {
          payload = {
            'results': [
              {
                'id': 11,
                'media_type': 'person',
                'name': '沙丘导演',
              },
              {
                'id': 841,
                'media_type': 'movie',
                'title': '沙丘',
                'original_title': 'Dune',
                'release_date': '1984-12-14',
                'poster_path': '/dune1984.jpg',
                'backdrop_path': '/dune1984_bg.jpg',
                'vote_average': 6.2,
                'popularity': 40.0,
              },
              {
                'id': 438631,
                'media_type': 'movie',
                'title': '沙丘',
                'original_title': 'Dune',
                'release_date': '2021-09-15',
                'poster_path': '/dune2021.jpg',
                'backdrop_path': '/dune2021_bg.jpg',
                'overview': '天赋异禀的少年保罗',
                'vote_average': 7.8,
                'popularity': 180.0,
              },
              {
                'id': 90001,
                'media_type': 'tv',
                'name': '沙丘',
                'original_name': 'Dune: The Series',
                'first_air_date': '2021-10-01',
                'poster_path': '/dune_tv.jpg',
                'backdrop_path': '/dune_tv_bg.jpg',
                'vote_average': 7.5,
                'popularity': 60.0,
              },
            ],
          };
        } else if (query == '神秘剧集') {
          if (path == '/3/search/multi' && lang == 'zh-CN') {
            payload = {
              'results': [
                {
                  'id': 777,
                  'media_type': 'tv',
                  'name': '神秘剧集',
                  'original_name': 'Mystery Show',
                  'first_air_date': '2024-03-01',
                  'poster_path': '/zh_poster_only.jpg',
                  'backdrop_path': null,
                  'overview': '中文简介保留',
                  'vote_average': 8.1,
                },
              ],
            };
          } else if (lang == 'en-US') {
            payload = {
              'results': [
                {
                  'id': 777,
                  'media_type': 'tv',
                  'name': 'Mystery Show',
                  'original_name': 'Mystery Show',
                  'first_air_date': '2024-03-01',
                  'poster_path': '/en_poster.jpg',
                  'backdrop_path': '/en_backdrop_filled.jpg',
                  'overview': 'English overview',
                  'vote_average': 8.1,
                },
              ],
            };
          }
        } else if (query == '纯剧集目标') {
          if (path == '/3/search/multi') {
            // Only returns a movie, forcing targeted `/3/search/tv` fallback.
            payload = {
              'results': [
                {
                  'id': 501,
                  'media_type': 'movie',
                  'title': '纯剧集目标 番外电影',
                  'release_date': '2022-01-01',
                  'poster_path': '/mv.jpg',
                  'backdrop_path': '/mv_bg.jpg',
                },
              ],
            };
          } else if (path == '/3/search/tv') {
            payload = {
              'results': [
                {
                  'id': 502,
                  'name': '纯剧集目标',
                  'original_name': 'Pure TV Target',
                  'first_air_date': '2024-05-01',
                  'poster_path': '/tv_exact.jpg',
                  'backdrop_path': '/tv_exact_bg.jpg',
                  'vote_average': 8.7,
                },
              ],
            };
          }
        }

        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(payload));
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('ranks by exact title, year, mediaType preference and builds custom image URLs',
        () async {
      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}/',
        imageBaseUrl: 'https://cdn-proxy.test/',
      );

      final movieMatch = await service.resolveArtwork(
        '沙丘 [4K HDR] (2021)',
        preferTv: false,
        config: cfg,
      );
      expect(movieMatch, isNotNull);
      expect(movieMatch!.tmdbId, 438631);
      expect(movieMatch.mediaType, 'movie');
      expect(movieMatch.year, '2021');
      expect(
        movieMatch.posterUrl,
        'https://cdn-proxy.test/t/p/w500/dune2021.jpg',
      );
      expect(
        movieMatch.backdropUrl,
        'https://cdn-proxy.test/t/p/w1280/dune2021_bg.jpg',
      );

      final tvMatch = await service.resolveArtwork(
        '沙丘',
        year: '2021',
        preferTv: true,
        config: cfg,
      );
      expect(tvMatch, isNotNull);
      expect(tvMatch!.tmdbId, 90001);
      expect(tvMatch.mediaType, 'tv');
      expect(
        tvMatch.posterUrl,
        'https://cdn-proxy.test/t/p/w500/dune_tv.jpg',
      );

      // JSON round-trip preserves all artwork fields.
      final jsonRoundTrip = TmdbArtworkMatch.fromJson(movieMatch.toJson());
      expect(jsonRoundTrip, movieMatch);
    });

    test('backfills missing backdrop from en-US while keeping zh-CN title and overview',
        () async {
      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'https://img.example/t/p',
        language: 'zh-CN',
      );

      final match = await service.resolveArtwork('神秘剧集', config: cfg);
      expect(match, isNotNull);
      expect(match!.tmdbId, 777);
      expect(match.title, '神秘剧集');
      expect(match.overview, '中文简介保留');
      expect(
        match.posterUrl,
        'https://img.example/t/p/w500/zh_poster_only.jpg',
      );
      expect(
        match.backdropUrl,
        'https://img.example/t/p/w1280/en_backdrop_filled.jpg',
      );
      expect(seenPaths.any((p) => p.contains('lang=en-US')), isTrue);
    });

    test('falls back to targeted /3/search/tv when multi misses preferTv',
        () async {
      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'http://127.0.0.1:${server.port}',
      );

      final match = await service.resolveArtwork(
        '纯剧集目标 第1季',
        preferTv: true,
        config: cfg,
      );
      expect(match, isNotNull);
      expect(match!.tmdbId, 502);
      expect(match.mediaType, 'tv');
      expect(seenPaths.any((p) => p.startsWith('/3/search/tv')), isTrue);
    });
  });

  group('In-flight deduplication, LRU/disk cache, negative cache & batching',
      () {
    late HttpServer server;
    late Directory tempDir;
    var totalRequests = 0;
    var activeRequests = 0;
    var maxConcurrentRequests = 0;

    setUp(() async {
      totalRequests = 0;
      activeRequests = 0;
      maxConcurrentRequests = 0;
      tempDir = await Directory.systemTemp.createTemp('marco_tmdb_test_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        totalRequests++;
        activeRequests++;
        if (activeRequests > maxConcurrentRequests) {
          maxConcurrentRequests = activeRequests;
        }
        try {
          await Future<void>.delayed(const Duration(milliseconds: 60));
          final q = req.uri.queryParameters['query'] ?? '';
          if (q == '不存在的作品') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'results': <dynamic>[]}));
          } else if (q == '服务端故障') {
            req.response
              ..statusCode = HttpStatus.internalServerError
              ..write('Internal Server Error');
          } else {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'results': [
                  {
                    'id': 1000 + q.hashCode.abs() % 50000,
                    'media_type': 'tv',
                    'name': q,
                    'original_name': q,
                    'first_air_date': '2024-01-01',
                    'poster_path': '/poster_${q.length}.jpg',
                    'backdrop_path': '/backdrop_${q.length}.jpg',
                    'vote_average': 8.2,
                  },
                ],
              }));
          }
          await req.response.close();
        } finally {
          activeRequests--;
        }
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('coalesces 5 concurrent requests into 1 HTTP call and persists cache to disk',
        () async {
      final cacheFile = '${tempDir.path}/tmdb_cache.json';
      final service = TmdbArtworkService(
        cacheFilePath: cacheFile,
        saveDebounce: const Duration(milliseconds: 20),
      );
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'http://127.0.0.1:${server.port}',
      );

      final concurrentResults = await Future.wait(
        List<Future<TmdbArtworkMatch?>>.generate(
          5,
          (_) => service.resolveArtwork('庆余年 第二季 [4K]', config: cfg),
        ),
      );

      expect(totalRequests, 2);
      expect(service.cacheEntryCount, 1);
      for (final match in concurrentResults) {
        expect(match, isNotNull);
        expect(match!.title, '庆余年');
      }

      // Subsequent lookup with a new imageBaseUrl hits memory cache (0 new HTTP)
      // and dynamically rewrites artwork URLs to the new image CDN.
      final proxyHit = await service.resolveArtwork(
        '庆余年 第二季',
        config: cfg.copyWith(imageBaseUrl: 'https://new-cdn.test'),
      );
      expect(totalRequests, 2);
      expect(proxyHit!.posterUrl, startsWith('https://new-cdn.test/t/p/w500/'));

      await service.flushCache();
      expect(File(cacheFile).existsSync(), isTrue);

      // Fresh service instance reloads from disk cache with 0 HTTP requests.
      final service2 = TmdbArtworkService(cacheFilePath: cacheFile);
      addTearDown(service2.dispose);
      final diskHit = await service2.resolveArtwork(
        '庆余年 第二季',
        config: cfg,
      );
      expect(totalRequests, 2);
      expect(diskHit, isNotNull);
      expect(diskHit!.title, '庆余年');
      expect(service2.cacheEntryCount, 1);

      await service2.clearCache();
      expect(service2.cacheEntryCount, 0);
      expect(File(cacheFile).existsSync(), isFalse);
    });

    test('negative-caches 200 misses for 6 hours without poisoning on 500 errors',
        () async {
      var fakeNow = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final service = TmdbArtworkService(now: () => fakeNow);
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'http://127.0.0.1:${server.port}',
      );

      final miss1 = await service.resolveArtwork('不存在的作品', config: cfg);
      expect(miss1, isNull);
      final reqsAfterFirstMiss = totalRequests;
      expect(reqsAfterFirstMiss, greaterThan(0));
      expect(service.cacheEntryCount, 1);

      // Cached miss within 6h TTL must make 0 additional HTTP requests.
      final miss2 = await service.resolveArtwork('不存在的作品', config: cfg);
      expect(miss2, isNull);
      expect(totalRequests, reqsAfterFirstMiss);

      // Advancing past 6 hours expires negative cache and re-queries TMDB.
      fakeNow = fakeNow.add(const Duration(hours: 7));
      final miss3 = await service.resolveArtwork('不存在的作品', config: cfg);
      expect(miss3, isNull);
      expect(totalRequests, greaterThan(reqsAfterFirstMiss));

      // Transient HTTP 500 must NOT enter the negative cache.
      final beforeErr = totalRequests;
      final errRes = await service.resolveArtwork('服务端故障', config: cfg);
      expect(errRes, isNull);
      final afterFirstErr = totalRequests;
      expect(afterFirstErr, greaterThan(beforeErr));

      await service.resolveArtwork('服务端故障', config: cfg);
      expect(totalRequests, greaterThan(afterFirstErr));
    });

    test('enrichArtworkBatch bounds concurrency to 4 and tolerates misses',
        () async {
      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'http://127.0.0.1:${server.port}',
      );

      final batch = <TmdbArtworkQuery>[
        for (int i = 1; i <= 8; i++)
          TmdbArtworkQuery(key: 'v$i', title: '测试剧集$i', preferTv: true),
        const TmdbArtworkQuery(key: 'miss', title: '不存在的作品'),
        const TmdbArtworkQuery(key: 'err', title: '服务端故障'),
      ];

      final results = await service.enrichArtworkBatch(
        batch,
        config: cfg,
        maxConcurrency: 4,
      );

      expect(maxConcurrentRequests, lessThanOrEqualTo(4));
      expect(results.length, 8);
      expect(results.containsKey('v1'), isTrue);
      expect(results.containsKey('v8'), isTrue);
      expect(results.containsKey('miss'), isFalse);
      expect(results.containsKey('err'), isFalse);
    });
  });

  group('testConnection diagnostics', () {
    late HttpServer server;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path != '/3/configuration') {
          req.response
            ..statusCode = HttpStatus.notFound
            ..write('Not Found');
          await req.response.close();
          return;
        }
        final apiKey = req.uri.queryParameters['api_key'] ?? '';
        final auth = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
        if (apiKey == 'valid_v3_key_1234567890abcdef1234' ||
            auth == 'Bearer valid_v4_bearer_token') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'images': {
                'secure_base_url': 'https://image.tmdb.org/t/p/',
                'poster_sizes': ['w500', 'original'],
                'backdrop_sizes': ['w1280', 'original'],
              },
            }));
        } else {
          req.response
            ..statusCode = HttpStatus.unauthorized
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'status_code': 7,
              'status_message': 'Invalid API key',
            }));
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('reports ok=true on 200 and ok=false with statusCode=401 on bad key',
        () async {
      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final base = 'http://127.0.0.1:${server.port}';

      final okRes = await service.testConnection(
        TmdbConfig(
          apiKey: 'valid_v3_key_1234567890abcdef1234',
          apiBaseUrl: base,
          imageBaseUrl: 'https://img-custom.test/',
        ),
      );
      expect(okRes['ok'], isTrue);
      expect(okRes['statusCode'], 200);
      expect(okRes['latencyMs'], isA<int>());
      expect((okRes['latencyMs'] as int) >= 0, isTrue);
      expect(okRes['imageBaseUrl'], 'https://img-custom.test');
      expect((okRes['message'] as String).isNotEmpty, isTrue);

      final bearerOk = await service.testConnection(
        TmdbConfig(
          apiKey: 'Bearer valid_v4_bearer_token',
          apiBaseUrl: base,
          imageBaseUrl: '',
        ),
      );
      expect(bearerOk['ok'], isTrue);
      expect(bearerOk['statusCode'], 200);
      expect(bearerOk['imageBaseUrl'], 'https://image.tmdb.org/t/p');

      final badKeyRes = await service.testConnection(
        TmdbConfig(
          apiKey: 'wrong_key_1234567890abcdef123456',
          apiBaseUrl: base,
        ),
      );
      expect(badKeyRes['ok'], isFalse);
      expect(badKeyRes['statusCode'], 401);
      expect(badKeyRes['message'], contains('401'));

      final missingKeyRes = await service.testConnection(
        TmdbConfig(apiKey: '', apiBaseUrl: base),
      );
      expect(missingKeyRes['ok'], isFalse);
      expect(missingKeyRes['statusCode'], 0);

      final invalidUrlRes = await service.testConnection(
        const TmdbConfig(
          apiKey: 'valid_v3_key_1234567890abcdef1234',
          apiBaseUrl: 'ftp://invalid.test',
        ),
      );
      expect(invalidUrlRes['ok'], isFalse);
      expect(invalidUrlRes['statusCode'], 0);
    });
  });

  group('SeriesScraper.searchCandidates TMDB integration', () {
    late HttpServer server;
    var requestCount = 0;

    setUp(() async {
      requestCount = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        requestCount++;
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'results': [
              {
                'id': 91834,
                'media_type': 'tv',
                'name': '庆余年',
                'original_name': 'Joy of Life',
                'first_air_date': '2019-11-26',
                'poster_path': '/qyn_p.jpg',
                'backdrop_path': '/qyn_b.jpg',
                'overview': '少年范闲的江湖与庙堂传奇',
                'vote_average': 8.4,
                'number_of_episodes': 46,
                'popularity': 150.0,
              },
              {
                'id': 438631,
                'media_type': 'movie',
                'title': '庆余年特别电影',
                'original_title': 'Joy of Life Movie',
                'release_date': '2024-05-01',
                'poster_path': '/qyn_mv_p.jpg',
                'backdrop_path': '/qyn_mv_b.jpg',
                'overview': '特别篇电影',
                'vote_average': 7.9,
                'popularity': 45.0,
              },
            ],
          }));
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('skips TMDB gracefully when unconfigured and returns mapped candidates when configured',
        () async {
      // 1. Unconfigured: zero TMDB requests, returns empty list cleanly.
      TmdbArtworkService.currentConfig = const TmdbConfig();
      final unconfigured = await SeriesScraper.searchCandidates('庆余年');
      expect(unconfigured, isEmpty);
      expect(requestCount, 0);

      // 2. Configured: queries TMDB and maps candidates accurately.
      final base = 'http://127.0.0.1:${server.port}';
      TmdbArtworkService.currentConfig = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: base,
        imageBaseUrl: base,
      );

      final candidates = await SeriesScraper.searchCandidates('庆余年');
      expect(requestCount, greaterThan(0));
      expect(candidates.length, 2);

      final tv = candidates.first;
      expect(tv.source, 'tmdb');
      expect(tv.subjectId, 'tv:91834');
      expect(tv.title, '庆余年');
      expect(tv.subtitle, 'Joy of Life');
      expect(tv.year, '2019');
      expect(tv.isTv, isTrue);
      expect(tv.mediaBadge, 'TMDB 剧集');
      expect(tv.posterUrl, '$base/t/p/w500/qyn_p.jpg');
      expect(tv.backdropUrl, '$base/t/p/w1280/qyn_b.jpg');
      expect(tv.synopsis, '少年范闲的江湖与庙堂传奇');
      expect(tv.rating, 8.4);
      expect(tv.episodeCount, 46);

      final movieOnly = await SeriesScraper.searchCandidates(
        '庆余年',
        filter: 'movie',
      );
      expect(movieOnly.length, 1);
      expect(movieOnly.first.source, 'tmdb');
      expect(movieOnly.first.subjectId, 'movie:438631');
      expect(movieOnly.first.isTv, isFalse);
      expect(movieOnly.first.mediaBadge, 'TMDB 电影');
    });
  });

  group('HD landscape poster ranking, two-phase onPreliminaryMatch & peekCachedArtwork',
      () {
    late HttpServer server;
    Completer<void>? imagesGate;
    final requestedUrls = <String>[];

    setUp(() async {
      imagesGate = null;
      requestedUrls.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final path = req.uri.path;
        final query = req.uri.queryParameters['query'] ?? '';
        requestedUrls.add('${req.uri.path}?${req.uri.query}');

        if (path == '/3/search/multi') {
          if (query == '三体') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'results': [
                  {
                    'id': 2001,
                    'media_type': 'tv',
                    'name': '三体',
                    'original_name': 'Three-Body',
                    'first_air_date': '2023-01-15',
                    'poster_path': '/santi_vertical_poster.jpg',
                    'backdrop_path': '/santi_search_still.jpg',
                    'overview': '纳米科学家汪淼与刑警史强联手调查。',
                    'vote_average': 8.5,
                    'popularity': 240.0,
                  },
                ],
              }));
          } else if (query == '英文剧') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'results': [
                  {
                    'id': 2002,
                    'media_type': 'tv',
                    'name': '英文剧',
                    'original_name': 'English Show',
                    'first_air_date': '2024-02-01',
                    'poster_path': '/en_vertical.jpg',
                    'backdrop_path': '/en_search_still.jpg',
                    'vote_average': 8.1,
                  },
                ],
              }));
          } else if (query == '纯剧照') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'results': [
                  {
                    'id': 2003,
                    'media_type': 'tv',
                    'name': '纯剧照',
                    'original_name': 'Textless Show',
                    'first_air_date': '2024-03-01',
                    'poster_path': '/still_vertical.jpg',
                    'backdrop_path': '/still_search_fallback.jpg',
                    'vote_average': 7.9,
                  },
                ],
              }));
          } else if (query == '全竖图陷阱') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'results': [
                  {
                    'id': 2004,
                    'media_type': 'movie',
                    'title': '全竖图陷阱',
                    'original_title': 'Vertical Trap',
                    'release_date': '2025-01-01',
                    'poster_path': '/trap_vertical_2x3.jpg',
                    'backdrop_path': '/trap_search_16x9.jpg',
                    'vote_average': 7.5,
                  },
                ],
              }));
          } else {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'results': <dynamic>[]}));
          }
          await req.response.close();
          return;
        }

        if (path == '/3/tv/2001/images') {
          if (imagesGate != null && !imagesGate!.isCompleted) {
            await imagesGate!.future;
          }
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              // Vertical posters MUST NEVER be inspected as landscape artwork.
              'posters': [
                {
                  'file_path': '/vertical_poster_ignored.jpg',
                  'iso_639_1': 'zh',
                  'aspect_ratio': 0.667,
                  'width': 2000,
                  'height': 3000,
                  'vote_average': 10.0,
                  'vote_count': 999,
                },
              ],
              'backdrops': [
                // Vertical masquerading in backdrops: MUST BE REJECTED!
                {
                  'file_path': '/bad_vertical_in_backdrops.jpg',
                  'iso_639_1': 'zh',
                  'aspect_ratio': 0.75,
                  'width': 900,
                  'height': 1200,
                  'vote_average': 9.9,
                  'vote_count': 500,
                },
                // Low-res (< 640px wide): MUST BE REJECTED!
                {
                  'file_path': '/bad_tiny_zh.jpg',
                  'iso_639_1': 'zh',
                  'aspect_ratio': 1.778,
                  'width': 480,
                  'height': 270,
                  'vote_average': 9.8,
                  'vote_count': 400,
                },
                // 4:3 (< 1.35 aspect ratio): MUST BE REJECTED!
                {
                  'file_path': '/bad_4x3_zh.jpg',
                  'iso_639_1': 'zh',
                  'aspect_ratio': 1.333,
                  'width': 1200,
                  'height': 900,
                  'vote_average': 9.7,
                  'vote_count': 300,
                },
                // Valid Chinese sub-HD (960px) — should lose to HD (>= 1280px).
                {
                  'file_path': '/zh_sd_960.jpg',
                  'iso_639_1': 'zh',
                  'aspect_ratio': 1.778,
                  'width': 960,
                  'height': 540,
                  'vote_average': 9.5,
                  'vote_count': 100,
                },
                // Tier 1 winner: HD Chinese landscape poster (1920x1080).
                {
                  'file_path': '/zh_hd_landscape_poster.jpg',
                  'iso_639_1': 'zh-CN',
                  'aspect_ratio': 1.778,
                  'width': 1920,
                  'height': 1080,
                  'vote_average': 8.9,
                  'vote_count': 42,
                },
                // Tier 2: HD English landscape poster (should lose to Tier 1).
                {
                  'file_path': '/en_hd_landscape_poster.jpg',
                  'iso_639_1': 'en',
                  'aspect_ratio': 1.778,
                  'width': 3840,
                  'height': 2160,
                  'vote_average': 9.6,
                  'vote_count': 200,
                },
                // Tier 3: Textless HD landscape still.
                {
                  'file_path': '/textless_hd_still.jpg',
                  'iso_639_1': null,
                  'aspect_ratio': 1.778,
                  'width': 1920,
                  'height': 1080,
                  'vote_average': 8.4,
                  'vote_count': 88,
                },
              ],
            }));
          await req.response.close();
          return;
        }

        if (path == '/3/tv/2002/images') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [
                // Tier 2 winner (no Chinese tier present).
                {
                  'file_path': '/en_tier2_landscape.jpg',
                  'iso_639_1': 'en',
                  'aspect_ratio': 1.778,
                  'width': 1920,
                  'height': 1080,
                  'vote_average': 8.2,
                  'vote_count': 30,
                },
                // Tier 3 textless still.
                {
                  'file_path': '/en_tier3_still.jpg',
                  'iso_639_1': '',
                  'aspect_ratio': 1.778,
                  'width': 1920,
                  'height': 1080,
                  'vote_average': 9.0,
                  'vote_count': 90,
                },
              ],
            }));
          await req.response.close();
          return;
        }

        if (path == '/3/tv/2003/images') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [
                // Only Tier 3 textless stills available.
                {
                  'file_path': '/tier3_still_low_vote.jpg',
                  'iso_639_1': null,
                  'aspect_ratio': 1.778,
                  'width': 1920,
                  'height': 1080,
                  'vote_average': 5.1,
                  'vote_count': 10,
                },
                {
                  'file_path': '/tier3_still_best.jpg',
                  'iso_639_1': null,
                  'aspect_ratio': 1.778,
                  'width': 2560,
                  'height': 1440,
                  'vote_average': 8.8,
                  'vote_count': 55,
                },
              ],
            }));
          await req.response.close();
          return;
        }

        if (path == '/3/movie/2004/images') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [
                {
                  'file_path': '/only_vertical_bad.jpg',
                  'iso_639_1': 'zh',
                  'aspect_ratio': 0.667,
                  'width': 1000,
                  'height': 1500,
                  'vote_average': 9.9,
                  'vote_count': 500,
                },
                {
                  'file_path': '/only_square_bad.jpg',
                  'iso_639_1': 'en',
                  'aspect_ratio': 1.0,
                  'width': 1080,
                  'height': 1080,
                  'vote_average': 9.5,
                  'vote_count': 200,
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
      if (imagesGate != null && !imagesGate!.isCompleted) {
        imagesGate!.complete();
      }
      await server.close(force: true);
    });

    test('ranks Tier 1 (Chinese) > Tier 2 (English) > Tier 3 (textless still) and strictly rejects vertical images',
        () async {
      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'https://img-cdn.test',
      );

      // Tier 1: Chinese HD landscape poster beats vertical zh, SD zh, and higher-voted en.
      final zhMatch = await service.resolveArtwork(
        '三体',
        preferTv: true,
        config: cfg,
      );
      expect(zhMatch, isNotNull);
      expect(zhMatch!.landscapePosterPath, '/zh_hd_landscape_poster.jpg');
      expect(
        zhMatch.landscapePosterUrl,
        'https://img-cdn.test/t/p/w1280/zh_hd_landscape_poster.jpg',
      );
      expect(zhMatch.backdropPath, '/textless_hd_still.jpg');
      expect(
        zhMatch.backdropUrl,
        'https://img-cdn.test/t/p/w1280/textless_hd_still.jpg',
      );
      expect(
        zhMatch.effectiveLandscapeUrl,
        'https://img-cdn.test/t/p/w1280/zh_hd_landscape_poster.jpg',
      );
      expect(
        requestedUrls.any(
          (u) => u.startsWith(
            '/3/tv/2001/images?include_image_language=zh%2Czh-CN%2Czh-TW%2Cen%2Cnull',
          ),
        ),
        isTrue,
      );

      // Tier 2: English HD landscape poster selected when no Chinese tier exists.
      final enMatch = await service.resolveArtwork(
        '英文剧',
        preferTv: true,
        config: cfg,
      );
      expect(enMatch, isNotNull);
      expect(enMatch!.landscapePosterPath, '/en_tier2_landscape.jpg');
      expect(enMatch.backdropPath, '/en_tier3_still.jpg');
      expect(
        enMatch.effectiveLandscapeUrl,
        'https://img-cdn.test/t/p/w1280/en_tier2_landscape.jpg',
      );

      // Tier 3: Fallback to best textless HD still when Tier 1 & 2 are absent.
      final stillMatch = await service.resolveArtwork(
        '纯剧照',
        preferTv: true,
        config: cfg,
      );
      expect(stillMatch, isNotNull);
      expect(stillMatch!.landscapePosterPath, '');
      expect(stillMatch.landscapePosterUrl, '');
      expect(stillMatch.backdropPath, '/tier3_still_best.jpg');
      expect(
        stillMatch.effectiveLandscapeUrl,
        'https://img-cdn.test/t/p/w1280/tier3_still_best.jpg',
      );

      // Vertical/square trap: all bad /images candidates rejected; keeps 16:9 search backdrop,
      // never falls back to vertical 2:3 poster_path!
      final trapMatch = await service.resolveArtwork(
        '全竖图陷阱',
        preferTv: false,
        config: cfg,
      );
      expect(trapMatch, isNotNull);
      expect(trapMatch!.landscapePosterUrl, '');
      expect(
        trapMatch.effectiveLandscapeUrl,
        'https://img-cdn.test/t/p/w1280/trap_search_16x9.jpg',
      );
      expect(trapMatch.effectiveLandscapeUrl, isNot(contains('trap_vertical')));
      expect(trapMatch.effectiveLandscapeUrl, isNot(contains('only_vertical')));
    });

    test('fires onPreliminaryMatch immediately after /3/search/multi before delayed /images completes',
        () async {
      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'https://img-cdn.test',
      );

      imagesGate = Completer<void>();
      final prelimReceived = Completer<TmdbArtworkMatch>();

      final resolveFuture = service.resolveArtwork(
        '三体',
        preferTv: true,
        config: cfg,
        fetchLandscapePoster: true,
        onPreliminaryMatch: (prelim) {
          if (!prelimReceived.isCompleted) {
            prelimReceived.complete(prelim);
          }
        },
      );

      // Preliminary match MUST arrive while /images is still blocked on imagesGate!
      final prelim = await prelimReceived.future.timeout(
        const Duration(seconds: 2),
      );
      expect(imagesGate!.isCompleted, isFalse);
      expect(
        prelim.effectiveLandscapeUrl,
        'https://img-cdn.test/t/p/w1280/santi_search_still.jpg',
      );
      expect(prelim.landscapePosterUrl, '');

      // Unblock /images and confirm final return upgrades to Tier 1 Chinese landscape poster.
      imagesGate!.complete();
      final finalMatch = await resolveFuture;
      expect(finalMatch, isNotNull);
      expect(
        finalMatch!.effectiveLandscapeUrl,
        'https://img-cdn.test/t/p/w1280/zh_hd_landscape_poster.jpg',
      );
      expect(
        finalMatch.landscapePosterUrl,
        'https://img-cdn.test/t/p/w1280/zh_hd_landscape_poster.jpg',
      );

      // Verify enrichArtworkBatch streams both preliminary and upgraded callbacks via onProgressMatch.
      await service.clearCache();
      imagesGate = Completer<void>();
      final progressEvents = <({String key, String effectiveLandscape})>[];
      final firstProgressCompleter = Completer<void>();
      final batchFuture = service.enrichArtworkBatch(
        const [TmdbArtworkQuery(key: 'hero_0', title: '三体', preferTv: true)],
        config: cfg,
        fetchLandscapePoster: true,
        onProgressMatch: (key, match) {
          progressEvents.add((
            key: key,
            effectiveLandscape: match.effectiveLandscapeUrl,
          ));
          if (!firstProgressCompleter.isCompleted) {
            firstProgressCompleter.complete();
          }
        },
      );

      await firstProgressCompleter.future.timeout(const Duration(seconds: 2));
      expect(progressEvents.length, 1);
      expect(
        progressEvents.first.effectiveLandscape,
        'https://img-cdn.test/t/p/w1280/santi_search_still.jpg',
      );

      imagesGate!.complete();
      final batchResults = await batchFuture;
      expect(batchResults['hero_0']?.landscapePosterPath, '/zh_hd_landscape_poster.jpg');
      expect(progressEvents.length, 2);
      expect(
        progressEvents.last.effectiveLandscape,
        'https://img-cdn.test/t/p/w1280/zh_hd_landscape_poster.jpg',
      );
    });

    test('peekCachedArtwork returns 0ms synchronous effectiveLandscapeUrl and rewrites imageBaseUrl',
        () async {
      var fakeNow = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final service = TmdbArtworkService(now: () => fakeNow);
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'https://img-a.test',
      );

      // Cold cache returns null synchronously.
      expect(service.peekCachedArtwork(title: '三体', preferTv: true, config: cfg), isNull);

      await service.resolveArtwork('三体', preferTv: true, config: cfg);
      await service.resolveArtwork('全竖图陷阱', config: cfg); // cached under 'any'
      await service.resolveArtwork('不存在的影片', config: cfg); // negative cache

      final reqCountBeforePeek = requestedUrls.length;

      // Synchronous 0ms hit with custom mirror rewrite.
      final peeked = service.peekCachedArtwork(
        title: '三体 [4K HDR]',
        preferTv: true,
        config: cfg.copyWith(imageBaseUrl: 'https://img-mirror.test'),
      );
      expect(peeked, isNotNull);
      expect(
        peeked!.effectiveLandscapeUrl,
        'https://img-mirror.test/t/p/w1280/zh_hd_landscape_poster.jpg',
      );
      expect(
        peeked.posterUrl,
        'https://img-mirror.test/t/p/w500/santi_vertical_poster.jpg',
      );

      // Movie cached under 'any' is still synchronously found when peeked with preferTv: false.
      final peekedMovie = service.peekCachedArtwork(
        title: '全竖图陷阱',
        preferTv: false,
        config: cfg,
      );
      expect(peekedMovie, isNotNull);
      expect(
        peekedMovie!.effectiveLandscapeUrl,
        'https://img-a.test/t/p/w1280/trap_search_16x9.jpg',
      );

      // Negative-cached entry returns null.
      expect(
        service.peekCachedArtwork(title: '不存在的影片', config: cfg),
        isNull,
      );

      // Zero new HTTP calls made during synchronous peeks.
      expect(requestedUrls.length, reqCountBeforePeek);

      // Expired entries (> 7 days) return null synchronously.
      fakeNow = fakeNow.add(const Duration(days: 8));
      expect(
        service.peekCachedArtwork(title: '三体', preferTv: true, config: cfg),
        isNull,
      );
    });
  });
}
