import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:marco_movie/core/stylized_clearlogo_service.dart';
import 'package:marco_movie/ui/poster_image.dart';
import 'package:marco_movie/ui/three_plane_parallax_hero.dart';

/// Generates a valid synthetic transparent RGBA PNG (`200x80`) with opaque gold
/// letterform pixels surrounded by transparent margin so it passes
/// `verifyAndTrimClearLogoPng` cleanly in memory with zero external network.
Uint8List _makeSyntheticTransparentLogoPng({
  int width = 200,
  int height = 80,
}) {
  final rgba = Uint8List(width * height * 4);
  for (int y = 20; y <= 59; y++) {
    for (int x = 36; x <= 163; x++) {
      final idx = (y * width + x) * 4;
      rgba[idx] = 245;
      rgba[idx + 1] = 212;
      rgba[idx + 2] = 96;
      rgba[idx + 3] = 255;
    }
  }
  return encodeRgbaToPng(rgba, width, height);
}

/// Generates a synthetic opaque 16:9 landscape PNG (`160x90`) for backdrop tests.
Uint8List _makeSyntheticLandscapePng({
  int width = 160,
  int height = 90,
}) {
  final rgba = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final idx = (y * width + x) * 4;
      rgba[idx] = 28 + (x * 120 ~/ width);
      rgba[idx + 1] = 44 + (y * 90 ~/ height);
      rgba[idx + 2] = 92;
      rgba[idx + 3] = 255;
    }
  }
  return encodeRgbaToPng(rgba, width, height);
}

/// Pure in-memory loopback HTTP client serving synthetic PNG responses without
/// opening real network sockets.
class _SyntheticPngHttpClient extends http.BaseClient {
  final Map<String, Uint8List> routes;
  final Completer<void>? gate;
  int requestCount = 0;

  _SyntheticPngHttpClient(this.routes, {this.gate});

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestCount++;
    if (gate != null && !gate!.isCompleted) {
      await gate!.future;
    }
    final bytes = routes[request.url.toString()];
    if (bytes == null) {
      return http.StreamedResponse(
        Stream<List<int>>.value(const <int>[]),
        404,
      );
    }
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      headers: const <String, String>{'content-type': 'image/png'},
    );
  }
}

