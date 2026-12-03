// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../core/stylized_clearlogo_service.dart';
import '../core/tmdb_service.dart';

// =============================================================================
// 1. Exact Pure-Dart Three-Plane Parallax Math Engine
// =============================================================================

/// Immutable snapshot of all 3 parallax plane transforms and the live dynamic
/// optical drop shadow parameters computed by [ThreePlaneParallaxMath.compute].
@immutable
class ThreePlaneParallaxTransforms {
  /// Plane 0 (Clean Textless 16:9 Backdrop) horizontal offset in logical px.
  final double plane0Dx;

  /// Plane 0 (Clean Textless 16:9 Backdrop) vertical offset in logical px.
  final double plane0Dy;

  /// Plane 0 centered scale (`>= 1.08` when motion enabled, up to `1.18` on
  /// pull-down rubber-band; `1.0` when `reduceMotion == true`).
  final double plane0Scale;

  /// Plane 1 (Badges / Cast / Synopsis Mid-Ground) horizontal offset in px.
  final double plane1Dx;

  /// Plane 1 (Badges / Cast / Synopsis Mid-Ground) vertical offset in px.
  final double plane1Dy;

  /// Plane 2 (Transparent PNG ClearLogo Foreground) horizontal offset in px.
  final double plane2Dx;

  /// Plane 2 (Transparent PNG ClearLogo Foreground) vertical offset in px.
  final double plane2Dy;

  /// Plane 2 center bloom scale (`0.90 -> 1.0`).
  final double plane2Scale;

  /// Normalized viewport-center proximity (`0.0 -> 1.0`) for horizontal swipe.
  final double centerProgress;

  /// Dynamic optical drop shadow blur radius (`14.0 -> 28.0` px).
  final double opticalShadowBlur;

  /// Dynamic optical drop shadow vertical offset (`5.0 -> 16.0` px).
  final double opticalShadowOffsetY;

  const ThreePlaneParallaxTransforms({
    required this.plane0Dx,
    required this.plane0Dy,
    required this.plane0Scale,
    required this.plane1Dx,
    required this.plane1Dy,
    required this.plane2Dx,
    required this.plane2Dy,
    required this.plane2Scale,
    required this.centerProgress,
    required this.opticalShadowBlur,
    required this.opticalShadowOffsetY,
  });

  static const ThreePlaneParallaxTransforms identity =
      ThreePlaneParallaxTransforms(
    plane0Dx: 0.0,
    plane0Dy: 0.0,
    plane0Scale: 1.0,
    plane1Dx: 0.0,
    plane1Dy: 0.0,
    plane2Dx: 0.0,
    plane2Dy: 0.0,
    plane2Scale: 1.0,
    centerProgress: 1.0,
    opticalShadowBlur: 14.0,
    opticalShadowOffsetY: 5.0,
  );
}

/// Pure static math engine for the 120Hz Three-Plane GPU Parallax Hero.
///
/// Depth hierarchy:
/// - **Plane 0 (Clean Textless 16:9 Backdrop)**: lags horizontal swipe (`+0.36x`),
///   sinks slowly on vertical scroll (`+0.34y`), counter-drifts on pointer hover
///   (`∓6px`), and stays overscaled (`>= 1.08`, stretching up to `1.18` on
///   pull-down bounce) so card edges never leak.
/// - **Plane 1 (Metadata Mid-Ground)**: moves moderately ahead on horizontal
///   swipe (`-0.18x`) and lifts gently on vertical scroll (`-0.14y`).
/// - **Plane 2 (Transparent PNG ClearLogo Foreground)**: leads horizontal swipe
///   (`-0.42x`, `0.78x` differential vs Plane 0), blooms into focus
///   (`scale 0.90 -> 1.0`, `floatDy +14 -> 0`), lifts briskly on vertical scroll
///   (`-0.28y`, `0.62x` differential vs Plane 0), follows pointer hover
///   (`±12px`), and deepens its optical drop shadow (`blur 14 -> 28`,
///   `offsetY 5 -> 16`).
abstract final class ThreePlaneParallaxMath {
  static const double plane0HorizontalFactor = 0.36;
  static const double plane0VerticalFactor = 0.34;
  static const double plane0MinScale = 1.08;
  static const double plane0PullDownSpan = 280.0;
  static const double plane0PullDownMaxGain = 0.18;
  static const double plane0MaxScale = 1.18;
  static const double plane0PointerShift = 6.0;

