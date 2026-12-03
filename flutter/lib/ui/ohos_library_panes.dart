// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/material.dart';

/// Both pane slots keep their elements when a hinge or a split-window drag
/// crosses the breakpoint. In particular, a detail request or an episode
/// selection must survive a resize while the player route is on top.
class OhosLibraryPanes extends StatelessWidget {
  static const _minBrowserWidth = 280.0;
  static const _minDetailWidth = 320.0;

  final bool wide;
  final ({Rect browser, Rect detail})? bookPanes;
  final WidgetBuilder browser;
  final Widget? detail;
  final VoidCallback onCloseDetail;

  const OhosLibraryPanes({
    super.key,
    required this.wide,
    this.bookPanes,
    required this.browser,
    required this.detail,
    required this.onCloseDetail,
  });

  /// On a book-style fold use two real panels when both can fit their content.
  /// A flat, unobstructed crease does not partition the library.
  static ({Rect browser, Rect detail})? bookPanesFor(MediaQueryData media) {
    final window = Offset.zero & media.size;
    final creases = media.displayFeatures.where((feature) {
      final r = feature.bounds;
      return (feature.type == DisplayFeatureType.hinge ||
              (feature.type == DisplayFeatureType.fold &&
                  feature.state == DisplayFeatureState.postureHalfOpened)) &&
          r.height > r.width &&
          r.top <= media.viewPadding.top &&
          r.bottom >= window.bottom - media.viewPadding.bottom &&
          r.left > 0 &&
          r.right < window.right;
    }).map((feature) => Rect.fromLTRB(
        feature.bounds.left, 0, feature.bounds.right, window.height));
    final panels = DisplayFeatureSubScreen.subScreensInBounds(window, creases)
        .toList()
      ..sort((a, b) => a.left.compareTo(b.left));
    ({Rect browser, Rect detail})? best;
    for (var i = 1; i < panels.length; i++) {
      final left = panels[i - 1];
      final right = panels[i];
      if (left.width >= _minBrowserWidth &&
          right.width >= _minDetailWidth &&
          (best == null || right.width > best.detail.width)) {
        best = (browser: left, detail: right);
      }
    }
    return best;
  }

  static MediaQueryData _paneMedia(MediaQueryData media, Rect pane) {
    if (pane == (Offset.zero & media.size)) return media;
    final local = media.removeDisplayFeatures(pane);
    final gesture = media.systemGestureInsets;
    // Flutter adjusts padding and filters features, but retains their window
    // coordinates. A nested layout reads coordinates relative to its own pane.
    return local.copyWith(
      size: pane.size,
      systemGestureInsets: EdgeInsets.fromLTRB(
        math.max(0, gesture.left - pane.left),
        math.max(0, gesture.top - pane.top),
        math.max(0, gesture.right - (media.size.width - pane.right)),
        math.max(0, gesture.bottom - (media.size.height - pane.bottom)),
      ),
      displayFeatures: [
        for (final feature in local.displayFeatures)
          DisplayFeature(
            bounds: feature.bounds.intersect(pane).shift(-pane.topLeft),
            type: feature.type,
            state: feature.state,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return PopScope(
      canPop: detail == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && detail != null) onCloseDetail();
      },
      child: LayoutBuilder(builder: (context, constraints) {
        // An offstage route can retain its old constraints for the frame in
        // which the cover display takes over while the player is on top.
        final size = Size(
          math.min(constraints.maxWidth, media.size.width),
          math.min(constraints.maxHeight, media.size.height),
        );
        final split = bookPanes != null && bookPanes!.detail.right <= size.width
            ? bookPanes
            : null;
        final showBoth = split != null ||
            (wide && size.width >= _minBrowserWidth + 1 + _minDetailWidth);
        final left = split?.browser.width ??
            (showBoth
                ? (size.width * .38).clamp(_minBrowserWidth, 440.0).toDouble()
                : size.width);
        final right = split?.detail.width ??
            (showBoth ? size.width - left - 1 : size.width);
        final browserLeft = split?.browser.left ?? 0.0;
        final detailLeft = split?.detail.left ?? size.width - right;
        final showBrowser = showBoth || detail == null;
        return Stack(children: [
          Positioned(
            key: const ValueKey('ohos-library-browser'),
            top: 0,
            bottom: 0,
            left: browserLeft,
            width: left,
            child: Offstage(
              offstage: !showBrowser,
              child: ExcludeFocus(
                excluding: !showBrowser,
                child: MediaQuery(
                  data: _paneMedia(
                      media, Rect.fromLTWH(browserLeft, 0, left, size.height)),
                  child: Builder(builder: browser),
                ),
              ),
            ),
          ),
          if (showBoth && split == null)
            Positioned(
                left: left,
                top: 0,
                bottom: 0,
                width: 1,
                child: ColoredBox(color: Theme.of(context).dividerColor)),
          Positioned(
            key: const ValueKey('ohos-library-detail'),
            left: detailLeft,
            top: 0,
            bottom: 0,
            width: right,
            child: Offstage(
              offstage: !showBoth && detail == null,
              child: MediaQuery(
                data: _paneMedia(
                    media, Rect.fromLTWH(detailLeft, 0, right, size.height)),
                child: detail ?? const Center(child: Text('选择影片查看详情')),
              ),
            ),
          ),
        ]);
      }),
    );
  }
}
