// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/ohos_runtime.dart';
import 'ohos_dock_layout.dart';

bool ohosInteractiveMaterials(BuildContext context) =>
    OhosRuntime.supportsInteractiveMaterials &&
    !MediaQuery.disableAnimationsOf(context) &&
    !MediaQuery.highContrastOf(context);

const _harmonyFont = 'HarmonyOS Sans';
const _harmonyFallback = ['HarmonyOS Sans SC', 'sans-serif'];

String ohosPlayLabel(WatchHistoryEntry? bookmark) {
  if (bookmark == null || bookmark.resumePosition <= 0) return '播放';
  final episode = bookmark.episode.trim();
  if (episode.isEmpty || episode == '正片') return '继续观看';
  final number =
      RegExp(r'^(?:第\s*|EP\s*)?0*(\d+)\s*(?:集|话)?$', caseSensitive: false)
          .firstMatch(episode);
  return '继续观看 · ${number == null ? episode : '第${number[1]}集'}';
}

/// A single shared indicator moves between the four destinations. API 12 and
/// reduced motion use the same layout and switch selection immediately.
class OhosMobileNavigation extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onHomeReselect;
  final ValueChanged<int>? onLongPress;

  const OhosMobileNavigation({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required this.onHomeReselect,
    this.onLongPress,
  });

  static const _symbolKeys = ['home', 'live', 'library', 'settings'];
  static const destinations = [
    (Icons.home_outlined, Icons.home_rounded, '首页'),
    (Icons.live_tv_outlined, Icons.live_tv_rounded, '直播'),
    (Icons.video_library_outlined, Icons.video_library_rounded, '片库'),
    (Icons.settings_outlined, Icons.settings_rounded, '设置'),
  ];

  /// Window coordinates shared with the shell's end-of-list clearance.
  static Rect rectFor(MediaQueryData media, {double? width}) {
    final window = Size(width ?? media.size.width, media.size.height);
    final scaledLabel = media.textScaler.scale(12);
    // All four localized destinations have two ideographs. Allow their
    // actual text scale to grow the slots without stretching across a tablet.
    final count = destinations.length;
    final slot =
        math.max(window.width < 600 ? 68.0 : 80.0, scaledLabel * 2 + 20);
    return ohosDockRect(
      window: window,
      safePadding: media.padding,
      displayFeatures: media.displayFeatures,
      height: math.max(56, (40 + scaledLabel * 1.2).ceilToDouble()),
      maxWidth: math.min(440, slot * count + 12),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final contrast = media.highContrast;
    final dynamicMaterial = ohosInteractiveMaterials(context);
    final active = contrast
        ? (dark ? Colors.black : Colors.white)
        : (dark ? const Color(0xFFB8DAFF) : const Color(0xFF124E89));
    final normal = contrast
        ? (dark ? Colors.white : Colors.black)
        : (dark ? const Color(0xFFD0D6DE) : const Color(0xFF414C58));
    final selection = contrast
        ? (dark ? Colors.white : const Color(0xFF152538))
        : (dark ? const Color(0xFF2D435B) : const Color(0xFFDDEAF8));
    final base = dark ? const Color(0xFF1B2027) : const Color(0xFFF7F8FA);
    final edge = contrast
        ? (dark ? Colors.white : Colors.black)
        : (dark ? const Color(0x55D8E4EF) : const Color(0x350F1A28));

    return LayoutBuilder(builder: (context, box) {
      final width = box.hasBoundedWidth ? box.maxWidth : media.size.width;
      final rect = rectFor(media, width: width);
      if (rect.isEmpty) return const SizedBox.shrink();
      // Preserve 48dp targets in narrow foldable panes whenever the pane
      // itself can accommodate four of them.
      final inset = ((rect.width - destinations.length * 48) / 2)
          .clamp(0.0, 6.0)
          .toDouble();
      final slot = (rect.width - 2 * inset) / destinations.length;
      final shape = RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(rect.height / 2),
        side: BorderSide(color: edge, width: contrast ? 1.5 : 1),
      );
      final deck = Material(
        color:
            dynamicMaterial ? base.withValues(alpha: dark ? .91 : .94) : base,
        shape: shape,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Stack(fit: StackFit.expand, children: [
            AnimatedPositionedDirectional(
              key: const ValueKey('ohos-nav-indicator'),
              start: selectedIndex * slot + 2,
              top: 4,
              bottom: 4,
              width: math.max(0, slot - 4),
              duration: dynamicMaterial
                  ? const Duration(milliseconds: 240)
                  : Duration.zero,
              curve: Curves.easeOutCubic,
              child: DecoratedBox(
                  decoration: ShapeDecoration(
                color: selection,
                shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(rect.height / 2)),
              )),
            ),
            Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (index, item) in destinations.indexed)
                Expanded(
                    child: Semantics(
                  selected: index == selectedIndex,
                  button: true,
                  label: item.$3,
                  child: InkWell(
                    key: ValueKey('ohos-nav-$index'),
                    customBorder: const StadiumBorder(),
                    splashFactory:
                        dynamicMaterial ? null : NoSplash.splashFactory,
                    onTap: () {
                      if (index == 0 && selectedIndex == 0) {
                        onHomeReselect();
                      } else {
                        onSelect(index);
                      }
                    },
                    onLongPress:
                        onLongPress == null ? null : () => onLongPress!(index),
                    child: ExcludeSemantics(
                        child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (OhosRuntime.deviceProfile
                                .navigationSymbols[_symbolKeys[index]]
                            case final int scalar)
                          Text(String.fromCharCode(scalar),
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(
                                  fontFamily: 'HM Symbol',
                                  fontSize: 22,
                                  height: 1,
                                  color:
                                      index == selectedIndex ? active : normal))
                        else
                          Icon(index == selectedIndex ? item.$2 : item.$1,
                              size: 22,
                              color: index == selectedIndex ? active : normal),
                        const SizedBox(height: 2),
                        Flexible(
                            child: Text(item.$3,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontFamily: _harmonyFont,
                                    fontFamilyFallback: _harmonyFallback,
                                    fontSize: 12,
                                    height: 1.2,
                                    fontWeight: index == selectedIndex
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: index == selectedIndex
                                        ? active
                                        : normal))),
                      ],
                    )),
                  ),
                )),
            ]),
          ]),
        ),
      );
      // Only the clipped capsule participates in hit testing. The full-width
      // positioning Stack and the gap above the system gesture area stay clear.
      return SizedBox(
        width: width,
        height: media.size.height - rect.top,
        child: Stack(children: [
          Positioned(
            left: rect.left,
            bottom: media.size.height - rect.bottom,
            width: rect.width,
            height: rect.height,
            child: PhysicalShape(
              key: const ValueKey('ohos-floating-dock'),
              clipper: ShapeBorderClipper(shape: shape),
              clipBehavior: Clip.antiAlias,
              elevation: contrast ? 0 : 3,
              color: Colors.transparent,
              shadowColor: dark ? Colors.black : const Color(0x88323C4B),
              child: dynamicMaterial
                  ? BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                      child: deck)
                  : deck,
            ),
          ),
        ]),
      );
    });
  }
}