  static const double plane1HorizontalFactor = -0.18;
  static const double plane1VerticalFactor = -0.14;

  static const double plane2HorizontalFactor = -0.42;
  static const double plane2VerticalFactor = -0.28;
  static const double plane2MinCenterScale = 0.90;
  static const double plane2CenterScaleGain = 0.10;
  static const double plane2CenterFloatMaxDy = 14.0;
  static const double plane2PointerShift = 12.0;

  static const double baseOpticalShadowBlur = 14.0;
  static const double opticalShadowBlurGain = 14.0;
  static const double baseOpticalShadowOffsetY = 5.0;
  static const double opticalShadowOffsetYGain = 11.0;

  /// Computes exact transforms for all 3 planes and the optical drop shadow.
  static ThreePlaneParallaxTransforms compute({
    double relOffsetX = 0.0,
    double viewportWidth = 1.0,
    double scrollY = 0.0,
    Offset pointerNorm = Offset.zero,
    bool reduceMotion = false,
  }) {
    if (reduceMotion) {
      return ThreePlaneParallaxTransforms.identity;
    }

    final safeRelX = relOffsetX.isFinite ? relOffsetX : 0.0;
    final safeViewportW = viewportWidth.isFinite ? viewportWidth : 1.0;
    final safeScrollY = scrollY.isFinite ? scrollY : 0.0;
    final px = (pointerNorm.dx.isFinite ? pointerNorm.dx : 0.0).clamp(-1.0, 1.0);
    final py = (pointerNorm.dy.isFinite ? pointerNorm.dy : 0.0).clamp(-1.0, 1.0);

    // Plane 0: Clean Textless 16:9 Backdrop
    final plane0HorizontalDx = safeRelX * plane0HorizontalFactor;
    final plane0VerticalDy =
        safeScrollY >= 0.0 ? (safeScrollY * plane0VerticalFactor) : 0.0;
    final pullDownStretch = safeScrollY < 0.0
        ? (1.0 + ((-safeScrollY) / plane0PullDownSpan) * plane0PullDownMaxGain)
            .clamp(1.0, plane0MaxScale)
            .toDouble()
        : 1.0;
    final plane0Scale = math.max(plane0MinScale, pullDownStretch);
    final plane0PointerDx = -px * plane0PointerShift;
    final plane0PointerDy = -py * plane0PointerShift;
    final plane0Dx = plane0HorizontalDx + plane0PointerDx;
    final plane0Dy = plane0VerticalDy + plane0PointerDy;

    // Plane 1: Year / Country / Rating Badges / Cast & Synopsis Mid-Ground
    final plane1Dx = safeRelX * plane1HorizontalFactor;
    final plane1Dy =
        safeScrollY >= 0.0 ? (safeScrollY * plane1VerticalFactor) : 0.0;

    // Plane 2: Transparent PNG ClearLogo Foreground Floating Layer
    final centerProgress = safeViewportW > 1.0
        ? (1.0 - (safeRelX.abs() / safeViewportW).clamp(0.0, 1.0))
        : 1.0;
    final plane2HorizontalDx = safeRelX * plane2HorizontalFactor;
    final plane2Scale =
        plane2MinCenterScale + plane2CenterScaleGain * centerProgress;
    final centerFloatDy = plane2CenterFloatMaxDy * (1.0 - centerProgress);
    final plane2VerticalDy =
        safeScrollY >= 0.0 ? (safeScrollY * plane2VerticalFactor) : 0.0;
    final plane2PointerDx = px * plane2PointerShift;
    final plane2PointerDy = py * plane2PointerShift;
    final hoverMagnitude = Offset(px, py).distance.clamp(0.0, 1.0);
    final opticalShadowBlur =
        baseOpticalShadowBlur + opticalShadowBlurGain * hoverMagnitude;
    final opticalShadowOffsetY =
        baseOpticalShadowOffsetY + opticalShadowOffsetYGain * hoverMagnitude;

    return ThreePlaneParallaxTransforms(
      plane0Dx: plane0Dx,
      plane0Dy: plane0Dy,
      plane0Scale: plane0Scale,
      plane1Dx: plane1Dx,
      plane1Dy: plane1Dy,
      plane2Dx: plane2HorizontalDx + plane2PointerDx,
      plane2Dy: plane2VerticalDy + centerFloatDy + plane2PointerDy,
      plane2Scale: plane2Scale,
      centerProgress: centerProgress,
      opticalShadowBlur: opticalShadowBlur,
      opticalShadowOffsetY: opticalShadowOffsetY,
    );
  }

