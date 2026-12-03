// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/ui/poster_expand_route.dart';

void main() {
  for (final solidFade in [false, true]) {
    testWidgets(
        'card back gesture tracks, cancels and returns to the scrolled source (solid=$solidFade)',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final cover = MemoryImage(
          File('test/fixtures/harmony_art/bunny.png').readAsBytesSync());
      late PosterExpandRoute<void> route;
      late BuildContext origin;
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        home: Scaffold(
            body: ListView.builder(
          controller: scroll,
          itemExtent: 150,
          itemCount: 40,
          itemBuilder: (_, index) => Builder(
            key: ValueKey('item-$index'),
            builder: (context) => GestureDetector(
                onTap: () {
                  origin = context;
                  route = PosterExpandRoute<void>(
                    harmony: true,
                    solidFade: solidFade,
                    initialSourceRect: PosterExpandRoute.captureRect(context)!,
                    sourceRectResolver: () =>
                        PosterExpandRoute.captureRect(context),
                    paintedPoster: PosterExpandRoute.paintedCoverOf(context),
                    builder: (_) =>
                        Scaffold(body: Center(child: Text('Film $index'))),
                  );
                  Navigator.of(context).push(route);
                },
                child: index == 12
                    ? Image(image: cover, fit: BoxFit.cover)
                    : ColoredBox(
                        color: index.isEven ? Colors.green : Colors.blue)),
          ),
        )),
      ));
      scroll.jumpTo(1623);
      await tester.pump();
      final card = find.byKey(const ValueKey('item-12'));
      await tester.runAsync(() => precacheImage(cover, tester.element(card)));
      await tester.pump();
      final start = tester.getRect(card);
      await tester.tap(card);
      await tester.pump();
      expect(route.paintedPoster, same(cover));
      await tester.pumpAndSettle();
      expect(find.text('Film 12'), findsOneWidget);

      final cancel = await tester.startGesture(const Offset(3, 320));
      await cancel.moveBy(const Offset(24, 0));
      await tester.pump();
      await cancel.moveBy(const Offset(55, 0));
      await tester.pump();
      expect(route.animation!.value, inExclusiveRange(.70, .92));
      if (!solidFade) {
        expect(find.byKey(const Key('poster-expand-transition-stage')),
            findsOneWidget);
      }
      await cancel.up();
      await tester.pumpAndSettle();
      expect(route.isCurrent, isTrue);
      expect(route.animation!.value, 1);
      expect(nav.currentState!.userGestureInProgress, isFalse);

      final pop = await tester.startGesture(const Offset(3, 320));
      await pop.moveBy(const Offset(24, 0));
      await tester.pump();
      await pop.moveBy(const Offset(179, 0));
      await tester.pump();
      expect(route.animation!.value, lessThan(.5));
      await pop.up();
      await tester.pumpAndSettle();
      expect(nav.currentState!.canPop(), isFalse);
      expect(origin.mounted, isTrue);
      expect(scroll.offset, 1623);
      expect(tester.getRect(card), start);
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.text('Film 12'), findsOneWidget);
      expect(route.isCurrent, isTrue);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(nav.currentState!.canPop(), isFalse);
    });
  }
}