/// Tap, keyboard activation and semantics all use the same button callback.
/// Only the bounded button surface repaints as the pointer moves.
class OhosPlayButton extends StatefulWidget {
  final String label;
  final String title;
  final VoidCallback onPressed;
  final bool expand;
  const OhosPlayButton(
      {super.key,
      required this.label,
      required this.title,
      required this.onPressed,
      this.expand = false});

  @override
  State<OhosPlayButton> createState() => _OhosPlayButtonState();
}

class _OhosPlayButtonState extends State<OhosPlayButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _light;
  final _anchor = ValueNotifier(Alignment.center);
  int? _pointer;

  @override
  void initState() {
    super.initState();
    _light = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 90),
        reverseDuration: const Duration(milliseconds: 190));
  }

  @override
  void dispose() {
    _anchor.dispose();
    _light.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = ohosInteractiveMaterials(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFF121820) : Colors.white;
    final base = dark ? const Color(0xFFE9F2FF) : const Color(0xFF164F89);
    return RepaintBoundary(child: LayoutBuilder(builder: (context, box) {
      final body = TextButton.icon(
        onPressed: widget.onPressed,
        style: TextButton.styleFrom(
          foregroundColor: ink,
          splashFactory: motion ? null : NoSplash.splashFactory,
          backgroundColor: Colors.transparent,
          minimumSize: Size(
              widget.expand && box.maxWidth.isFinite ? box.maxWidth : 112, 50),
          padding: const EdgeInsets.symmetric(horizontal: 22),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(
              fontFamily: _harmonyFont,
              fontFamilyFallback: _harmonyFallback,
              fontSize: 16,
              fontWeight: FontWeight.w700),
        ),
        icon: const Icon(Icons.play_arrow_rounded, size: 23),
        label: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
      return Semantics(
          label: widget.title,
          child: Listener(
            onPointerDown: motion
                ? (event) {
                    if (_pointer != null) return;
                    _pointer = event.pointer;
                    _move(event.localPosition);
                    _light.forward();
                  }
                : null,
            onPointerMove: motion
                ? (event) {
                    if (event.pointer == _pointer) _move(event.localPosition);
                  }
                : null,
            onPointerUp: (event) => _release(event.pointer),
            onPointerCancel: (event) => _release(event.pointer),
            child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: ColoredBox(
                    color: base,
                    child: Stack(alignment: Alignment.center, children: [
                      if (motion)
                        Positioned.fill(
                            child: AnimatedBuilder(
                          animation: Listenable.merge([_light, _anchor]),
                          builder: (context, _) => DecoratedBox(
                            key: const ValueKey('ohos-play-light'),
                            decoration: BoxDecoration(
                                gradient: RadialGradient(
                              center: Alignment.lerp(Alignment.center,
                                  _anchor.value, _light.value)!,
                              radius: .9,
                              colors: [
                                Color.lerp(
                                    Colors.transparent,
                                    dark
                                        ? const Color(0xAA87C9FF)
                                        : const Color(0x997BBBF6),
                                    _light.value)!,
                                Colors.transparent
                              ],
                            )),
                          ),
                        )),
                      body,
                    ]))),
          ));
    }));
  }

  void _move(Offset local) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || box.size.isEmpty) return;
    _anchor.value = Alignment(
        (local.dx / box.size.width * 2 - 1).clamp(-1, 1).toDouble(),
        (local.dy / box.size.height * 2 - 1).clamp(-1, 1).toDouble());
  }

  void _release(int pointer) {
    if (_pointer != pointer) return;
    _pointer = null;
    _light.reverse();
  }
}

/// The still and continue-watching row drift by different bounded distances.
/// Grid tiles live outside this listener and scroll at their natural speed.
class OhosScrollLayer extends StatelessWidget {
  final ValueListenable<double> offset;
  final double distance;
  final Widget child;
  const OhosScrollLayer(
      {super.key,
      required this.offset,
      required this.distance,
      required this.child});

  @override
  Widget build(BuildContext context) {
    if (!ohosInteractiveMaterials(context)) return child;
    return ValueListenableBuilder<double>(
        valueListenable: offset,
        child: child,
        builder: (_, y, content) => Transform.translate(
              offset: Offset(
                  0, ui.lerpDouble(0, distance, (y / 240).clamp(0.0, 1.0))!),
              child: content,
            ));
  }
}