  /// Computes only the dynamic optical drop shadow values for a pointer vector.
  static ({double blurRadius, double offsetY}) opticalShadowForPointer(
    Offset pointerNorm, {
    required bool reduceMotion,
  }) {
    if (reduceMotion) {
      return (
        blurRadius: baseOpticalShadowBlur,
        offsetY: baseOpticalShadowOffsetY,
      );
    }
    final px = (pointerNorm.dx.isFinite ? pointerNorm.dx : 0.0).clamp(-1.0, 1.0);
    final py = (pointerNorm.dy.isFinite ? pointerNorm.dy : 0.0).clamp(-1.0, 1.0);
    final hoverMagnitude = Offset(px, py).distance.clamp(0.0, 1.0);
    return (
      blurRadius: baseOpticalShadowBlur + opticalShadowBlurGain * hoverMagnitude,
      offsetY:
          baseOpticalShadowOffsetY + opticalShadowOffsetYGain * hoverMagnitude,
    );
  }

  /// Constructs a GPU transform matrix applying scale around [pivot] inside
  /// [size] followed by translation `(dx, dy)` using direct column-major entries
  /// (zero extra allocations or multiplications at 120Hz).
  static Matrix4 buildTransform({
    required Size size,
    required double dx,
    required double dy,
    double scale = 1.0,
    Alignment pivot = Alignment.center,
  }) {
    final pivotX = size.width * (0.5 + 0.5 * pivot.x);
    final pivotY = size.height * (0.5 + 0.5 * pivot.y);
    final tx = dx + pivotX * (1.0 - scale);
    final ty = dy + pivotY * (1.0 - scale);
    return Matrix4(
      scale,
      0.0,
      0.0,
      0.0,
      0.0,
      scale,
      0.0,
      0.0,
      0.0,
      0.0,
      1.0,
      0.0,
      tx,
      ty,
      0.0,
      1.0,
    );
  }
}

// =============================================================================
// 2. GPU-Composited 120Hz Three-Plane Parallax Hero (`Flow` + `RepaintBoundary`)
// =============================================================================

class _ThreePlaneParallaxScope extends InheritedWidget {
  final ValueListenable<Offset> pointerListenable;

  const _ThreePlaneParallaxScope({
    required this.pointerListenable,
    required super.child,
  });

  @override
  bool updateShouldNotify(covariant _ThreePlaneParallaxScope oldWidget) =>
      oldWidget.pointerListenable != pointerListenable;
}

class _ThreePlaneParallaxFlowDelegate extends FlowDelegate {
  final ValueListenable<double> scrollOffsetListenable;
  final ValueListenable<double>? relOffsetXListenable;
  final ValueListenable<Offset> pointerListenable;
  final double? viewportWidthOverride;
  final bool reduceMotion;
  final Alignment plane2ScaleAlignment;

  _ThreePlaneParallaxFlowDelegate({
    required this.scrollOffsetListenable,
    required this.relOffsetXListenable,
    required this.pointerListenable,
    required this.viewportWidthOverride,
    required this.reduceMotion,
    required this.plane2ScaleAlignment,
  }) : super(
          repaint: Listenable.merge(<Listenable?>[
            scrollOffsetListenable,
            relOffsetXListenable,
            pointerListenable,
          ]),
        );

