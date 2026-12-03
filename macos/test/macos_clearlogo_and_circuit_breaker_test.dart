import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:marco_movie/core/series_scraper.dart';
import 'package:marco_movie/core/stylized_clearlogo_service.dart';
import 'package:marco_movie/core/tmdb_service.dart';

// -----------------------------------------------------------------------------
// Synthetic PNG Test Fixtures (Pure Dart)
// -----------------------------------------------------------------------------

Uint8List _buildRawPngChunk(String type, List<int> data) {
  final crcTable = Uint32List(256);
  for (int n = 0; n < 256; n++) {
    int c = n;
    for (int k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    crcTable[n] = c;
  }

  final typeAndData = Uint8List(4 + data.length);
  for (int i = 0; i < 4; i++) {
    typeAndData[i] = type.codeUnitAt(i);
  }
  typeAndData.setRange(4, 4 + data.length, data);

  int crc = 0xFFFFFFFF;
  for (final b in typeAndData) {
    crc = crcTable[(crc ^ b) & 0xFF] ^ (crc >>> 8);
  }
  crc = (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;

  final out = BytesBuilder(copy: false);
  out.add(<int>[
    (data.length >>> 24) & 0xFF,
    (data.length >>> 16) & 0xFF,
    (data.length >>> 8) & 0xFF,
    data.length & 0xFF,
  ]);
  out.add(typeAndData);
  out.add(<int>[
    (crc >>> 24) & 0xFF,
    (crc >>> 16) & 0xFF,
    (crc >>> 8) & 0xFF,
    crc & 0xFF,
  ]);
  return out.takeBytes();
}

Uint8List _encodeCustomPng({
  required int width,
  required int height,
  required int colorType,
  required Uint8List scanlines,
  List<int>? plte,
  List<int>? trns,
}) {
  final ihdr = <int>[
    (width >>> 24) & 0xFF,
    (width >>> 16) & 0xFF,
    (width >>> 8) & 0xFF,
    width & 0xFF,
    (height >>> 24) & 0xFF,
    (height >>> 16) & 0xFF,
    (height >>> 8) & 0xFF,
    height & 0xFF,
    8, // bitDepth
    colorType,
    0, // compression
    0, // filter
    0, // interlace
  ];
  final out = BytesBuilder(copy: false);
  out.add(const <int>[137, 80, 78, 71, 13, 10, 26, 10]);
  out.add(_buildRawPngChunk('IHDR', ihdr));
  if (plte != null) out.add(_buildRawPngChunk('PLTE', plte));
  if (trns != null) out.add(_buildRawPngChunk('tRNS', trns));
  out.add(_buildRawPngChunk('IDAT', zlib.encode(scanlines)));
  out.add(_buildRawPngChunk('IEND', const <int>[]));
  return out.takeBytes();
}

/// Generates a synthetic transparent RGBA PNG (`w x h`) with an opaque glyph
/// block at `[glyphLeft..glyphRight, glyphTop..glyphBottom]` surrounded by
/// transparent pixels.
Uint8List _makeTransparentRgbaLogoPng({
  int width = 200,
  int height = 80,
  int glyphLeft = 40,
  int glyphTop = 20,
  int glyphRight = 159,
  int glyphBottom = 59,
  int filterType = 0,
}) {
  final rgba = Uint8List(width * height * 4);
  for (int y = glyphTop; y <= glyphBottom; y++) {
    for (int x = glyphLeft; x <= glyphRight; x++) {
      final idx = (y * width + x) * 4;
      rgba[idx] = 240;
      rgba[idx + 1] = 210;
      rgba[idx + 2] = 90;
      rgba[idx + 3] = 255;
    }
  }
  if (filterType == 0) {
    return encodeRgbaToPng(rgba, width, height);
  }
  // Apply PNG Sub (1) or Up (2) filter for decoder filter verification.
  final rowBytes = width * 4;
  final scanlines = Uint8List(height * (1 + rowBytes));
  for (int y = 0; y < height; y++) {
    final dst = y * (1 + rowBytes);
    scanlines[dst] = filterType;
    for (int x = 0; x < rowBytes; x++) {
      final cur = rgba[y * rowBytes + x];
      if (filterType == 1) {
        final left = x >= 4 ? rgba[y * rowBytes + x - 4] : 0;
        scanlines[dst + 1 + x] = (cur - left) & 0xFF;
      } else if (filterType == 2) {
        final up = y > 0 ? rgba[(y - 1) * rowBytes + x] : 0;
        scanlines[dst + 1 + x] = (cur - up) & 0xFF;
      } else {
        scanlines[dst + 1 + x] = cur;
      }
    }
  }
  return _encodeCustomPng(
    width: width,
    height: height,
    colorType: 6,
    scanlines: scanlines,
  );
}

/// Generates an opaque RGBA PNG (solid rectangle banner with alpha=255 at all
/// corners) that MUST be rejected by `verifyAndTrimClearLogoPng`.
Uint8List _makeOpaqueBannerRgbaPng({int width = 160, int height = 60}) {
  final rgba = Uint8List(width * height * 4);
  for (int i = 0; i < width * height; i++) {
    rgba[i * 4] = 30;
    rgba[i * 4 + 1] = 60;
    rgba[i * 4 + 2] = 120;
    rgba[i * 4 + 3] = 255;
  }
  return encodeRgbaToPng(rgba, width, height);
}

/// Generates an opaque ColorType 2 (RGB without alpha/tRNS) PNG.
Uint8List _makeOpaqueRgbPng({int width = 120, int height = 40}) {
  final rowBytes = width * 3;
  final scanlines = Uint8List(height * (1 + rowBytes));
  for (int y = 0; y < height; y++) {
    final dst = y * (1 + rowBytes);
    scanlines[dst] = 0;
    for (int x = 0; x < rowBytes; x++) {
      scanlines[dst + 1 + x] = 180;
    }
  }
  return _encodeCustomPng(
    width: width,
    height: height,
    colorType: 2,
    scanlines: scanlines,
  );
}

/// Generates an Indexed Palette PNG (ColorType 3) with optional `tRNS` table.
Uint8List _makeIndexedLogoPng({
  int width = 140,
  int height = 60,
  required bool includeTrns,
}) {
  // Palette index 0 = transparent background, index 1 = gold glyph.
  const plte = <int>[0, 0, 0, 255, 220, 80];
  final scanlines = Uint8List(height * (1 + width));
  for (int y = 0; y < height; y++) {
    final dst = y * (1 + width);
    scanlines[dst] = 0;
    for (int x = 0; x < width; x++) {
      final inGlyph = x >= 25 && x <= 114 && y >= 15 && y <= 44;
      scanlines[dst + 1 + x] = inGlyph ? 1 : 0;
    }
  }
  return _encodeCustomPng(
    width: width,
    height: height,
    colorType: 3,
    scanlines: scanlines,
    plte: plte,
    trns: includeTrns ? const <int>[0, 255] : null,
  );
}

/// Generates a Grayscale + Alpha PNG (ColorType 4).
Uint8List _makeGrayAlphaLogoPng({int width = 120, int height = 50}) {
  final rowBytes = width * 2;
  final scanlines = Uint8List(height * (1 + rowBytes));
  for (int y = 0; y < height; y++) {
    final dst = y * (1 + rowBytes);
    scanlines[dst] = 0;
    for (int x = 0; x < width; x++) {
      final inGlyph = x >= 20 && x <= 99 && y >= 12 && y <= 37;
      scanlines[dst + 1 + x * 2] = 250;
      scanlines[dst + 1 + x * 2 + 1] = inGlyph ? 255 : 0;
    }
  }
  return _encodeCustomPng(
    width: width,
    height: height,
    colorType: 4,
    scanlines: scanlines,
  );
}

/// Test HTTP client that redirects specified hosts to local loopback servers
/// while keeping the original URI host visible to `TmdbArtworkService`'s
/// direct-host circuit breaker logic (`api.themoviedb.org`, `image.tmdb.org`,
/// `m.douban.com`, `cn.bing.com`, etc.).
class _LoopbackHostForwardingClient extends http.BaseClient {
  final Map<String, int> hostToLoopbackPort;
  final http.Client _inner = http.Client();

  _LoopbackHostForwardingClient(this.hostToLoopbackPort);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final host = request.url.host.toLowerCase();
    final port = hostToLoopbackPort[host];
    if (port == null) {
      if (host == '127.0.0.1' || host == 'localhost' || host == '::1') {
        return _inner.send(request);
      }
      return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
    }
    final redirectedUri = request.url.replace(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
    );
    final forwarded = http.Request(request.method, redirectedUri)
      ..headers.addAll(request.headers)
      ..headers['x-original-host'] = request.url.host;
    return _inner.send(forwarded);
  }

  @override
  void close() {
    _inner.close();
  }
}

void main() {
  setUp(() {
    TmdbArtworkService.resetHostCircuitBreakersForTesting();
  });

  tearDown(() async {
    TmdbArtworkService.resetHostCircuitBreakersForTesting();
    TmdbArtworkService.currentConfig = const TmdbConfig();
    await TmdbArtworkService.instance.clearCache();
  });

  // ===========================================================================
  // 1. Pure-Dart PNG Verifier & Auto-Trimmer (`verifyAndTrimClearLogoPng`)
  // ===========================================================================
  group('verifyAndTrimClearLogoPng (Pure-Dart PNG verifier & auto-trimmer)',
      () {
    test('accepts transparent RGBA PNG, auto-trims padding + 2px margin, and re-encodes valid PNG',
        () async {
      // Glyph is [40..159] (120px wide) x [20..59] (40px tall) inside 200x80.
      // Expected trimmed bbox with 2px pad: [38..161] (124px) x [18..61] (44px).
      final rawPng = _makeTransparentRgbaLogoPng(
        width: 200,
        height: 80,
        glyphLeft: 40,
        glyphTop: 20,
        glyphRight: 159,
        glyphBottom: 59,
      );

      final verified = await Isolate.run(
        () => verifyAndTrimClearLogoPng(rawPng),
      );
      expect(verified, isNotNull);
      expect(verified!.originalWidth, 200);
      expect(verified.originalHeight, 80);
      expect(verified.width, 124);
      expect(verified.height, 44);
      expect(verified.aspectRatio, closeTo(124 / 44, 0.001));
      expect(verified.transparentRatio, closeTo(0.7, 0.01));
      expect(verified.visibleRatio, closeTo(0.3, 0.01));
      expect(verified.pngBytes.take(8), <int>[137, 80, 78, 71, 13, 10, 26, 10]);

      // Verify Sub (filter=1) and Up (filter=2) encoded PNGs decode identically.
      final subPng = _makeTransparentRgbaLogoPng(filterType: 1);
      final upPng = _makeTransparentRgbaLogoPng(filterType: 2);
      final subRes = verifyAndTrimClearLogoPng(subPng);
      final upRes = verifyAndTrimClearLogoPng(upPng);
      expect(subRes, isNotNull);
      expect(subRes!.width, 124);
      expect(subRes.height, 44);
      expect(upRes, isNotNull);
      expect(upRes!.width, 124);
      expect(upRes.height, 44);
    });

    test('accepts Indexed Palette PNG (colorType 3) with tRNS and Grayscale+Alpha (colorType 4)',
        () {
      final indexedWithTrns = _makeIndexedLogoPng(includeTrns: true);
      final indexedRes = verifyAndTrimClearLogoPng(indexedWithTrns);
      expect(indexedRes, isNotNull);
      // Glyph [25..114] (90px) x [15..44] (30px) + 2px pad => 94 x 34.
      expect(indexedRes!.width, 94);
      expect(indexedRes.height, 34);
      expect(indexedRes.aspectRatio, closeTo(94 / 34, 0.001));

      // Indexed without tRNS is fully opaque -> rejected.
      final indexedOpaque = _makeIndexedLogoPng(includeTrns: false);
      expect(verifyAndTrimClearLogoPng(indexedOpaque), isNull);

      // Grayscale + Alpha (colorType 4) -> accepted & trimmed.
      final grayAlpha = _makeGrayAlphaLogoPng();
      final grayRes = verifyAndTrimClearLogoPng(grayAlpha);
      expect(grayRes, isNotNull);
      expect(grayRes!.width, 84);
      expect(grayRes.height, 30);
    });

    test('rejects opaque solid-rectangle PNG, opaque RGB colorType 2, empty PNG, and malformed bytes',
        () {
      // Solid opaque RGBA banner (4 opaque corners).
      expect(verifyAndTrimClearLogoPng(_makeOpaqueBannerRgbaPng()), isNull);

      // Opaque RGB PNG (colorType 2 without tRNS).
      expect(verifyAndTrimClearLogoPng(_makeOpaqueRgbPng()), isNull);

      // Completely transparent empty RGBA PNG.
      final emptyRgba = Uint8List(120 * 40 * 4);
      final emptyPng = encodeRgbaToPng(emptyRgba, 120, 40);
      expect(verifyAndTrimClearLogoPng(emptyPng), isNull);

      // Too small (< 40x16).
      final tinyRgba = Uint8List(24 * 12 * 4);
      final tinyPng = encodeRgbaToPng(tinyRgba, 24, 12);
      expect(verifyAndTrimClearLogoPng(tinyPng), isNull);

      // Malformed / non-PNG bytes.
      expect(
        verifyAndTrimClearLogoPng(Uint8List.fromList(utf8.encode('<html>not a png</html>'))),
        isNull,
      );
      expect(verifyAndTrimClearLogoPng(Uint8List(0)), isNull);
    });
  });

  // ===========================================================================
  // 2. TMDB 1.8s Circuit Breaker + Textless w1280 Backdrop + w500 Logo Ranking
  // ===========================================================================
  group('TMDB 1.8s host circuit breaker & textless w1280 / ClearLogo w500 ranking',
      () {
    test('hanging direct TMDB server (>1.8s) trips 15-min breaker; next call fails fast in <50ms and yields to China Direct',
        () async {
      final hangingServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final chinaServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await hangingServer.close(force: true);
        await chinaServer.close(force: true);
      });

      var tmdbHits = 0;
      hangingServer.listen((req) async {
        tmdbHits++;
        // Intentionally hang longer than 1.8s directHostFastTimeout.
        await Future<void>.delayed(const Duration(seconds: 4));
        try {
          req.response.statusCode = HttpStatus.gatewayTimeout;
          await req.response.close();
        } catch (_) {}
      });

      final bingLogoPng = _makeTransparentRgbaLogoPng(
        width: 180,
        height: 70,
        glyphLeft: 30,
        glyphTop: 15,
        glyphRight: 149,
        glyphBottom: 54,
      );
      final chinaBase = 'http://127.0.0.1:${chinaServer.port}';

      chinaServer.listen((req) async {
        final path = req.uri.path;
        if (path == '/rexxar/api/v2/search/weixin') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'subjects': {
                'items': [
                  {
                    'target_type': 'tv',
                    'target': {
                      'id': '35567787',
                      'title': '三体',
                      'year': '2023',
                      'card_subtitle': '2023 / 中国大陆 / 科幻',
                    },
                  },
                ],
              },
            }));
        } else if (path == '/rexxar/api/v2/tv/35567787/photos') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'photos': [
                {
                  'image': {
                    'large': {
                      'url': 'https://img3.doubanio.com/view/photo/l/public/p999001.jpg',
                      'width': 1920,
                      'height': 1080,
                    },
                  },
                },
              ],
            }));
        } else if (path == '/images/async') {
          final logoUrl = '$chinaBase/assets/santi_logo.png';
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.html
            ..write(
              '<a m="{&quot;murl&quot;:&quot;$logoUrl&quot;,&quot;t&quot;:&quot;三体 电视剧 2023 透明片名&quot;,&quot;desc&quot;:&quot;三体 官方剧集 clearlogo&quot;}"></a>',
            );
        } else if (path == '/assets/santi_logo.png') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType('image', 'png')
            ..add(bingLogoPng);
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });

      var fakeNow = DateTime.utc(2026, 7, 1, 10, 0, 0);
      final client = _LoopbackHostForwardingClient(<String, int>{
        'api.themoviedb.org': hangingServer.port,
        'm.douban.com': chinaServer.port,
        'cn.bing.com': chinaServer.port,
      });
      addTearDown(client.close);

      final tmdb = TmdbArtworkService(
        httpClient: client,
        requestTimeout: const Duration(seconds: 5), // Must clamp to 1.8s for direct host!
        now: () => fakeNow,
      );
      addTearDown(tmdb.dispose);

      final heroService = StylizedClearLogoService(
        httpClient: client,
        tmdbService: tmdb,
        now: () => fakeNow,
      );
      addTearDown(heroService.dispose);

      const directTmdbCfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'https://api.themoviedb.org',
        imageBaseUrl: 'https://image.tmdb.org',
      );

      expect(TmdbArtworkService.isDirectTmdbHost('api.themoviedb.org'), isTrue);
      expect(TmdbArtworkService.isDirectTmdbHost('image.tmdb.org'), isTrue);
      expect(TmdbArtworkService.isDirectTmdbHost('127.0.0.1'), isFalse);
      expect(tmdb.isHostCircuitOpen('api.themoviedb.org'), isFalse);

      // Call 1: Direct TMDB hangs -> clamped to 1.8s, trips 15-min breaker,
      // while China Direct channel succeeds with Douban still + Bing PNG!
      final sw1 = Stopwatch()..start();
      final res1 = await heroService.resolveHeroArtwork(
        title: '三体',
        year: '2023',
        preferTv: true,
        tmdbConfig: directTmdbCfg,
      );
      sw1.stop();

      expect(res1, isNotNull);
      expect(res1!.backdropSource, 'douban');
      expect(
        res1.cleanBackdropUrl,
        'https://img3.doubanio.com/view/photo/l/public/p999001.jpg',
      );
      expect(res1.logoSource, 'bing_png');
      expect(res1.hasClearLogo, isTrue);
      expect(res1.clearLogoWidth, 124); // [30..149] + 2px pad = 124
      expect(res1.clearLogoHeight, 44); // [15..54] + 2px pad = 44
      expect(sw1.elapsedMilliseconds, greaterThanOrEqualTo(1700));
      expect(sw1.elapsedMilliseconds, lessThan(4500));
      expect(tmdbHits, 1);
      expect(tmdb.isHostCircuitOpen('api.themoviedb.org'), isTrue);
      expect(
        tmdb.hostCircuitResetAt('api.themoviedb.org'),
        fakeNow.add(TmdbArtworkService.hostCircuitBreakerCooldown),
      );

      // Call 2 (direct TMDB lookup): circuit is OPEN -> fails fast in <150ms, 0 extra hits!
      final sw2 = Stopwatch()..start();
      final fastNull = await tmdb.fetchCleanBackdropAndLogo(
        title: '三体',
        year: '2023',
        preferTv: true,
        config: directTmdbCfg,
      );
      sw2.stop();
      expect(fastNull, isNull);
      expect(sw2.elapsedMilliseconds, lessThan(150));
      expect(tmdbHits, 1);

      // Call 3 (StylizedClearLogoService with a fresh title): skips TMDB in 0ms
      // and finishes via China Direct well below the 1.8s TMDB timeout!
      final sw3 = Stopwatch()..start();
      final res2 = await heroService.resolveHeroArtwork(
        title: '三体',
        year: '2024',
        preferTv: true,
        tmdbConfig: directTmdbCfg,
      );
      sw3.stop();
      expect(res2, isNotNull);
      expect(res2!.backdropSource, 'douban');
      expect(res2.logoSource, 'bing_png');
      expect(sw3.elapsedMilliseconds, lessThan(1200));
      expect(tmdbHits, 1);

      // Advancing past 15-minute cooldown closes the circuit breaker automatically.
      fakeNow = fakeNow.add(const Duration(minutes: 16));
      expect(tmdb.isHostCircuitOpen('api.themoviedb.org'), isFalse);
      expect(tmdb.hostCircuitResetAt('api.themoviedb.org'), isNull);
    });

    test('/3/tv/{id}/images prioritizes iso_639_1 == null textless backdrop (w1280, never /original) and zh-CN > zh-TW > zh > en > ja PNG logos (w500, skipping .svg)',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final requestedPaths = <String>[];
      server.listen((req) async {
        requestedPaths.add('${req.uri.path}?${req.uri.query}');
        if (req.uri.path == '/3/search/multi') {
          final q = req.uri.queryParameters['query'] ?? '';
          final id = switch (q) {
            '庆余年' => 91834,
            '繁花' => 91835,
            '进击的巨人' => 91836,
            _ => 91837,
          };
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'results': [
                {
                  'id': id,
                  'media_type': 'tv',
                  'name': q,
                  'first_air_date': '2024-01-01',
                  'poster_path': '/poster_$id.jpg',
                  'backdrop_path': '/search_fallback_$id.jpg',
                  'popularity': 100.0,
                },
              ],
            }));
        } else if (req.uri.path == '/3/tv/91834/images') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [
                // Localized backdrop with higher votes MUST lose to iso_639_1 == null!
                {
                  'file_path': '/localized_with_text.jpg',
                  'iso_639_1': 'zh',
                  'aspect_ratio': 1.778,
                  'width': 3840,
                  'height': 2160,
                  'vote_average': 9.9,
                  'vote_count': 999,
                },
                // Sub-800px textless MUST be rejected!
                {
                  'file_path': '/too_small_textless.jpg',
                  'iso_639_1': null,
                  'aspect_ratio': 1.778,
                  'width': 640,
                  'height': 360,
                  'vote_average': 10.0,
                  'vote_count': 500,
                },
                // 4:3 textless (<1.35) MUST be rejected!
                {
                  'file_path': '/narrow_textless.jpg',
                  'iso_639_1': null,
                  'aspect_ratio': 1.33,
                  'width': 1200,
                  'height': 900,
                  'vote_average': 10.0,
                  'vote_count': 500,
                },
                // Valid textless 1000px loses to HD (>=1280) textless.
                {
                  'file_path': '/textless_1000.jpg',
                  'iso_639_1': null,
                  'aspect_ratio': 1.778,
                  'width': 1000,
                  'height': 562,
                  'vote_average': 9.8,
                  'vote_count': 200,
                },
                // Winner: HD textless backdrop (`iso_639_1 == null`, >=1280px).
                {
                  'file_path': '/clean_textless_hd.jpg',
                  'iso_639_1': null,
                  'aspect_ratio': 1.778,
                  'width': 1920,
                  'height': 1080,
                  'vote_average': 8.6,
                  'vote_count': 40,
                },
              ],
              'logos': [
                // SVG with zh-CN MUST be rejected!
                {
                  'file_path': '/logo_zh_cn.svg',
                  'iso_639_1': 'zh',
                  'iso_3166_1': 'CN',
                  'width': 2000,
                  'vote_average': 10.0,
                  'vote_count': 999,
                },
                // English logo with higher votes MUST lose to zh-CN PNG!
                {
                  'file_path': '/logo_en.png',
                  'iso_639_1': 'en',
                  'width': 1200,
                  'vote_average': 9.8,
                  'vote_count': 500,
                },
                // zh-TW PNG MUST lose to zh-CN PNG!
                {
                  'file_path': '/logo_zh_tw.png',
                  'iso_639_1': 'zh',
                  'iso_3166_1': 'TW',
                  'width': 1100,
                  'vote_average': 9.5,
                  'vote_count': 300,
                },
                // Winner: zh-CN PNG!
                {
                  'file_path': '/logo_zh_cn.png',
                  'iso_639_1': 'zh',
                  'iso_3166_1': 'CN',
                  'width': 800,
                  'vote_average': 8.2,
                  'vote_count': 25,
                },
              ],
            }));
        } else if (req.uri.path == '/3/tv/91835/images') {
          // Only zh-TW, en, ja logos -> zh-TW must beat generic zh / en / ja!
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [],
              'logos': [
                {'file_path': '/ja.png', 'iso_639_1': 'ja', 'vote_average': 9.9, 'vote_count': 90, 'width': 900},
                {'file_path': '/en.png', 'iso_639_1': 'en', 'vote_average': 9.8, 'vote_count': 80, 'width': 900},
                {'file_path': '/zh_generic.png', 'iso_639_1': 'zh', 'vote_average': 9.7, 'vote_count': 70, 'width': 900},
                {'file_path': '/zh_tw.png', 'iso_639_1': 'zh-TW', 'vote_average': 7.5, 'vote_count': 10, 'width': 600},
              ],
            }));
        } else if (req.uri.path == '/3/tv/91836/images') {
          // Only en and ja logos -> en must beat ja!
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [],
              'logos': [
                {'file_path': '/ja.png', 'iso_639_1': 'ja', 'vote_average': 9.9, 'vote_count': 90, 'width': 900},
                {'file_path': '/en.png', 'iso_639_1': 'en', 'vote_average': 7.0, 'vote_count': 5, 'width': 500},
              ],
            }));
        } else {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [],
              'logos': [
                {'file_path': '/null_lang.png', 'iso_639_1': null, 'vote_average': 9.0, 'vote_count': 50, 'width': 800},
                {'file_path': '/ja.png', 'iso_639_1': 'ja', 'vote_average': 6.0, 'vote_count': 3, 'width': 400},
              ],
            }));
        }
        await req.response.close();
      });

      final service = TmdbArtworkService();
      addTearDown(service.dispose);
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        imageBaseUrl: 'https://img-mirror.test',
      );

      final resCn = await service.fetchCleanBackdropAndLogo(
        title: '庆余年',
        preferTv: true,
        config: cfg,
      );
      expect(resCn, isNotNull);
      expect(resCn!.tmdbId, 91834);
      expect(resCn.isStrictlyTextless, isTrue);
      expect(
        resCn.cleanBackdropUrl,
        'https://img-mirror.test/t/p/w1280/clean_textless_hd.jpg',
      );
      expect(resCn.cleanBackdropUrl, isNot(contains('/original')));
      expect(
        resCn.clearLogoUrl,
        'https://img-mirror.test/t/p/w500/logo_zh_cn.png',
      );
      expect(resCn.clearLogoLanguage, 'zh-CN');
      expect(
        requestedPaths.any(
          (p) => p.contains('/3/tv/91834/images?include_image_language=null%2Czh%2Cen'),
        ),
        isTrue,
      );

      final resTw = await service.fetchCleanBackdropAndLogo(
        title: '繁花',
        preferTv: true,
        config: cfg,
      );
      expect(resTw!.clearLogoUrl, 'https://img-mirror.test/t/p/w500/zh_tw.png');
      expect(resTw.clearLogoLanguage, 'zh-TW');
      // Fallback to search backdrop_path when images.backdrops is empty (still w1280!).
      expect(
        resTw.cleanBackdropUrl,
        'https://img-mirror.test/t/p/w1280/search_fallback_91835.jpg',
      );
      expect(resTw.isStrictlyTextless, isFalse);

      final resEn = await service.fetchCleanBackdropAndLogo(
        title: '进击的巨人',
        preferTv: true,
        config: cfg,
      );
      expect(resEn!.clearLogoUrl, 'https://img-mirror.test/t/p/w500/en.png');
      expect(resEn.clearLogoLanguage, 'en');

      final resJa = await service.fetchCleanBackdropAndLogo(
        title: '千与千寻',
        preferTv: false,
        config: cfg,
      );
      expect(resJa!.clearLogoUrl, 'https://img-mirror.test/t/p/w500/ja.png');
      expect(resJa.clearLogoLanguage, 'ja');
    });
  });

  // ===========================================================================
  // 3. SeriesScraper.fetchDoubanCleanBackdrop (Whitelisted Douban Stills)
  // ===========================================================================
  group('SeriesScraper.fetchDoubanCleanBackdrop', () {
    test('selects cleanest horizontal widescreen still and normalizes img9 -> img3',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final rawImg9Still = Uri(
        scheme: 'https',
        host: 'img9.doubanio.com',
        path: '/view/photo/l/public/p2888111.webp',
      ).toString();

      server.listen((req) async {
        if (req.uri.path == '/rexxar/api/v2/search/weixin') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'subjects': {
                'items': [
                  {
                    'target_type': 'tv',
                    'target': {
                      'id': '30001234',
                      'title': '漫长的季节',
                      'year': '2023',
                      'card_subtitle': '2023 / 中国大陆 / 悬疑',
                    },
                  },
                ],
              },
            }));
        } else if (req.uri.path == '/rexxar/api/v2/tv/30001234/photos') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'photos': [
                // Vertical poster -> MUST reject.
                {
                  'image': {
                    'large': {
                      'url': 'https://img1.doubanio.com/view/photo/l/public/p111.jpg',
                      'width': 1000,
                      'height': 1500,
                    },
                  },
                },
                // Sub-1000px horizontal -> loses to >=1000px.
                {
                  'image': {
                    'large': {
                      'url': 'https://img2.doubanio.com/view/photo/l/public/p222.jpg',
                      'width': 800,
                      'height': 450,
                    },
                  },
                },
                // Winner: 1920x1080 on img9 .webp -> normalized to img3 .jpg!
                {
                  'image': {
                    'large': {
                      'url': rawImg9Still,
                      'width': 1920,
                      'height': 1080,
                    },
                  },
                },
              ],
            }));
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });

      final hit = await SeriesScraper.fetchDoubanCleanBackdrop(
        '漫长的季节 [4K HDR]',
        year: '2023',
        preferTv: true,
        baseUrlOverride: 'http://127.0.0.1:${server.port}',
      );
      expect(hit, isNotNull);
      expect(hit!.doubanId, '30001234');
      expect(
        hit.url,
        'https://img3.doubanio.com/view/photo/l/public/p2888111.jpg',
      );
      expect(hit.headers['Referer'], 'https://m.douban.com/');

      // Under FLUTTER_TEST without injected client/override, returns null cleanly.
      final skipped = await SeriesScraper.fetchDoubanCleanBackdrop('漫长的季节');
      expect(skipped, isNull);
    });
  });

  // ===========================================================================
  // 4. Dual-Channel Racing, 0ms Shared Cache, Disk Persistence & Neighbor Prefetch
  // ===========================================================================
  group('Dual-channel racing, 0ms shared LRU, disk cache, Fanart & neighbor prefetch',
      () {
    late HttpServer server;
    late Directory tempDir;
    var assetFetchCount = 0;
    final fetchedTitles = <String>[];

    setUp(() async {
      assetFetchCount = 0;
      fetchedTitles.clear();
      tempDir = await Directory.systemTemp.createTemp('marco_clearlogo_test_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

      final opaqueFakePng = _makeOpaqueBannerRgbaPng();
      final validTransparentPng = _makeTransparentRgbaLogoPng(
        width: 220,
        height: 90,
        glyphLeft: 35,
        glyphTop: 20,
        glyphRight: 184,
        glyphBottom: 69,
      );

      server.listen((req) async {
        final path = req.uri.path;
        if (path == '/opaque_banner.png') {
          assetFetchCount++;
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType('image', 'png')
            ..add(opaqueFakePng);
        } else if (path.startsWith('/valid_logo')) {
          assetFetchCount++;
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType('image', 'png')
            ..add(validTransparentPng);
        } else if (path == '/3/search/multi') {
          final q = req.uri.queryParameters['query'] ?? '';
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'results': [
                {
                  'id': 55001,
                  'media_type': 'movie',
                  'title': q,
                  'release_date': '2023-01-22',
                  'poster_path': '/poster_55001.jpg',
                  'backdrop_path': '/bg_55001.jpg',
                },
              ],
            }));
        } else if (path == '/3/movie/55001/images') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [
                {
                  'file_path': '/tmdb_textless_55001.jpg',
                  'iso_639_1': null,
                  'aspect_ratio': 1.778,
                  'width': 1920,
                  'height': 1080,
                  'vote_average': 8.9,
                  'vote_count': 60,
                },
              ],
              'logos': [], // Force optional Fanart loopback channel to supply logo.
            }));
        } else if (path == '/v3/movies/55001') {
          final base = 'http://127.0.0.1:${server.port}';
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'hdmovielogo': [
                {
                  'url': '$base/valid_logo_fanart.png',
                  'lang': 'zh',
                  'likes': '42',
                },
              ],
            }));
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('races backdrop + rejects opaque PNG + accepts transparent PNG + persists disk cache across restarts + 0ms peekCached',
        () async {
      final base = 'http://127.0.0.1:${server.port}';
      var providerCalls = 0;

      final service = StylizedClearLogoService(
        cacheDirectory: tempDir,
        chinaBackdropProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async {
          providerCalls++;
          return (
            url: 'https://img3.doubanio.com/view/photo/l/public/p_hero_still.jpg',
            headers: const <String, String>{'Referer': 'https://m.douban.com/'},
            source: 'douban',
            isTextless: true,
          );
        },
        chinaLogoProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async {
          return <ChinaLogoCandidate>[
            // First candidate is an opaque solid banner -> MUST be rejected!
            (
              url: '$base/opaque_banner.png',
              headers: const <String, String>{},
              source: 'bing_png',
            ),
            // Second candidate is genuinely transparent -> MUST win & auto-trim!
            (
              url: '$base/valid_logo_1.png',
              headers: const <String, String>{},
              source: 'bing_png',
            ),
          ];
        },
      );
      addTearDown(service.dispose);

      // Private item skips all network requests immediately.
      final privateRes = await service.resolveHeroArtwork(
        title: '私密片源',
        isPrivate: true,
      );
      expect(privateRes, isNull);
      expect(providerCalls, 0);

      // 4 concurrent Home + Detail requests coalesce into ONE single race!
      final partials = <StylizedHeroArtwork>[];
      final initialRevision = service.revision.value;
      final concurrent = await Future.wait(
        List<Future<StylizedHeroArtwork?>>.generate(
          4,
          (i) => service.resolveHeroArtwork(
            title: '流浪地球2 [4K HDR]',
            year: '2023',
            preferTv: false,
            onPartialUpdate: i == 0 ? partials.add : null,
          ),
        ),
      );

      expect(providerCalls, 1);
      expect(partials, isNotEmpty);
      expect(service.revision.value, greaterThan(initialRevision));

      final hero = concurrent.first;
      expect(hero, isNotNull);
      for (final other in concurrent) {
        expect(other!.cacheKey, hero!.cacheKey);
        expect(other.cleanBackdropUrl, hero.cleanBackdropUrl);
      }

      expect(hero!.isComplete, isTrue);
      expect(hero.backdropSource, 'douban');
      expect(hero.logoSource, 'bing_png');
      // Glyph [35..184] (150px) x [20..69] (50px) + 2px pad => 154 x 54.
      expect(hero.clearLogoWidth, 154);
      expect(hero.clearLogoHeight, 54);
      expect(hero.clearLogoAspectRatio, closeTo(154 / 54, 0.001));
      expect(hero.clearLogoPngBytes, isNotNull);
      expect(hero.clearLogoDiskPath, isNotEmpty);
      expect(File(hero.clearLogoDiskPath).existsSync(), isTrue);

      // 0ms synchronous memory LRU peek (Home -> Detail sharing).
      final swPeek = Stopwatch()..start();
      final peeked = service.peekCached(title: '流浪地球2', year: '2023');
      swPeek.stop();
      expect(peeked, isNotNull);
      expect(peeked!.cleanBackdropUrl, hero.cleanBackdropUrl);
      expect(peeked.clearLogoPngBytes, isNotNull);
      expect(swPeek.elapsedMilliseconds, lessThan(50));

      // Fresh service instance reloads from persistent disk cache with 0 HTTP hits!
      final fetchCountBeforeRestart = assetFetchCount;
      var restartedProviderCalls = 0;
      final service2 = StylizedClearLogoService(
        cacheDirectory: tempDir,
        chinaBackdropProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async {
          restartedProviderCalls++;
          return null;
        },
        chinaLogoProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async {
          restartedProviderCalls++;
          return const <ChinaLogoCandidate>[];
        },
      );
      addTearDown(service2.dispose);

      final diskReloaded = await service2.resolveHeroArtwork(
        title: '流浪地球2',
        year: '2023',
      );
      expect(diskReloaded, isNotNull);
      expect(diskReloaded!.isComplete, isTrue);
      expect(diskReloaded.cleanBackdropUrl, hero.cleanBackdropUrl);
      expect(diskReloaded.clearLogoWidth, 154);
      expect(diskReloaded.clearLogoHeight, 54);
      expect(diskReloaded.clearLogoPngBytes, isNotNull);
      expect(restartedProviderCalls, 0);
      expect(assetFetchCount, fetchCountBeforeRestart);
      // Disk hit automatically warms memory LRU for subsequent 0ms peeks!
      expect(service2.peekCached(title: '流浪地球2', year: '2023'), isNotNull);
    });

    test('optional caller-configured Fanart loopback channel resolves hdmovielogo cleanly',
        () async {
      final base = 'http://127.0.0.1:${server.port}';
      final tmdb = TmdbArtworkService();
      addTearDown(tmdb.dispose);
      final service = StylizedClearLogoService(
        tmdbService: tmdb,
        cacheDirectory: tempDir,
        fanartApiBaseUrl: base,
        fanartApiKey: 'test_fanart_key',
        chinaBackdropProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async =>
            null,
        chinaLogoProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async =>
            const <ChinaLogoCandidate>[],
      );
      addTearDown(service.dispose);

      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: base,
        imageBaseUrl: base,
      );
      final res = await service.resolveHeroArtwork(
        title: '流浪地球2',
        year: '2023',
        preferTv: false,
        tmdbConfig: cfg,
      );
      expect(res, isNotNull);
      expect(res!.backdropSource, 'tmdb_mirror');
      expect(res.backdropIsTextless, isTrue);
      expect(res.cleanBackdropUrl, '$base/t/p/w1280/tmdb_textless_55001.jpg');
      expect(res.logoSource, 'fanart');
      expect(res.clearLogoWidth, 154);
      expect(res.clearLogoHeight, 54);
    });

    test('prefetchNeighbors(items, 0) warms indices 1 and 2 with bounded concurrency 2',
        () async {
      final base = 'http://127.0.0.1:${server.port}';
      var activeWorkers = 0;
      var maxConcurrent = 0;

      final service = StylizedClearLogoService(
        cacheDirectory: tempDir,
        chinaBackdropProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async {
          fetchedTitles.add(title);
          activeWorkers++;
          if (activeWorkers > maxConcurrent) maxConcurrent = activeWorkers;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          activeWorkers--;
          return (
            url: 'https://img3.doubanio.com/view/photo/l/public/$title.jpg',
            headers: const <String, String>{},
            source: 'douban',
            isTextless: true,
          );
        },
        chinaLogoProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async {
          return <ChinaLogoCandidate>[
            (
              url: '$base/valid_logo_$title.png',
              headers: const <String, String>{},
              source: 'bing_png',
            ),
          ];
        },
      );
      addTearDown(service.dispose);

      const items = <({String title, String year, bool preferTv})>[
        (title: '电影零', year: '2024', preferTv: false),
        (title: '电影一', year: '2024', preferTv: false),
        (title: '电影二', year: '2024', preferTv: true),
        (title: '电影三', year: '2024', preferTv: false),
      ];

      service.prefetchNeighbors(items, 0);
      await service.drainPrefetchesForTesting();

      expect(maxConcurrent, lessThanOrEqualTo(2));
      expect(fetchedTitles, containsAll(<String>['电影一', '电影二']));
      expect(fetchedTitles, isNot(contains('电影零')));
      expect(fetchedTitles, isNot(contains('电影三')));

      // Neighbors 1 & 2 are now immediately available via 0ms peekCached!
      expect(service.peekCached(title: '电影一', year: '2024')?.isComplete, isTrue);
      expect(service.peekCached(title: '电影二', year: '2024')?.isComplete, isTrue);
      expect(service.peekCached(title: '电影三', year: '2024'), isNull);
    });

    test('v0.7.1 ClearLogo accuracy guards reject short ambiguous titles (DB), Wikipedia globe / 1:1 icons, and unrelated TMDB results, while Official TMDB overrides Bing',
        () async {
      // 1. Short / ambiguous titles are never sent to fuzzy Bing image search.
      expect(StylizedClearLogoService.isBingEligibleTitle('DB'), isFalse);
      expect(StylizedClearLogoService.isBingEligibleTitle('Up'), isFalse);
      expect(StylizedClearLogoService.isBingEligibleTitle('AI'), isFalse);
      expect(StylizedClearLogoService.isBingEligibleTitle('爱'), isFalse);
      expect(StylizedClearLogoService.isBingEligibleTitle('2026'), isFalse);
      expect(StylizedClearLogoService.isBingEligibleTitle('可能的爱'), isTrue);
      expect(StylizedClearLogoService.isBingEligibleTitle('三体'), isTrue);
      expect(StylizedClearLogoService.isBingEligibleTitle('Dune'), isTrue);

      // 2. Bing parser rejects Wikipedia/Wikimedia globe & non-movie cards, accepts verified movie wordmark card.
      final wikiImg = Uri(
        scheme: 'https',
        host: 'upload.wikimedia.org',
        path: '/wikipedia/commons/8/80/Wikipedia-logo-v2.svg.png',
      ).toString();
      final goodImg = Uri(
        scheme: 'https',
        host: 'img3.doubanio.com',
        path: '/assets/possible_love_clearlogo.png',
      ).toString();
      final wikiPage = Uri(
        scheme: 'https',
        host: 'zh.wikipedia.org',
        path: '/wiki/DB',
      ).toString();
      final moviePage = Uri(
        scheme: 'https',
        host: 'img3.doubanio.com',
        path: '/subject/10001',
      ).toString();
      final bingHtml = '''
        <a m="{&quot;murl&quot;:&quot;$wikiImg&quot;,&quot;purl&quot;:&quot;$wikiPage&quot;,&quot;t&quot;:&quot;DB - 维基百科&quot;,&quot;desc&quot;:&quot;Wikipedia globe&quot;}"></a>
        <a m="{&quot;murl&quot;:&quot;$goodImg&quot;,&quot;purl&quot;:&quot;$moviePage&quot;,&quot;t&quot;:&quot;可能的爱 电影 2026 透明片名&quot;,&quot;desc&quot;:&quot;官方电影海报 clearlogo&quot;}"></a>
      ''';
      expect(
        StylizedClearLogoService.extractBingPngCandidates(
          bingHtml,
          targetTitle: 'DB',
          year: '2026',
        ),
        isEmpty,
      );
      final validCands = StylizedClearLogoService.extractBingPngCandidates(
        bingHtml,
        targetTitle: '可能的爱',
        year: '2026',
      );
      expect(validCands, <String>[goodImg]);

      // 3. Bing strict wordmark verifier (minAspectRatio: 1.45) rejects 1:1 circular/square logos (e.g. Wikipedia globe).
      final squareGlobeRgba = Uint8List(120 * 120 * 4);
      for (int y = 20; y < 100; y++) {
        for (int x = 20; x < 100; x++) {
          final i = (y * 120 + x) * 4;
          squareGlobeRgba[i] = 220;
          squareGlobeRgba[i + 1] = 220;
          squareGlobeRgba[i + 2] = 220;
          squareGlobeRgba[i + 3] = 255;
        }
      }
      final squareGlobePng = encodeRgbaToPng(squareGlobeRgba, 120, 120);
      expect(
        verifyAndTrimClearLogoPng(squareGlobePng, minAspectRatio: 1.45),
        isNull,
      );

      // 4. Official TMDB logo upgrades/overrides a faster bing_png candidate, and mismatched TMDB search result is rejected.
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final base = 'http://127.0.0.1:${server.port}';
      final validWordmarkPng = _makeTransparentRgbaLogoPng();

      server.listen((req) async {
        if (req.uri.path == '/3/search/multi') {
          final q = req.uri.queryParameters['query'] ?? '';
          if (q == '不存在的测试电影') {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'results': [
                  {
                    'id': 99999,
                    'media_type': 'movie',
                    'title': 'Completely Unrelated Film',
                    'original_title': 'Completely Unrelated Film',
                    'release_date': '2026-01-01',
                    'poster_path': '/wrong.jpg',
                    'backdrop_path': '/wrong_bg.jpg',
                  }
                ],
              }));
            await req.response.close();
            return;
          }
          // Delay TMDB slightly so bing_png returns first, then TMDB official overrides it.
          await Future<void>.delayed(const Duration(milliseconds: 120));
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'results': [
                {
                  'id': 77701,
                  'media_type': 'movie',
                  'title': '可能的爱',
                  'original_title': 'Possible Love',
                  'release_date': '2026-05-01',
                  'poster_path': '/p.jpg',
                  'backdrop_path': '/b.jpg',
                }
              ],
            }));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/3/movie/77701/images') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'backdrops': [
                {
                  'file_path': '/clean_bg.jpg',
                  'iso_639_1': null,
                  'width': 1920,
                  'height': 1080,
                }
              ],
              'logos': [
                {
                  'file_path': '/official_zh_logo.png',
                  'iso_639_1': 'zh',
                  'iso_3166_1': 'CN',
                  'width': 500,
                  'height': 160,
                }
              ],
            }));
          await req.response.close();
          return;
        }
        if (req.uri.path.endsWith('.png')) {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType('image', 'png')
            ..add(validWordmarkPng);
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('clearlogo_acc_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final tmdb = TmdbArtworkService();
      final cfg = TmdbConfig(
        apiKey: '0123456789abcdef0123456789abcdef',
        apiBaseUrl: base,
        imageBaseUrl: base,
      );

      // Unrelated TMDB search fallback must return null instead of attaching wrong movie ClearLogo.
      final unrelated = await tmdb.fetchCleanBackdropAndLogo(
        title: '不存在的测试电影',
        year: '2026',
        preferTv: false,
        config: cfg,
      );
      expect(unrelated, isNull);

      final svc = StylizedClearLogoService(
        tmdbService: tmdb,
        cacheDirectory: tempDir,
        chinaBackdropProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async =>
            null,
        chinaLogoProvider: ({
          required String title,
          required String year,
          required bool preferTv,
        }) async =>
            <ChinaLogoCandidate>[
              (
                url: '$base/bing_fallback.png',
                headers: const <String, String>{},
                source: 'bing_png',
              ),
            ],
      );
      addTearDown(svc.dispose);

      final resolved = await svc.resolveHeroArtwork(
        title: '可能的爱',
        year: '2026',
        preferTv: false,
        tmdbConfig: cfg,
      );
      expect(resolved, isNotNull);
      expect(resolved!.logoSource, 'tmdb_logo');
      expect(resolved.clearLogoUrl, contains('/official_zh_logo.png'));
    });
  });
}
