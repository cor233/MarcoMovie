// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/ui/ohos_dock_layout.dart';
import 'package:marco_movie/ui/ohos_mobile_controls.dart';

ui.DisplayFeature feature(Rect bounds,
        [ui.DisplayFeatureType type = ui.DisplayFeatureType.hinge,
        ui.DisplayFeatureState state = ui.DisplayFeatureState.unknown]) =>
    ui.DisplayFeature(bounds: bounds, type: type, state: state);

void main() {
  Rect layout(Size size, List<ui.DisplayFeature> features,
          {EdgeInsets padding = EdgeInsets.zero}) =>
      ohosDockRect(
          window: size,
          safePadding: padding,
          height: 64,
          displayFeatures: features);

  test('dock uses the actual safe window, capped on large displays', () {
    const phone = Size(320, 568);
    const safe = EdgeInsets.fromLTRB(26, 40, 6, 34);
    final narrow = layout(phone, [], padding: safe);
    expect(narrow.left, greaterThan(safe.left));
    expect(narrow.right, lessThan(phone.width - safe.right));
    expect(narrow.bottom, lessThan(phone.height - safe.bottom));
    expect(narrow.width, greaterThanOrEqualTo(4 * 48));
    final large = layout(const Size(1366, 768), []);
    expect(large.width, 440);
    expect(large.center.dx, 683);
  });

  test('book and three-pane hinges leave all four targets in one pane', () {
    const book = Size(840, 900);
    final fold = feature(const Rect.fromLTWH(420, 0, 0, 900),
        ui.DisplayFeatureType.fold, ui.DisplayFeatureState.postureHalfOpened);
    final bookDock = layout(book, [fold]);
    expect(bookDock.width, greaterThanOrEqualTo(4 * 48));
    expect(bookDock.overlaps(fold.bounds.inflate(1)), isFalse);
    final flat = feature(fold.bounds, ui.DisplayFeatureType.fold,
        ui.DisplayFeatureState.postureFlat);
    expect(layout(book, [flat]), layout(book, []));

    const triple = Size(1500, 960);
    final a = feature(const Rect.fromLTWH(490, 0, 14, 960));
    final b = feature(const Rect.fromLTWH(996, 0, 14, 960));
    final dock = layout(triple, [b, a]);
    expect(dock, layout(triple, [a, b]));
    expect(dock.left, greaterThan(a.bounds.right));
    expect(dock.right, lessThan(b.bounds.left));
    expect(dock.width, 440);
  });

  test('tabletop and obstructed bottom rows stay reachable', () {
    const size = Size(640, 320);
    final tabletop = feature(const Rect.fromLTWH(0, 156, 640, 0),
        ui.DisplayFeatureType.fold, ui.DisplayFeatureState.postureHalfOpened);
    expect(layout(size, [tabletop]).top, greaterThan(tabletop.bounds.bottom));
    final bottomHinge = feature(const Rect.fromLTWH(0, 273, 640, 12));
    expect(
        layout(size, [bottomHinge]).bottom, lessThan(bottomHinge.bounds.top));
    final bottomCutout = feature(
        const Rect.fromLTWH(110, 265, 420, 55), ui.DisplayFeatureType.cutout);
    final raised = layout(size, [bottomCutout]);
    expect(raised.width, greaterThanOrEqualTo(4 * 48));
    expect(raised.bottom, lessThan(bottomCutout.bounds.top));
    // Hinges reported in another display section do not affect this window.
    expect(layout(size, [feature(const Rect.fromLTWH(1000, 0, 20, 800))]),
        layout(size, []));
  });

  testWidgets(
      'dock hit targets avoid folds and its surroundings pass taps to the page',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    var selected = 0;
    final pageTouches = <Offset>[];
    await tester.pumpWidget(MaterialApp(
        home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
                extendBody: true,
                body: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) =>
                        pageTouches.add(details.globalPosition),
                    child: const SizedBox.expand()),
                bottomNavigationBar: OhosMobileNavigation(
                    selectedIndex: selected,
                    onSelect: (i) => setState(() => selected = i),
                    onHomeReselect: () {})))));
    Finder nav(int i) => find.byKey(ValueKey('ohos-nav-$i'));
    await tester.tap(nav(2));
    await tester.pumpAndSettle();
    expect(selected, 2);

    final crease = feature(const Rect.fromLTWH(472, 0, 16, 820));
    tester.view.physicalSize = const Size(960, 820);
    tester.view.displayFeatures = [crease];
    await tester.pumpAndSettle();
    final slots = [for (var i = 0; i < 4; i++) tester.getRect(nav(i))];
    for (final slot in slots) {
      expect(slot.overlaps(crease.bounds), isFalse);
      expect(slot.width, greaterThanOrEqualTo(48));
      expect(slot.height, greaterThanOrEqualTo(48));
      expect(slot.bottom, lessThan(820 - 24));
    }
    expect(
        slots.last.center.dx < crease.bounds.left ||
            slots.first.center.dx > crease.bounds.right,
        isTrue);
    final capsule =
        tester.getRect(find.byKey(const ValueKey('ohos-floating-dock')));
    final surroundings = [
      Offset(capsule.left - 5, capsule.center.dy),
      Offset(capsule.right + 5, capsule.center.dy),
      // The unobstructed pane opposite the dock still receives page taps.
      Offset(960 - capsule.center.dx, capsule.center.dy),
      capsule.topLeft + const Offset(1, 1),
      Offset(capsule.center.dx, capsule.bottom + 4),
    ];
    for (final point in surroundings) {
      await tester.tapAt(point);
      await tester.pump();
    }
    expect(pageTouches, surroundings);
    expect(selected, 2);
    await tester.tap(nav(3));
    await tester.pumpAndSettle();
    expect(selected, 3);
    expect(pageTouches, surroundings);

    tester.view.physicalSize = const Size(375, 720);
    tester.view.displayFeatures = [];
    await tester.pumpAndSettle();
    expect(selected, 3);
    expect(
        tester.getCenter(find.byKey(const ValueKey('ohos-nav-indicator'))).dx,
        closeTo(tester.getCenter(nav(3)).dx, 1));
    expect(tester.takeException(), isNull);
  });
}