  @override
  Size getSize(BoxConstraints constraints) {
    final w = constraints.hasBoundedWidth ? constraints.maxWidth : 0.0;
    final h = constraints.hasBoundedHeight ? constraints.maxHeight : 0.0;
    return constraints.constrain(Size(w, h));
  }

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) {
    return BoxConstraints.tight(getSize(constraints));
  }

  @override
  void paintChildren(FlowPaintingContext context) {
    final size = context.size;
    final transforms = ThreePlaneParallaxMath.compute(
      relOffsetX: relOffsetXListenable?.value ?? 0.0,
      viewportWidth: viewportWidthOverride ?? size.width,
      scrollY: scrollOffsetListenable.value,
      pointerNorm: pointerListenable.value,
      reduceMotion: reduceMotion,
    );

    if (context.childCount > 0) {
      context.paintChild(
        0,
        transform: ThreePlaneParallaxMath.buildTransform(
          size: size,
          dx: transforms.plane0Dx,
          dy: transforms.plane0Dy,
          scale: transforms.plane0Scale,
          pivot: Alignment.center,
        ),
      );
    }
    if (context.childCount > 1) {
      context.paintChild(
        1,
        transform: ThreePlaneParallaxMath.buildTransform(
          size: size,
          dx: transforms.plane1Dx,
          dy: transforms.plane1Dy,
        ),
      );
    }
    if (context.childCount > 2) {
      context.paintChild(
        2,
        transform: ThreePlaneParallaxMath.buildTransform(
          size: size,
          dx: transforms.plane2Dx,
          dy: transforms.plane2Dy,
          scale: transforms.plane2Scale,
          pivot: plane2ScaleAlignment,
        ),
      );
    }
  }

  @override
  bool shouldRelayout(covariant _ThreePlaneParallaxFlowDelegate oldDelegate) =>
      false;

  @override
  bool shouldRepaint(covariant _ThreePlaneParallaxFlowDelegate oldDelegate) {
    return oldDelegate.scrollOffsetListenable != scrollOffsetListenable ||
        oldDelegate.relOffsetXListenable != relOffsetXListenable ||
        oldDelegate.pointerListenable != pointerListenable ||
        oldDelegate.viewportWidthOverride != viewportWidthOverride ||
        oldDelegate.reduceMotion != reduceMotion ||
        oldDelegate.plane2ScaleAlignment != plane2ScaleAlignment;
  }
}

/// 120Hz ProMotion GPU-composited Three-Plane Parallax Hero engine.
///
/// Renders [plane0] (backdrop), [plane1] (mid-ground metadata/actions), and
/// [plane2] (foreground ClearLogo) inside isolated [RepaintBoundary] layers
/// driven strictly by a custom [FlowDelegate] paint-phase transform — ZERO
/// `setState`, ZERO widget rebuilds, and ZERO layout passes during scroll,
/// horizontal swipe, or mouse hover sweeps.
class ThreePlaneParallaxHero extends StatefulWidget {
  /// Plane 0: Clean textless 16:9 backdrop layer (with feathered scrims).
  final Widget plane0;

  /// Plane 1: Mid-ground metadata, badges, synopsis, and interactive CTAs.
  final Widget plane1;

  /// Plane 2: Floating foreground Transparent PNG ClearLogo layer.
  final Widget plane2;

  /// Optional external vertical scroll offset listenable (preserves negative
  /// overscroll for pull-down rubber-band stretch `1.08 -> 1.18`). When null,
  /// automatically binds to the nearest enclosing [Scrollable] position.
  final ValueListenable<double>? scrollOffsetListenable;

  /// Optional horizontal relative offset listenable (e.g. PageView / carousel
  /// delta in logical px relative to viewport center).
  final ValueListenable<double>? relOffsetXListenable;

  /// Optional explicit viewport width used to normalize [relOffsetXListenable].
  /// Defaults to the hero widget's own laid-out width.
  final double? viewportWidth;

  /// Enables damped spring pointer parallax via [MouseRegion].
  final bool enablePointerParallax;

  /// Whether [plane2] participates in hit-testing. Defaults to `false` so
  /// foreground ClearLogos never intercept clicks on Plane 1 buttons.
  final bool plane2Interactive;

  /// Pivot alignment for Plane 2's horizontal center bloom scale (`0.90 -> 1.0`).
  final Alignment plane2ScaleAlignment;

  /// Clip behavior applied to the GPU [Flow] container (defaults to
  /// [Clip.hardEdge] so the overscaled `>= 1.08` Plane 0 never bleeds outside).
  final Clip clipBehavior;

  /// Optional external pointer listenable observer (primarily for diagnostics
  /// or testing); receives the damped normalized pointer vector `(-1..1)`.
  final ValueNotifier<Offset>? debugPointerNotifier;

  const ThreePlaneParallaxHero({
    super.key,
    required this.plane0,
    required this.plane1,
    required this.plane2,
    this.scrollOffsetListenable,
    this.relOffsetXListenable,
    this.viewportWidth,
    this.enablePointerParallax = true,
    this.plane2Interactive = false,
    this.plane2ScaleAlignment = Alignment.center,
    this.clipBehavior = Clip.hardEdge,
    this.debugPointerNotifier,
  });

