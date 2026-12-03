// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/ui/ohos_hero_artwork.dart';

const _site =
    CmsSite(key: 'library', name: '测试', type: 1, api: 'emby://private/test');
const _video = CmsVideo(
    id: '101',
    title: '星际漫游记',
    year: '2026',
    area: '太空',
    remarks: '测试剧集',
    description: '探险队启程前往陌生的星球。');

Future<void> _mount(WidgetTester tester, Size size,
    {bool tv = false,
    double scale = 1,
    Brightness brightness = Brightness.dark,
    required VoidCallback play}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: Builder(
        builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                  body: SingleChildScrollView(
                      child: Column(children: [
                OhosFeaturedHero(
                    site: _site,
                    video: _video,
                    tv: tv,
                    backdropResolved: true,
                    onOpen: () {},
                    onChangeSource: () {},
                    onPlay: play,
                    playLabel: '继续观看 · 第5集'),
                const SizedBox(height: 250, child: Text('下一排')),
              ]))),
            )),
  ));
  await tester.pump();
}

void main() {
  for (final (name, size, fraction) in [
    ('portrait phone', const Size(390, 844), .73),
    ('tablet', const Size(1100, 760), .80),
    ('split convertible', const Size(640, 800), .80),
    ('TV', const Size(1920, 1080), .82),
  ]) {
    testWidgets(
        '$name hero reaches both edges, leaves the next row and has one reachable primary action',
        (tester) async {
      var played = 0;
      await _mount(tester, size, tv: name == 'TV', play: () => played++);
      final stage = tester
          .getRect(find.byKey(const ValueKey('ohos-immersive-hero-stage')));
      expect(stage.left, 0);
      expect(stage.top, 0);
      expect(stage.right, size.width);
      expect(stage.bottom, closeTo(size.height * fraction, 1));
      expect(tester.getTopLeft(find.text('下一排')).dy, lessThan(size.height));
      final primary = find.byKey(const ValueKey('ohos-home-play'));
      expect(primary.hitTestable(), findsOneWidget);
      expect(stage.contains(tester.getCenter(primary)), isTrue);
      expect(find.text('星际漫游记'), findsOneWidget);
      expect(find.text('继续观看 · 第5集'), findsOneWidget);
      await tester.tap(primary);
      await tester.pump();
      expect(played, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'short narrow windows and accessibility text preserve the title and actions in the page',
      (tester) async {
    var played = 0;
    for (final brightness in [Brightness.light, Brightness.dark]) {
      await _mount(tester, const Size(320, 360),
          scale: 2, brightness: brightness, play: () => played++);
      final stage = tester.getRect(find.byType(OhosFeaturedHero));
      final title = tester.getRect(find.text('星际漫游记'));
      final actions =
          tester.getRect(find.byKey(const ValueKey('ohos-hero-actions')));
      expect(title.top - stage.top, greaterThanOrEqualTo(72));
      expect(title.bottom, lessThanOrEqualTo(actions.top));
      expect(actions.bottom, lessThanOrEqualTo(stage.bottom));
      for (final target in [
        find.byKey(const ValueKey('ohos-home-play')),
        find.text('详情'),
        find.text('换源')
      ]) {
        await tester.ensureVisible(target);
        expect(target.hitTestable(), findsOneWidget);
      }
      await tester.ensureVisible(find.byKey(const ValueKey('ohos-home-play')));
      await tester.tap(find.byKey(const ValueKey('ohos-home-play')));
      expect(tester.takeException(), isNull);
    }
    expect(played, 2);
  });
}
