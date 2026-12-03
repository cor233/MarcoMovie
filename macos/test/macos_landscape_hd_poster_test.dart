// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/curated_discovery.dart';
import 'package:marco_movie/core/series_scraper.dart';
import 'package:marco_movie/core/tmdb_service.dart';
import 'package:marco_movie/ui/poster_image.dart';

Future<Uint8List> _makeSolidPng(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  // Paint 2D high-entropy cells so PNG size stays above 18KB and exercises real pixel-width checks.
  var seed = 0x1234567;
  const step = 8;
  for (int y = 0; y < height; y += step) {
    for (int x = 0; x < width; x += step) {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      final paint = ui.Paint()
        ..color = ui.Color.fromARGB(
          255,
          (seed >> 16) & 0xff,
          (seed >> 8) & 0xff,
          seed & 0xff,
        );
      canvas.drawRect(
        ui.Rect.fromLTWH(
          x.toDouble(),
          y.toDouble(),
          step.toDouble(),
          step.toDouble(),
        ),
        paint,
      );
    }
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('macOS 0.7.0 Landscape HD Poster Resolution Fixes', () {
    test('normalizes Douban thumbnail stills (/m/, /s/, /sqxs/, /small/, /medium/) and domestic CDNs to HD', () {
      final rawImg9Mid = Uri(
        scheme: 'https',
        host: 'img9.doubanio.com',
        path: '/view/photo/m/public/p2913865140.webp',
      ).toString();
      final rawQpic = Uri(
        scheme: 'https',
        host: 'puui.qpic.cn',
        path: '/vcover_hz_pic/0/sample123/332',
      ).toString();
      final expectedQpic = Uri(
        scheme: 'https',
        host: 'puui.qpic.cn',
        path: '/vcover_hz_pic/0/sample123/0',
      ).toString();
      final rawIqiyi = Uri(
        scheme: 'https',
        host: 'pic1.iqiyipic.com',
        path: '/image/20260101/abc_480_270.jpg',
      ).toString();
      final expectedIqiyi = Uri(
        scheme: 'https',
        host: 'pic1.iqiyipic.com',
        path: '/image/20260101/abc.jpg',
      ).toString();

      expect(
        SeriesScraper.normalizeDoubanStillUrl(rawImg9Mid),
        'https://img3.doubanio.com/view/photo/l/public/p2913865140.jpg',
      );
      expect(
        SeriesScraper.normalizeDoubanStillUrl(
          'https://img1.doubanio.com/view/photo/sqxs/public/p2913865140.jpg',
        ),
        'https://img1.doubanio.com/view/photo/l/public/p2913865140.jpg',
      );
      expect(
        SeriesScraper.normalizeDoubanStillUrl(
          'http://img2.doubanio.com/view/photo/s/public/p2913865140.jpg',
        ),
        'https://img2.doubanio.com/view/photo/l/public/p2913865140.jpg',
      );
      expect(
        SeriesScraper.normalizeDoubanStillUrl(
          'https://img3.doubanio.com/view/photo/raw/public/p2913865140.jpg',
        ),
        'https://img3.doubanio.com/view/photo/l/public/p2913865140.jpg',
      );
      expect(
        PosterLoader.upgradeUrlToHd(
          'https://img3.doubanio.com/view/photo/raw/public/p2913865140.jpg',
        ),
        'https://img3.doubanio.com/view/photo/l/public/p2913865140.jpg',
      );
      expect(
        PosterLoader.upgradeUrlToHd(
          'https://image.tmdb.org/t/p/w300/sample_backdrop.jpg',
        ),
        'https://image.tmdb.org/t/p/w1280/sample_backdrop.jpg',
      );
      expect(PosterLoader.upgradeUrlToHd(rawQpic), expectedQpic);
      expect(PosterLoader.upgradeUrlToHd(rawIqiyi), expectedIqiyi);
    });

    test('CuratedDiscoveryService upgrades Douban curated posters and backdrops from thumbnails to HD', () {
      final rawPosterImg9 = Uri(
        scheme: 'https',
        host: 'img9.doubanio.com',
        path: '/view/photo/s_ratio_poster/public/p111222.webp',
      ).toString();
      final rawStillImg9 = Uri(
        scheme: 'https',
        host: 'img9.doubanio.com',
        path: '/view/photo/m/public/p999888.webp',
      ).toString();
      final jsonText = jsonEncode({
        'subject_collection_items': [
          {
            'id': '35556666',
            'title': '沙丘测试',
            'year': '2026',
            'pic': {
              'large': rawPosterImg9,
            },
            'photos': [rawStillImg9],
            'rating': {'value': 8.9},
            'card_subtitle': '2026 / 美国 / 科幻',
          },
        ],
      });
      final items = CuratedDiscoveryService.parseDoubanDiscoveryJson(
        jsonText,
        moduleId: 'hd_test',
      );
      expect(items, hasLength(1));
      expect(
        items.first.poster,
        'https://img3.doubanio.com/view/photo/l_ratio_poster/public/p111222.jpg',
      );
      expect(
        CuratedDiscoveryService.backdropFor(items.first),
        'https://img3.doubanio.com/view/photo/l/public/p999888.jpg',
      );
    });

    testWidgets('PosterLoader.isLandscapeHdPoster rejects sub-720p blurry thumbnails and accepts true HD', (tester) async {
      await tester.runAsync(() async {
        final blurry600 = await _makeSolidPng(600, 338);
        final crisp1280 = await _makeSolidPng(1280, 720);
        final portrait = await _makeSolidPng(800, 1200);

        expect(await PosterLoader.isLandscapeHdPoster(blurry600), isFalse);
        expect(await PosterLoader.isLandscapeHdPoster(crisp1280), isTrue);
        expect(await PosterLoader.isLandscapeHdPoster(portrait), isFalse);
      });
    });

    test('TmdbArtworkService prevents low-res SD localized upload from overriding crisp 1080p/4K backdrop', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        if (req.uri.path == '/3/search/multi' || req.uri.path == '/3/search/tv') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'results': [
                {
                  'id': 88001,
                  'media_type': 'tv',
                  'name': '高清测试剧',
                  'first_air_date': '2026-01-01',
                  'poster_path': '/poster_88001.jpg',
                  'backdrop_path': '/default_88001.jpg',
                  'popularity': 90.0,
                },
              ],
            }));
        } else if (req.uri.path == '/3/tv/88001/images') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [
                // Low-res SD Chinese upload (720x405) must NOT beat 1920x1080 studio still!
                {
                  'file_path': '/sd_zh_720.jpg',
                  'iso_639_1': 'zh',
                  'width': 720,
                  'height': 405,
                  'aspect_ratio': 1.778,
                  'vote_average': 9.5,
                  'vote_count': 50,
                },
                // Official 1280x720 textless still
                {
                  'file_path': '/hd_720p_still.jpg',
                  'iso_639_1': null,
                  'width': 1280,
                  'height': 720,
                  'aspect_ratio': 1.778,
                  'vote_average': 9.0,
                  'vote_count': 40,
                },
                // Official 1920x1080 Full HD textless still (winner!)
                {
                  'file_path': '/fhd_1080p_still.jpg',
                  'iso_639_1': null,
                  'width': 1920,
                  'height': 1080,
                  'aspect_ratio': 1.778,
                  'vote_average': 7.5,
                  'vote_count': 10,
                },
              ],
              'logos': const <Object>[],
            }));
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });

      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'https://img-cdn.test',
      );

      final match = await service.resolveArtwork(
        '高清测试剧',
        year: '2026',
        preferTv: true,
        config: cfg,
      );
      expect(match, isNotNull);
      expect(match!.landscapePosterPath, '');
      expect(match.backdropPath, '/fhd_1080p_still.jpg');
      expect(
        match.effectiveLandscapeUrl,
        'https://img-cdn.test/t/p/w1280/fhd_1080p_still.jpg',
      );
    });
  });
}