  /// Returns the damped normalized pointer listenable from the nearest
  /// enclosing [ThreePlaneParallaxHero], or `null` if none is present.
  static ValueListenable<Offset>? pointerListenableOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_ThreePlaneParallaxScope>()
        ?.pointerListenable;
  }

  @override
  State<ThreePlaneParallaxHero> createState() => _ThreePlaneParallaxHeroState();
}

class _ThreePlaneParallaxHeroState extends State<ThreePlaneParallaxHero>
    with SingleTickerProviderStateMixin {
  static const double _springLambda = 14.0;
  static const double _settleThreshold = 0.002;

  final ValueNotifier<double> _autoScrollOffset = ValueNotifier<double>(0.0);
  late ValueNotifier<Offset> _pointerNorm;
  bool _ownsPointerNotifier = true;

  ScrollPosition? _boundScrollPosition;
  Offset _targetPointer = Offset.zero;
  Ticker? _springTicker;
  Duration _lastTickElapsed = Duration.zero;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _ownsPointerNotifier = widget.debugPointerNotifier == null;
    _pointerNorm = widget.debugPointerNotifier ?? ValueNotifier<Offset>(Offset.zero);
    _springTicker = createTicker(_onSpringTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion != disableAnimations) {
      _reduceMotion = disableAnimations;
      if (_reduceMotion) {
        _stopSpring();
        _targetPointer = Offset.zero;
        if (_pointerNorm.value != Offset.zero) {
          _pointerNorm.value = Offset.zero;
        }
      }
    }
    _syncAutoScrollBinding();
  }

  @override
  void didUpdateWidget(covariant ThreePlaneParallaxHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.debugPointerNotifier != widget.debugPointerNotifier) {
      final previousValue = _pointerNorm.value;
      if (_ownsPointerNotifier) {
        _pointerNorm.dispose();
      }
      _ownsPointerNotifier = widget.debugPointerNotifier == null;
      _pointerNorm =
          widget.debugPointerNotifier ?? ValueNotifier<Offset>(previousValue);
    }
    if (oldWidget.scrollOffsetListenable != widget.scrollOffsetListenable) {
      _syncAutoScrollBinding();
    }
    if (oldWidget.enablePointerParallax && !widget.enablePointerParallax) {
      _setTargetPointer(Offset.zero);
    }
  }

  void _syncAutoScrollBinding() {
    if (widget.scrollOffsetListenable != null) {
      _detachScrollPosition();
      return;
    }
    final nextPos = Scrollable.maybeOf(context)?.position;
    if (identical(_boundScrollPosition, nextPos)) return;
    _detachScrollPosition();
    _boundScrollPosition = nextPos;
    if (nextPos != null) {
      nextPos.addListener(_onAutoScrollChanged);
      if (nextPos.hasPixels && nextPos.pixels.isFinite) {
        _autoScrollOffset.value = nextPos.pixels;
      }
    }
  }

  void _detachScrollPosition() {
    final pos = _boundScrollPosition;
    if (pos != null) {
      pos.removeListener(_onAutoScrollChanged);
      _boundScrollPosition = null;
    }
  }

  void _onAutoScrollChanged() {
    final pos = _boundScrollPosition;
    if (pos == null || !pos.hasPixels) return;
    final pixels = pos.pixels;
    if (pixels.isFinite && _autoScrollOffset.value != pixels) {
      _autoScrollOffset.value = pixels;
    }
  }

  void _handlePointerHover(PointerHoverEvent event) {
    if (_reduceMotion || !widget.enablePointerParallax) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final size = box.size;
    if (size.width <= 0.0 || size.height <= 0.0) return;
    final nx = ((event.localPosition.dx / size.width) * 2.0 - 1.0).clamp(-1.0, 1.0);
    final ny = ((event.localPosition.dy / size.height) * 2.0 - 1.0).clamp(-1.0, 1.0);
    _setTargetPointer(Offset(nx, ny));
  }

  void _handlePointerExit(PointerExitEvent event) {
    _setTargetPointer(Offset.zero);
  }

  void _setTargetPointer(Offset target) {
    _targetPointer = target;
    if (_reduceMotion) {
      _stopSpring();
      if (_pointerNorm.value != Offset.zero) {
        _pointerNorm.value = Offset.zero;
      }
      return;
    }
    if ((_pointerNorm.value - _targetPointer).distance <= _settleThreshold) {
      _pointerNorm.value = _targetPointer;
      _stopSpring();
      return;
    }
    final ticker = _springTicker;
    if (ticker != null && !ticker.isActive) {
      _lastTickElapsed = Duration.zero;
      ticker.start();
    }
  }

  void _stopSpring() {
    final ticker = _springTicker;
    if (ticker != null && ticker.isActive) {
      ticker.stop();
    }
    _lastTickElapsed = Duration.zero;
  }

  void _onSpringTick(Duration elapsed) {
    if (_reduceMotion) {
      _stopSpring();
      if (_pointerNorm.value != Offset.zero) {
        _pointerNorm.value = Offset.zero;
      }
      return;
    }
    final double dt;
    if (_lastTickElapsed == Duration.zero) {
      dt = 1.0 / 120.0;
    } else {
      final deltaUs = (elapsed - _lastTickElapsed).inMicroseconds;
      dt = (deltaUs / 1000000.0).clamp(1.0 / 240.0, 1.0 / 20.0);
    }
    _lastTickElapsed = elapsed;

    final k = 1.0 - math.exp(-_springLambda * dt);
    final cur = _pointerNorm.value;
    final next = Offset(
      cur.dx + (_targetPointer.dx - cur.dx) * k,
      cur.dy + (_targetPointer.dy - cur.dy) * k,
    );

    if ((next - _targetPointer).distance <= _settleThreshold) {
      _pointerNorm.value = _targetPointer;
      _stopSpring();
    } else {
      _pointerNorm.value = next;
    }
  }

  @override
  void dispose() {
    _detachScrollPosition();
    _springTicker?.dispose();
    _autoScrollOffset.dispose();
    if (_ownsPointerNotifier) {
      _pointerNorm.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveScroll = widget.scrollOffsetListenable ?? _autoScrollOffset;
    final flow = Flow(
      clipBehavior: widget.clipBehavior,
      delegate: _ThreePlaneParallaxFlowDelegate(
        scrollOffsetListenable: effectiveScroll,
        relOffsetXListenable: widget.relOffsetXListenable,
        pointerListenable: _pointerNorm,
        viewportWidthOverride: widget.viewportWidth,
        reduceMotion: _reduceMotion,
        plane2ScaleAlignment: widget.plane2ScaleAlignment,
      ),
      children: <Widget>[
        RepaintBoundary(child: widget.plane0),
        RepaintBoundary(child: widget.plane1),
        RepaintBoundary(
          child: IgnorePointer(
            ignoring: !widget.plane2Interactive,
            child: widget.plane2,
          ),
        ),
      ],
    );

    return _ThreePlaneParallaxScope(
      pointerListenable: _pointerNorm,
      child: MouseRegion(
        opaque: false,
        onHover: _handlePointerHover,
        onExit: _handlePointerExit,
        child: flow,
      ),
    );
  }
}

