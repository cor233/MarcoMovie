// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/widgets.dart';

/// Bounds in the full window's logical coordinates, including clearance from
/// system gestures, physical dividers and half-open folds.
Rect ohosDockRect({
  required Size window,
  required EdgeInsets safePadding,
  required List<DisplayFeature> displayFeatures,
  required double height,
  double maxWidth = 440,
}) {
  final safe = safePadding.deflateRect(Offset.zero & window);
  if (safe.isEmpty || height <= 0 || maxWidth <= 0) return Rect.zero;
  const sideGap = 12.0;
  const bottomGap = 8.0;
  const targetWidth = 4 * 48.0;
  final dockHeight = math.min(height, safe.height);
  final lowest = math.max(safe.top + dockHeight, safe.bottom - bottomGap);
  final obstacles = displayFeatures
      .where((feature) =>
          feature.bounds.shortestSide > 0 ||
          feature.type == DisplayFeatureType.hinge ||
          feature.state == DisplayFeatureState.postureHalfOpened)
      .map((feature) => feature.bounds.inflate(bottomGap))
      .where((bounds) => bounds.overlaps(safe))
      .toList()
    ..sort((a, b) => a.left.compareTo(b.left));

  // A tabletop fold or camera cutout near the bottom may leave insufficient
  // room below it. Try the next row directly above each such obstruction.
  final bottoms = <double>{
    lowest,
    for (final bounds in obstacles)
      if (bounds.top < lowest && bounds.top - dockHeight >= safe.top)
        bounds.top,
  }.toList()
    ..sort((a, b) => b.compareTo(a));

  Rect best = Rect.zero;
  for (final bottom in bottoms) {
    final top = bottom - dockHeight;
    Rect row = Rect.zero;
    void consider(double left, double right) {
      final span = right - left;
      if (span <= 0) return;
      // Relax margins first to preserve four touch targets in a narrow pane.
      final margin = ((span - targetWidth) / 2).clamp(0.0, sideGap);
      final width = math.min(maxWidth, span - 2 * margin);
      final center = (right + left) / 2;
      if (width > row.width ||
          (width == row.width &&
              (center - safe.center.dx).abs() <
                  (row.center.dx - safe.center.dx).abs())) {
        row = Rect.fromLTWH(center - width / 2, top, width, dockHeight);
      }
    }

    var left = safe.left;
    for (final bounds in obstacles) {
      if (bounds.bottom <= top || bounds.top >= bottom) continue;
      consider(left, math.min(bounds.left, safe.right));
      left = math.max(left, bounds.right);
    }
    consider(left, safe.right);
    if (row.width >= math.min(targetWidth, maxWidth)) return row;
    if (row.width > best.width) best = row;
  }
  return best;
}