void main() {
  group('ThreePlaneParallaxMath exact formulas', () {
    test('Plane 0 horizontal lag, vertical sink, edge-safe scale, pull-down stretch, and inverse pointer', () {
      // Rest state
      final rest = ThreePlaneParallaxMath.compute(
        relOffsetX: 0.0,
        viewportWidth: 1000.0,
        scrollY: 0.0,
        pointerNorm: Offset.zero,
        reduceMotion: false,
      );
      expect(rest.plane0Dx, closeTo(0.0, 1e-6));
      expect(rest.plane0Dy, closeTo(0.0, 1e-6));
      expect(rest.plane0Scale, closeTo(1.08, 1e-6));

      // Horizontal lag (+0.36x) + vertical sink (+0.34y) + inverse pointer (∓6px)
      final moving = ThreePlaneParallaxMath.compute(
        relOffsetX: 250.0,
        viewportWidth: 1000.0,
        scrollY: 150.0,
        pointerNorm: const Offset(1.0, -0.5),
        reduceMotion: false,
      );
      expect(moving.plane0Dx, closeTo(250.0 * 0.36 - 6.0, 1e-6));
      expect(moving.plane0Dy, closeTo(150.0 * 0.34 + 3.0, 1e-6));
      expect(moving.plane0Scale, closeTo(1.08, 1e-6));

      // Small pull-down keeps minimum 1.08 edge-safe overscale
      final smallPull = ThreePlaneParallaxMath.compute(
        scrollY: -50.0,
        viewportWidth: 1000.0,
      );
      expect(smallPull.plane0Dy, closeTo(0.0, 1e-6));
      expect(smallPull.plane0Scale, closeTo(1.08, 1e-6));

      // Mid pull-down (-140px -> 1.09) and full pull-down (-280px -> 1.18)
      final midPull = ThreePlaneParallaxMath.compute(
        scrollY: -140.0,
        viewportWidth: 1000.0,
      );
      expect(midPull.plane0Scale, closeTo(1.09, 1e-6));

      final fullPull = ThreePlaneParallaxMath.compute(
        scrollY: -280.0,
        viewportWidth: 1000.0,
      );
      expect(fullPull.plane0Scale, closeTo(1.18, 1e-6));
      expect(fullPull.plane0Dy, closeTo(0.0, 1e-6));

      // Extreme pull-down clamps cleanly at 1.18
      final clampedPull = ThreePlaneParallaxMath.compute(
        scrollY: -600.0,
        viewportWidth: 1000.0,
      );
      expect(clampedPull.plane0Scale, closeTo(1.18, 1e-6));
    });

    test('Plane 1 mid-ground horizontal (-0.18x) and vertical (-0.14y) parallax', () {
      final t = ThreePlaneParallaxMath.compute(
        relOffsetX: 200.0,
        viewportWidth: 800.0,
        scrollY: 120.0,
        pointerNorm: const Offset(0.8, 0.4),
      );
      expect(t.plane1Dx, closeTo(-200.0 * 0.18, 1e-6));
      expect(t.plane1Dy, closeTo(-120.0 * 0.14, 1e-6));

      // Negative pull-down scroll does not shift Plane 1 vertically
      final pull = ThreePlaneParallaxMath.compute(
        relOffsetX: -100.0,
        viewportWidth: 800.0,
        scrollY: -180.0,
      );
      expect(pull.plane1Dx, closeTo(18.0, 1e-6));
      expect(pull.plane1Dy, closeTo(0.0, 1e-6));
    });

    test('Plane 2 foreground 0.78x horizontal & 0.62x vertical differentials, center bloom, ±12px pointer, and optical shadow', () {
      // Pure horizontal swipe at half viewport
      final swipeHalf = ThreePlaneParallaxMath.compute(
        relOffsetX: 500.0,
        viewportWidth: 1000.0,
        scrollY: 0.0,
        pointerNorm: Offset.zero,
      );
      expect(swipeHalf.centerProgress, closeTo(0.5, 1e-6));
      expect(swipeHalf.plane2Dx, closeTo(-500.0 * 0.42, 1e-6));
      expect(
        swipeHalf.plane0Dx - swipeHalf.plane2Dx,
        closeTo(500.0 * 0.78, 1e-6),
        reason: 'Plane 0 vs Plane 2 horizontal differential must be exact 0.78x',
      );
      expect(swipeHalf.plane2Scale, closeTo(0.95, 1e-6));
      expect(swipeHalf.plane2Dy, closeTo(7.0, 1e-6));

      // Edge of viewport (relOffsetX == viewportWidth -> centerProgress = 0)
      final swipeEdge = ThreePlaneParallaxMath.compute(
        relOffsetX: 1000.0,
        viewportWidth: 1000.0,
      );
      expect(swipeEdge.centerProgress, closeTo(0.0, 1e-6));
      expect(swipeEdge.plane2Scale, closeTo(0.90, 1e-6));
      expect(swipeEdge.plane2Dy, closeTo(14.0, 1e-6));

      // Center of viewport (relOffsetX == 0 -> centerProgress = 1)
      final centered = ThreePlaneParallaxMath.compute(
        relOffsetX: 0.0,
        viewportWidth: 1000.0,
        scrollY: 200.0,
      );
      expect(centered.centerProgress, closeTo(1.0, 1e-6));
      expect(centered.plane2Scale, closeTo(1.0, 1e-6));
      expect(centered.plane2Dy, closeTo(-200.0 * 0.28, 1e-6));
      expect(
        centered.plane0Dy - centered.plane2Dy,
        closeTo(200.0 * 0.62, 1e-6),
        reason: 'Plane 0 vs Plane 2 vertical differential must be exact 0.62x',
      );

      // Pointer hover ±12px forward + optical shadow blur 14->28 & offsetY 5->16
      final hoverRest = ThreePlaneParallaxMath.compute(
        pointerNorm: Offset.zero,
      );
      expect(hoverRest.opticalShadowBlur, closeTo(14.0, 1e-6));
      expect(hoverRest.opticalShadowOffsetY, closeTo(5.0, 1e-6));

      final hoverHalf = ThreePlaneParallaxMath.compute(
        pointerNorm: const Offset(0.5, 0.0),
      );
      expect(hoverHalf.plane2Dx, closeTo(6.0, 1e-6));
      expect(hoverHalf.plane2Dy, closeTo(0.0, 1e-6));
      expect(hoverHalf.opticalShadowBlur, closeTo(21.0, 1e-6));
      expect(hoverHalf.opticalShadowOffsetY, closeTo(10.5, 1e-6));

      final hoverFull = ThreePlaneParallaxMath.compute(
        pointerNorm: const Offset(1.0, -0.5),
      );
      expect(hoverFull.plane2Dx, closeTo(12.0, 1e-6));
      expect(hoverFull.plane2Dy, closeTo(-6.0, 1e-6));
      // Distance of (1.0, -0.5) is sqrt(1.25) > 1.0 -> clamped to 1.0
      expect(hoverFull.opticalShadowBlur, closeTo(28.0, 1e-6));
      expect(hoverFull.opticalShadowOffsetY, closeTo(16.0, 1e-6));
    });

    test('reduceMotion == true returns strict identity transforms and static shadow', () {
      final reduced = ThreePlaneParallaxMath.compute(
        relOffsetX: 350.0,
        viewportWidth: 900.0,
        scrollY: -280.0,
        pointerNorm: const Offset(1.0, 1.0),
        reduceMotion: true,
      );
      expect(reduced.plane0Dx, 0.0);
      expect(reduced.plane0Dy, 0.0);
      expect(reduced.plane0Scale, 1.0);
      expect(reduced.plane1Dx, 0.0);
      expect(reduced.plane1Dy, 0.0);
      expect(reduced.plane2Dx, 0.0);
      expect(reduced.plane2Dy, 0.0);
      expect(reduced.plane2Scale, 1.0);
      expect(reduced.centerProgress, 1.0);
      expect(reduced.opticalShadowBlur, 14.0);
      expect(reduced.opticalShadowOffsetY, 5.0);
    });
  });

  group('ThreePlaneParallaxHero GPU Flow & Spring Widget Tests', () {
    testWidgets(
      'scrollOffsetListenable and relOffsetXListenable updates cause ZERO parent widget rebuilds while repainting GPU planes',
      (tester) async {
        final scrollOffset = ValueNotifier<double>(0.0);
        final relOffsetX = ValueNotifier<double>(0.0);
        addTearDown(() {
          scrollOffset.dispose();
          relOffsetX.dispose();
        });

        int parentBuilds = 0;
        int plane0Builds = 0;
        int plane1Builds = 0;
        int plane2Builds = 0;
        int plane1ButtonTaps = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 600,
                  height: 300,
                  child: Builder(
                    builder: (context) {
                      parentBuilds++;
                      return ThreePlaneParallaxHero(
                        scrollOffsetListenable: scrollOffset,
                        relOffsetXListenable: relOffsetX,
                        viewportWidth: 600.0,
                        plane0: Builder(
                          builder: (_) {
                            plane0Builds++;
                            return const ColoredBox(
                              key: ValueKey('p0-box'),
                              color: Colors.indigo,
                            );
                          },
                        ),
                        plane1: Builder(
                          builder: (_) {
                            plane1Builds++;
                            return Align(
                              alignment: Alignment.bottomLeft,
                              child: GestureDetector(
                                key: const ValueKey('p1-cta'),
                                behavior: HitTestBehavior.opaque,
                                onTap: () => plane1ButtonTaps++,
                                child: const SizedBox(
                                  width: 120,
                                  height: 44,
                                  child: ColoredBox(color: Colors.amber),
                                ),
                              ),
                            );
                          },
                        ),
                        plane2: Builder(
                          builder: (_) {
                            plane2Builds++;
                            return const Align(
                              key: ValueKey('p2-logo-layer'),
                              alignment: Alignment.centerLeft,
                              child: SizedBox(
                                key: ValueKey('p2-logo-box'),
                                width: 160,
                                height: 48,
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        expect(parentBuilds, 1);
        expect(plane0Builds, 1);
        expect(plane1Builds, 1);
        expect(plane2Builds, 1);

        // Plane 2 IgnorePointer ensures Plane 1 CTA remains 100% tappable
        await tester.tap(find.byKey(const ValueKey('p1-cta')));
        await tester.pump();
        expect(plane1ButtonTaps, 1);

        final p0Rest = tester.getRect(find.byKey(const ValueKey('p0-box')));
        final p2Rest = tester.getRect(find.byKey(const ValueKey('p2-logo-box')));

        // Sweep vertical scroll (including negative rubber-band pull) and horizontal swipe
        for (final y in const <double>[-280, -140, 0, 80, 160, 240]) {
          scrollOffset.value = y;
          await tester.pump();
        }
        for (final x in const <double>[-300, -150, 0, 150, 300]) {
          relOffsetX.value = x;
          await tester.pump();
        }

        // ZERO widget rebuilds on parent or any plane during 120Hz GPU Flow paint updates!
        expect(parentBuilds, 1);
        expect(plane0Builds, 1);
        expect(plane1Builds, 1);
        expect(plane2Builds, 1);

        // Verify final GPU Flow child transforms match ThreePlaneParallaxMath
        // At scrollY = 240, relOffsetX = 300, viewportWidth = 600:
        // Plane 0: dx = +108, dy = +81.6, scale = 1.08
        // Plane 2: dx = -126, dy = -67.2 + 7.0 = -60.2, scale = 0.95
        final p0Moved = tester.getRect(find.byKey(const ValueKey('p0-box')));
        final p2Moved =
            tester.getRect(find.byKey(const ValueKey('p2-logo-box')));
        expect(p0Moved.center.dx - p0Rest.center.dx, closeTo(108.0, 0.5));
        expect(p0Moved.center.dy - p0Rest.center.dy, closeTo(81.6, 0.5));
        expect(p2Moved.left, lessThan(p2Rest.left - 80.0));
        expect(p2Moved.top, lessThan(p2Rest.top - 40.0));
      },
    );

    testWidgets(
      'MouseRegion hover animates damped spring pointer with zero parent rebuilds and settles cleanly to zero on exit',
      (tester) async {
        final pointerSpy = ValueNotifier<Offset>(Offset.zero);
        addTearDown(pointerSpy.dispose);
        int parentBuilds = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  key: const ValueKey('hero-stage'),
                  width: 400,
                  height: 200,
                  child: Builder(
                    builder: (_) {
                      parentBuilds++;
                      return ThreePlaneParallaxHero(
                        debugPointerNotifier: pointerSpy,
                        plane0: const ColoredBox(
                          key: ValueKey('hover-p0'),
                          color: Colors.black,
                        ),
                        plane1: const SizedBox.expand(),
                        plane2: const Align(
                          alignment: Alignment.center,
                          child: SizedBox(
                            key: ValueKey('hover-p2'),
                            width: 120,
                            height: 40,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        final stageRect =
            tester.getRect(find.byKey(const ValueKey('hero-stage')));
        final p0Before = tester.getRect(find.byKey(const ValueKey('hover-p0')));
        final p2Before = tester.getRect(find.byKey(const ValueKey('hover-p2')));

        final mouse =
            await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        await tester.pump();

        // Hover near bottom-right corner of hero stage -> target pointer ≈ (+1, +1)
        await mouse.moveTo(stageRect.bottomRight - const Offset(2, 2));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));

        // Spring should be smoothly moving toward (+1, +1)
        expect(pointerSpy.value.dx, greaterThan(0.15));
        expect(pointerSpy.value.dy, greaterThan(0.15));

        // Let spring settle completely (proving ticker stops when settled)
        await tester.pumpAndSettle();
        expect(pointerSpy.value.dx, closeTo(1.0, 0.03));
        expect(pointerSpy.value.dy, closeTo(1.0, 0.03));
        expect(parentBuilds, 1);

        // Plane 0 counter-drifts (-6, -6) while Plane 2 drifts forward (+12, +12)
        final p0Hover = tester.getRect(find.byKey(const ValueKey('hover-p0')));
        final p2Hover = tester.getRect(find.byKey(const ValueKey('hover-p2')));
        expect(p0Hover.center.dx - p0Before.center.dx, closeTo(-6.0, 0.5));
        expect(p0Hover.center.dy - p0Before.center.dy, closeTo(-6.0, 0.5));
        expect(p2Hover.center.dx - p2Before.center.dx, closeTo(12.0, 0.5));
        expect(p2Hover.center.dy - p2Before.center.dy, closeTo(12.0, 0.5));

        // Exit hero stage -> damped spring returns smoothly to Offset.zero and stops ticker
        await mouse.moveTo(const Offset(1, 1));
        await tester.pumpAndSettle();
        expect(pointerSpy.value, Offset.zero);
        expect(parentBuilds, 1);
      },
    );

    testWidgets(
      'MediaQuery(disableAnimations: true) enforces Reduce Motion across scroll, swipe, and hover',
      (tester) async {
        final scrollOffset = ValueNotifier<double>(200.0);
        final relOffsetX = ValueNotifier<double>(180.0);
        final pointerSpy = ValueNotifier<Offset>(Offset.zero);
        addTearDown(() {
          scrollOffset.dispose();
          relOffsetX.dispose();
          pointerSpy.dispose();
        });

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(800, 600),
              disableAnimations: true,
            ),
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    key: const ValueKey('rm-stage'),
                    width: 400,
                    height: 200,
                    child: ThreePlaneParallaxHero(
                      scrollOffsetListenable: scrollOffset,
                      relOffsetXListenable: relOffsetX,
                      debugPointerNotifier: pointerSpy,
                      plane0: const ColoredBox(
                        key: ValueKey('rm-p0'),
                        color: Colors.blueGrey,
                      ),
                      plane1: const SizedBox.expand(key: ValueKey('rm-p1')),
                      plane2: const SizedBox.expand(key: ValueKey('rm-p2')),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        final stageRect =
            tester.getRect(find.byKey(const ValueKey('rm-stage')));
        final mouse =
            await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(stageRect.bottomRight - const Offset(4, 4));
        await tester.pumpAndSettle();

        expect(pointerSpy.value, Offset.zero);
        expect(
          tester.getRect(find.byKey(const ValueKey('rm-p0'))),
          stageRect,
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('rm-p1'))),
          stageRect,
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('rm-p2'))),
          stageRect,
        );
      },
    );

    testWidgets(
      'auto-binds to enclosing Scrollable position when scrollOffsetListenable is omitted with zero parent rebuilds',
      (tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);
        int parentBuilds = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                controller: controller,
                child: Column(
                  children: [
                    SizedBox(
                      width: 600,
                      height: 300,
                      child: Builder(
                        builder: (_) {
                          parentBuilds++;
                          return const ThreePlaneParallaxHero(
                            plane0: ColoredBox(
                              key: ValueKey('auto-p0'),
                              color: Colors.teal,
                            ),
                            plane1: SizedBox.expand(),
                            plane2: Align(
                              alignment: Alignment.center,
                              child: SizedBox(
                                key: ValueKey('auto-p2'),
                                width: 120,
                                height: 40,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 1200),
                  ],
                ),
              ),
            ),
          ),
        );

        final p0Before = tester.getRect(find.byKey(const ValueKey('auto-p0')));
        final p2Before = tester.getRect(find.byKey(const ValueKey('auto-p2')));
        final initialDiff = p0Before.center.dy - p2Before.center.dy;

        controller.jumpTo(100.0);
        await tester.pump();

        final p0After = tester.getRect(find.byKey(const ValueKey('auto-p0')));
        final p2After = tester.getRect(find.byKey(const ValueKey('auto-p2')));
        final afterDiff = p0After.center.dy - p2After.center.dy;

        // Plane 0 sinks +0.34*100 = +34, Plane 2 lifts -0.28*100 = -28 -> 62px differential
        expect(afterDiff - initialDiff, closeTo(62.0, 0.5));
        expect(parentBuilds, 1);
      },
    );
  });

  group('StylizedClearLogoTitle progressive 0ms->200ms cross-dissolve & Home->Detail 0ms cache hit', () {
    testWidgets(
      'shows 0ms editorial fallback, cross-dissolves in 200ms into transparent PNG ClearLogo, and hits 0ms shared cache on Detail mount without a second network fetch',
      (tester) async {
        final syntheticLogoPng = _makeSyntheticTransparentLogoPng();
        const logoUrl = 'http://127.0.0.1:18081/clearlogo.png';
        final networkGate = Completer<void>();
        final fakeHttp = _SyntheticPngHttpClient(
          <String, Uint8List>{logoUrl: syntheticLogoPng},
          gate: networkGate,
        );
        final service = StylizedClearLogoService(
          httpClient: fakeHttp,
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
              const <ChinaLogoCandidate>[
            (
              url: logoUrl,
              headers: <String, String>{},
              source: 'bing_png',
            ),
          ],
        );
        addTearDown(() async {
          await service.clearCache();
          service.dispose();
        });

        // 1. Home Hero mounts before network resolves -> Frame 0ms renders crisp editorial fallback
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: StylizedClearLogoTitle(
                  title: '星际穿越',
                  year: '2014',
                  service: service,
                  fallbackTitleBuilder: (_) => const Text(
                    '星际穿越',
                    key: ValueKey('editorial-fallback-title'),
                  ),
                ),
              ),
            ),
          ),
        );

        expect(
          find.byKey(const ValueKey('editorial-fallback-title')),
          findsOneWidget,
        );
        expect(find.byType(Image), findsNothing);

        // 2. Allow synthetic transparent PNG fetch + Isolate verification to complete
        await tester.runAsync(() async {
          networkGate.complete();
          for (int i = 0; i < 40; i++) {
            final hit = service.peekCached(title: '星际穿越', year: '2014');
            if (hit != null && hit.hasClearLogo) break;
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
        });
        expect(service.peekCached(title: '星际穿越', year: '2014')?.hasClearLogo, isTrue);
        final fetchesAfterHome = fakeHttp.requestCount;
        expect(fetchesAfterHome, 1);

        // Trigger the 200ms AnimatedSwitcher cross-dissolve on Home Hero
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.byType(Image), findsWidgets);
        expect(
          find.byKey(const ValueKey('editorial-fallback-title')),
          findsNothing,
        );

        // 3. Navigate Home -> Detail: mount brand-new Detail StylizedClearLogoTitle
        //    Verify 0ms synchronous cache hit on Frame 0 (zero flash, zero second fetch!)
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: StylizedClearLogoTitle(
                  key: const ValueKey('detail-hero-clearlogo'),
                  title: '星际穿越',
                  year: '2014',
                  service: service,
                  fallbackTitleBuilder: (_) => const Text(
                    '星际穿越',
                    key: ValueKey('detail-editorial-fallback'),
                  ),
                ),
              ),
            ),
          ),
        );

        // Frame 0 (no extra pump!): trimmed PNG logo is ALREADY visible, fallback NEVER flashes!
        expect(find.byType(Image), findsWidgets);
        expect(
          find.byKey(const ValueKey('detail-editorial-fallback')),
          findsNothing,
        );
        expect(
          fakeHttp.requestCount,
          fetchesAfterHome,
          reason: 'Detail Hero 0ms shared cache hit must not issue a second network fetch',
        );
      },
    );

    testWidgets(
      'private mode skips external ClearLogo resolution and dynamic optical shadow tracks pointerListenable without rebuilding parent',
      (tester) async {
        final syntheticLogoPng = _makeSyntheticTransparentLogoPng();
        const logoUrl = 'http://127.0.0.1:18082/logo_shadow.png';
        final fakeHttp = _SyntheticPngHttpClient(
          <String, Uint8List>{logoUrl: syntheticLogoPng},
        );
        final service = StylizedClearLogoService(
          httpClient: fakeHttp,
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
              const <ChinaLogoCandidate>[
            (url: logoUrl, headers: <String, String>{}, source: 'bing_png'),
          ],
        );
        addTearDown(() async {
          await service.clearCache();
          service.dispose();
        });

        // Private mode must perform zero network requests
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StylizedClearLogoTitle(
                title: '私密片源测试',
                isPrivate: true,
                service: service,
                fallbackTitleBuilder: (_) => const Text('私密片源测试'),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('私密片源测试'), findsOneWidget);
        expect(fakeHttp.requestCount, 0);

        // Pre-warm shared cache for optical drop shadow test
        await tester.runAsync(() async {
          await service.resolveHeroArtwork(title: '奥本海默', year: '2023');
        });
        expect(service.peekCached(title: '奥本海默', year: '2023')?.hasClearLogo, isTrue);

        final pointer = ValueNotifier<Offset>(Offset.zero);
        addTearDown(pointer.dispose);
        int parentBuilds = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: Builder(
                  builder: (_) {
                    parentBuilds++;
                    return StylizedClearLogoTitle(
                      title: '奥本海默',
                      year: '2023',
                      service: service,
                      pointerListenable: pointer,
                      fallbackTitleBuilder: (_) => const Text('奥本海默'),
                    );
                  },
                ),
              ),
            ),
          ),
        );

        Transform findShadowTransform() => tester.widget<Transform>(
              find.descendant(
                of: find.byType(StylizedClearLogoTitle),
                matching: find.byType(Transform),
              ),
            );

        expect(findShadowTransform().transform.storage[13], closeTo(5.0, 1e-6));

        pointer.value = const Offset(1.0, 0.0);
        await tester.pump();
        expect(findShadowTransform().transform.storage[13], closeTo(16.0, 1e-6));
        expect(parentBuilds, 1);
      },
    );

    testWidgets(
      'LandscapePosterImage renders cached Clean Textless Backdrop at 0ms and cross-dissolves in 200ms on revision update',
      (tester) async {
        await tester.runAsync(() => PosterLoader.clearCache());
        final backdropBytes = _makeSyntheticLandscapePng();
        const backdropUrl = 'http://127.0.0.1:18083/clean_w1280.png';
        PosterLoader.seedMemoryForTest(backdropUrl, backdropBytes);

        final service = StylizedClearLogoService(
          chinaBackdropProvider: ({
            required String title,
            required String year,
            required bool preferTv,
          }) async =>
              (
            url: backdropUrl,
            headers: const <String, String>{},
            source: 'douban',
            isTextless: true,
          ),
          chinaLogoProvider: ({
            required String title,
            required String year,
            required bool preferTv,
          }) async =>
              const <ChinaLogoCandidate>[],
        );
        addTearDown(() async {
          await service.clearCache();
          service.dispose();
          unawaited(PosterLoader.clearCache());
        });

        // Mount before StylizedClearLogoService resolves -> starts on placeholder
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 480,
                height: 270,
                child: LandscapePosterImage(
                  url: '',
                  title: '盗梦空间',
                  year: '2010',
                  clearLogoService: service,
                  placeholder: const ColoredBox(
                    key: ValueKey('backdrop-placeholder'),
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        );
        expect(
          find.byKey(const ValueKey('backdrop-placeholder')),
          findsOneWidget,
        );

        // Resolve clean backdrop -> service.revision notifies LandscapePosterImage
        await tester.runAsync(() async {
          await service.resolveHeroArtwork(title: '盗梦空间', year: '2010');
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        expect(
          find.byKey(const ValueKey('landscape-clean-backdrop-$backdropUrl')),
          findsOneWidget,
        );

        // Remount fresh Detail LandscapePosterImage -> 0ms sync hit without fade wrapper
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 480,
                height: 270,
                child: LandscapePosterImage(
                  key: const ValueKey('detail-clean-backdrop'),
                  url: '',
                  title: '盗梦空间',
                  year: '2010',
                  clearLogoService: service,
                  placeholder: const ColoredBox(
                    key: ValueKey('detail-placeholder'),
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        );
        expect(
          find.byKey(const ValueKey('landscape-clean-backdrop-$backdropUrl')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('detail-placeholder')),
          findsNothing,
        );
      },
    );
  });
}