// =============================================================================
// 3. Progressive 0ms -> 200ms Cross-Dissolve Transparent PNG ClearLogo Title
// =============================================================================

/// Renders a pixel-verified, auto-trimmed Transparent PNG ClearLogo with a
/// live hover-reactive optical drop shadow (`blur 14 -> 28`, `offsetY 5 -> 16`),
/// or falls back seamlessly to [fallbackTitleBuilder] at 0ms.
///
/// Cache lifecycle:
/// - **0ms synchronous hit**: Calls `service.peekCached(title, year)` inside
///   `initState()` so Home -> Detail navigation displays the exact trimmed PNG
///   ClearLogo on frame 0 with zero flash and zero duplicate network requests.
/// - **200ms progressive cross-dissolve**: When not yet cached, renders the
///   crisp editorial fallback immediately, resolves asynchronously via
///   [StylizedClearLogoService.resolveHeroArtwork] (skipped for private sites),
///   and smoothly cross-dissolves (`200ms`, or `Duration.zero` under Reduce
///   Motion) on arrival.
class StylizedClearLogoTitle extends StatefulWidget {
  final String title;
  final String year;
  final bool preferTv;
  final bool isPrivate;
  final WidgetBuilder fallbackTitleBuilder;
  final double maxLogoHeight;
  final double maxLogoWidth;
  final AlignmentGeometry alignment;
  final StylizedClearLogoService? service;
  final ValueListenable<Offset>? pointerListenable;
  final TmdbConfig? tmdbConfig;
  final bool allowNetworkResolve;

  const StylizedClearLogoTitle({
    super.key,
    required this.title,
    this.year = '',
    this.preferTv = false,
    this.isPrivate = false,
    required this.fallbackTitleBuilder,
    this.maxLogoHeight = 68.0,
    this.maxLogoWidth = 320.0,
    this.alignment = Alignment.centerLeft,
    this.service,
    this.pointerListenable,
    this.tmdbConfig,
    this.allowNetworkResolve = true,
  });

  @override
  State<StylizedClearLogoTitle> createState() => _StylizedClearLogoTitleState();
}

class _StylizedClearLogoTitleState extends State<StylizedClearLogoTitle> {
  static final ValueNotifier<Offset> _staticZeroPointer =
      ValueNotifier<Offset>(Offset.zero);

  Uint8List? _logoBytes;
  String _logoCacheKey = '';
  int _requestToken = 0;

  StylizedClearLogoService get _service =>
      widget.service ?? StylizedClearLogoService.instance;

  @override
  void initState() {
    super.initState();
    _service.revision.addListener(_onServiceRevision);
    _syncFromCacheOrResolve();
  }

  @override
  void didUpdateWidget(covariant StylizedClearLogoTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldService = oldWidget.service ?? StylizedClearLogoService.instance;
    final newService = _service;
    if (!identical(oldService, newService)) {
      oldService.revision.removeListener(_onServiceRevision);
      newService.revision.addListener(_onServiceRevision);
    }
    if (oldWidget.title.trim() != widget.title.trim() ||
        oldWidget.year.trim() != widget.year.trim() ||
        oldWidget.preferTv != widget.preferTv ||
        oldWidget.isPrivate != widget.isPrivate ||
        !identical(oldService, newService)) {
      _logoBytes = null;
      _logoCacheKey = '';
      _syncFromCacheOrResolve();
    }
  }

  @override
  void dispose() {
    _service.revision.removeListener(_onServiceRevision);
    super.dispose();
  }

  void _onServiceRevision() {
    if (!mounted || widget.isPrivate || widget.title.trim().isEmpty) return;
    final cached = _service.peekCached(
      title: widget.title,
      year: widget.year,
    );
    if (cached != null && cached.hasClearLogo) {
      _applyArtwork(cached, token: _requestToken);
    }
  }

  void _syncFromCacheOrResolve() {
    final token = ++_requestToken;
    if (widget.isPrivate || widget.title.trim().isEmpty) {
      _logoBytes = null;
      _logoCacheKey = '';
      return;
    }

    // 0ms synchronous cache hit (shared between Home Hero & Detail Hero).
    final cached = _service.peekCached(
      title: widget.title,
      year: widget.year,
    );
    if (cached != null && cached.hasClearLogo) {
      final bytes = cached.clearLogoPngBytes;
      if (bytes != null && bytes.isNotEmpty) {
        _logoBytes = bytes;
        _logoCacheKey = cached.cacheKey;
        return;
      }
      if (cached.clearLogoDiskPath.isNotEmpty) {
        unawaited(_loadDiskLogoBytes(cached.clearLogoDiskPath, cached.cacheKey, token));
        return;
      }
    }

    if (!widget.allowNetworkResolve) return;

    unawaited(
      _service
          .resolveHeroArtwork(
            title: widget.title,
            year: widget.year,
            preferTv: widget.preferTv,
            isPrivate: widget.isPrivate,
            tmdbConfig: widget.tmdbConfig,
            onPartialUpdate: (partial) {
              if (!mounted || token != _requestToken) return;
              if (partial.hasClearLogo) {
                _applyArtwork(partial, token: token);
              }
            },
          )
          .then((resolved) {
            if (!mounted || token != _requestToken || resolved == null) return;
            if (resolved.hasClearLogo) {
              _applyArtwork(resolved, token: token);
            }
          })
          .catchError((Object _) {}),
    );
  }

  Future<void> _loadDiskLogoBytes(
    String diskPath,
    String cacheKey,
    int token,
  ) async {
    try {
      final file = File(diskPath);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      if (!mounted || token != _requestToken || bytes.isEmpty) return;
      if (!identical(_logoBytes, bytes)) {
        setState(() {
          _logoBytes = bytes;
          _logoCacheKey = cacheKey;
        });
      }
    } catch (_) {}
  }

  void _applyArtwork(StylizedHeroArtwork art, {required int token}) {
    if (!mounted || token != _requestToken) return;
    final bytes = art.clearLogoPngBytes;
    if (bytes != null && bytes.isNotEmpty) {
      if (!identical(_logoBytes, bytes)) {
        setState(() {
          _logoBytes = bytes;
          _logoCacheKey = art.cacheKey;
        });
      }
      return;
    }
    if (art.clearLogoDiskPath.isNotEmpty) {
      unawaited(_loadDiskLogoBytes(art.clearLogoDiskPath, art.cacheKey, token));
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final effectivePointer = widget.pointerListenable ??
        ThreePlaneParallaxHero.pointerListenableOf(context) ??
        _staticZeroPointer;
    final bytes = _logoBytes;

    final Widget activeChild;
    if (bytes != null && bytes.isNotEmpty) {
      activeChild = _OpticalClearLogoImage(
        key: ValueKey<String>(
          'stylized-clearlogo-${_logoCacheKey.isNotEmpty ? _logoCacheKey : widget.title}',
        ),
        title: widget.title,
        pngBytes: bytes,
        maxLogoHeight: widget.maxLogoHeight,
        maxLogoWidth: widget.maxLogoWidth,
        alignment: widget.alignment,
        pointerListenable: effectivePointer,
        reduceMotion: reduceMotion,
        fallbackTitleBuilder: widget.fallbackTitleBuilder,
      );
    } else {
      activeChild = KeyedSubtree(
        key: ValueKey<String>('stylized-fallback-${widget.title}'),
        child: widget.fallbackTitleBuilder(context),
      );
    }

    return AnimatedSwitcher(
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) {
        return Stack(
          alignment: widget.alignment,
          clipBehavior: Clip.none,
          children: <Widget>[
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        );
      },
      child: activeChild,
    );
  }
}

/// Renders a trimmed Transparent PNG ClearLogo paired with a pointer-reactive
/// blurred silhouette drop shadow (`blurRadius: 14 -> 28`, `offsetY: 5 -> 16`)
/// driven exclusively by [pointerListenable] without rebuilding ancestors.
class _OpticalClearLogoImage extends StatelessWidget {
  final String title;
  final Uint8List pngBytes;
  final double maxLogoHeight;
  final double maxLogoWidth;
  final AlignmentGeometry alignment;
  final ValueListenable<Offset> pointerListenable;
  final bool reduceMotion;
  final WidgetBuilder fallbackTitleBuilder;

  const _OpticalClearLogoImage({
    super.key,
    required this.title,
    required this.pngBytes,
    required this.maxLogoHeight,
    required this.maxLogoWidth,
    required this.alignment,
    required this.pointerListenable,
    required this.reduceMotion,
    required this.fallbackTitleBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final foregroundImage = Image.memory(
      pngBytes,
      fit: BoxFit.contain,
      alignment: alignment,
      filterQuality: FilterQuality.high,
      gaplessPlayback: true,
      isAntiAlias: true,
      errorBuilder: (ctx, _, __) => fallbackTitleBuilder(ctx),
    );
    final shadowSourceImage = Image.memory(
      pngBytes,
      fit: BoxFit.contain,
      alignment: alignment,
      filterQuality: FilterQuality.low,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );

    return Semantics(
      label: title,
      header: true,
      image: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: maxLogoHeight,
          maxWidth: maxLogoWidth,
        ),
        child: Align(
          alignment: alignment,
          widthFactor: 1.0,
          heightFactor: 1.0,
          child: ValueListenableBuilder<Offset>(
            valueListenable: pointerListenable,
            builder: (context, pointerNorm, child) {
              final shadow = ThreePlaneParallaxMath.opticalShadowForPointer(
                pointerNorm,
                reduceMotion: reduceMotion,
              );
              final sigma = shadow.blurRadius * 0.45;
              return Stack(
                clipBehavior: Clip.none,
                alignment: alignment,
                children: <Widget>[
                  Transform.translate(
                    offset: Offset(0.0, shadow.offsetY),
                    child: ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                        sigmaX: sigma,
                        sigmaY: sigma,
                        tileMode: ui.TileMode.decal,
                      ),
                      child: ColorFiltered(
                        colorFilter: const ui.ColorFilter.mode(
                          Color(0xA6000000),
                          ui.BlendMode.srcIn,
                        ),
                        child: shadowSourceImage,
                      ),
                    ),
                  ),
                  child!,
                ],
              );
            },
            child: foregroundImage,
          ),
        ),
      ),
    );
  }
}
