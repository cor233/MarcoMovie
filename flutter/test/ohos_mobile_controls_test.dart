// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/main.dart';
import 'package:marco_movie/ui/onboarding/onboarding_prefs.dart';

import 'test_storage_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/ui/ohos_mobile_controls.dart';

Future<void> profile(int api, {Map<String, int> symbols = const {}}) async {
  OhosRuntime.resetForTesting();
  OhosRuntime.debugIsOhosOverride = true;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(OhosRuntime.systemChannel, (call) async {
    if (call.method == 'getDeviceProfile') {
      return {
        'deviceType': 'phone',
        'sdkApiVersion': api,
        'interactiveMaterials': true,
        'navigationSymbols': symbols,
      };
    }
    return <String, Object>{};
  });
  await OhosRuntime.ensureInitialized();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(OhosRuntime.systemChannel, null);
    OhosRuntime.resetForTesting();
  });

  test('button label uses the recorded episode and progress', () {
    WatchHistoryEntry entry(String ep, int pos) => WatchHistoryEntry(
          id: 'x',
          title: '片名',
          site: 'owner',
          episode: ep,
          index: 81,
          position: pos,
          duration: 800000,
        );
    expect(ohosPlayLabel(null), '播放');
    expect(ohosPlayLabel(entry('第5集', 0)), '播放');
    expect(ohosPlayLabel(entry('第005集', 5000)), '继续观看 · 第5集');
    expect(ohosPlayLabel(entry('EP 02', 5000)), '继续观看 · 第2集');
    expect(ohosPlayLabel(entry('访谈特别篇', 5000)), '继续观看 · 访谈特别篇');
    expect(ohosPlayLabel(entry('正片', 5000)), '继续观看');
    expect(ohosPlayLabel(entry('第005集', 800000)), '播放');
  });

  testWidgets(
      'four destinations share one moving indicator and use available system glyphs',
      (tester) async {
    await profile(26, symbols: {'library': 0xE103});
    var index = 0;
    var homeReselects = 0;
    final held = <int>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(
          width: 384,
          child: StatefulBuilder(
              builder: (_, setState) => OhosMobileNavigation(
                  selectedIndex: index,
                  onSelect: (i) => setState(() => index = i),
                  onLongPress: held.add,
                  onHomeReselect: () => homeReselects++))),
    ))));
    final indicator = find.byKey(const ValueKey('ohos-nav-indicator'));
    final initial = tester.getCenter(indicator).dx;
    await tester.tap(find.byKey(const ValueKey('ohos-nav-0')));
    expect(homeReselects, 1);
    await tester.tap(find.byKey(const ValueKey('ohos-nav-2')));
    await tester.pump();
    final symbol = tester.widget<Text>(find.text(String.fromCharCode(0xE103)));
    expect(symbol.style?.fontFamily, 'HM Symbol');
    expect(index, 2);
    await tester.pump(const Duration(milliseconds: 80));
    final moving = tester.getCenter(indicator).dx;
    await tester.pump(const Duration(milliseconds: 241));
    expect(moving, greaterThan(initial));
    expect(moving, lessThan(tester.getCenter(indicator).dx));
    final library = find.byKey(const ValueKey('ohos-nav-2'));
    expect(tester.getCenter(indicator).dx,
        closeTo(tester.getCenter(library).dx, 1));
    for (final (i, destination) in OhosMobileNavigation.destinations.indexed) {
      final tab = find.byKey(ValueKey('ohos-nav-$i'));
      final data = tester.getSemantics(tab).getSemanticsData();
      expect(data.label, destination.$3);
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.flagsCollection.isSelected,
          i == 2 ? Tristate.isTrue : Tristate.isFalse);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.hasAction(SemanticsAction.longPress), isTrue);
      await tester.longPress(tab);
      await tester.pump();
    }
    expect(held, [0, 1, 2, 3]);
    expect(index, 2);
    expect(homeReselects, 1);
  });

  testWidgets(
      'floating material and tab contrast survive both themes, API 12 and accessibility settings',
      (tester) async {
    const surfaceKey = ValueKey('ohos-floating-dock');
    const indicatorKey = ValueKey('ohos-nav-indicator');
    for (final brightness in Brightness.values) {
      for (final (api, reduce, contrast, rich) in [
        (26, false, false, true),
        (12, false, false, false),
        (26, true, false, false),
        (26, false, true, false),
      ]) {
        await profile(api);
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Builder(
              builder: (context) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                        disableAnimations: reduce, highContrast: contrast),
                    child: Scaffold(
                        body: Align(
                            alignment: Alignment.bottomCenter,
                            child: OhosMobileNavigation(
                                selectedIndex: 1,
                                onSelect: (_) {},
                                onHomeReselect: () {}))),
                  )),
        ));
        final surface = find.byKey(surfaceKey);
        final backdrops =
            find.descendant(of: surface, matching: find.byType(BackdropFilter));
        expect(backdrops, rich ? findsOneWidget : findsNothing);
        final physical = tester.widget<PhysicalShape>(surface);
        expect(physical.elevation, contrast ? 0 : 3);
        final material = tester.widget<Material>(
            find.descendant(of: surface, matching: find.byType(Material)));
        final indicator = tester
            .widget<AnimatedPositionedDirectional>(find.byKey(indicatorKey));
        expect(indicator.duration == Duration.zero, !rich);
        expect(material.color!.a, rich ? lessThan(1.0) : equals(1.0));
        final active = (tester
                .widget<DecoratedBox>(find.descendant(
                    of: find.byKey(indicatorKey),
                    matching: find.byType(DecoratedBox)))
                .decoration as ShapeDecoration)
            .color!;
        final activeInk = tester
            .widget<Text>(
                find.descendant(of: surface, matching: find.text('直播')))
            .style!
            .color!;
        final normalInk = tester
            .widget<Text>(
                find.descendant(of: surface, matching: find.text('首页')))
            .style!
            .color!;
        double ratio(Color x, Color y) {
          final values = [x.computeLuminance(), y.computeLuminance()]..sort();
          return (values.last + .05) / (values.first + .05);
        }

        expect(ratio(activeInk, active), greaterThanOrEqualTo(4.5));
        for (final art in [Colors.white, Colors.black]) {
          expect(ratio(normalInk, Color.alphaBlend(material.color!, art)),
              greaterThanOrEqualTo(4.5));
        }
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets(
      'large text grows the floating capsule and retains four full touch targets',
      (tester) async {
    await profile(26);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final size in [const Size(320, 568), const Size(1100, 760)]) {
      tester.view.physicalSize = size;
      for (final scale in [1.0, 2.5]) {
        final media = MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(scale),
            padding: const EdgeInsets.only(bottom: 24));
        await tester.pumpWidget(MaterialApp(
            home: MediaQuery(
          data: media,
          child: Scaffold(
              body: Align(
                  alignment: Alignment.bottomCenter,
                  child: OhosMobileNavigation(
                      selectedIndex: 0,
                      onSelect: (_) {},
                      onHomeReselect: () {}))),
        )));
        final capsule =
            tester.getRect(find.byKey(const ValueKey('ohos-floating-dock')));
        expect(capsule, OhosMobileNavigation.rectFor(media));
        expect(capsule.width, lessThanOrEqualTo(440));
        expect(capsule.bottom, lessThan(size.height - 24));
        if (scale > 1) {
          expect(capsule.height, greaterThan(56));
        }
        for (final (index, item) in OhosMobileNavigation.destinations.indexed) {
          final slot = tester.getRect(find.byKey(ValueKey('ohos-nav-$index')));
          final label = tester.getRect(find.text(item.$3));
          expect(slot.width, greaterThanOrEqualTo(48));
          expect(slot.height, greaterThanOrEqualTo(48));
          expect(label.height, greaterThanOrEqualTo(12 * scale));
          expect(label.bottom, lessThanOrEqualTo(capsule.bottom));
        }
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets(
      'touch light follows the finger then settles back to its resting state',
      (tester) async {
    await profile(26);
    int activations = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
      width: 260,
      child: OhosPlayButton(
          label: '播放',
          title: '片名',
          expand: true,
          onPressed: () => activations++),
    )))));
    final target = tester.getRect(find.byType(OhosPlayButton));
    final light = find.byKey(const ValueKey('ohos-play-light'));
    RadialGradient gradient() =>
        (tester.widget<DecoratedBox>(light).decoration as BoxDecoration)
            .gradient! as RadialGradient;
    final gesture =
        await tester.startGesture(Offset(target.left + 15, target.center.dy));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect((gradient().center as Alignment).x, lessThan(-.7));
    await gesture.moveTo(Offset(target.right - 15, target.center.dy));
    await tester.pump();
    expect((gradient().center as Alignment).x, greaterThan(.7));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(gradient().center, Alignment.center);
    expect(gradient().colors.first.a, 0);
    await tester.tap(find.byType(OhosPlayButton));
    await tester.pump();
    expect(activations, greaterThanOrEqualTo(1));
  });

  testWidgets(
      'API 12 and reduced motion retain instant navigation and static bright-contrast controls',
      (tester) async {
    for (final (api, reduce, brightness) in [
      (12, false, Brightness.light),
      (26, true, Brightness.dark)
    ]) {
      await profile(api);
      final scroll = ValueNotifier<double>(240);
      var activations = 0;
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Builder(
            builder: (ctx) => MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(disableAnimations: reduce),
                  child: Scaffold(
                      body: Column(children: [
                    OhosMobileNavigation(
                        selectedIndex: 2,
                        onSelect: (_) {},
                        onHomeReselect: () {}),
                    OhosScrollLayer(
                        offset: scroll, distance: 12, child: const Text('收藏片')),
                    OhosPlayButton(
                        title: '片名',
                        label: '播放',
                        onPressed: () => activations++),
                  ])),
                )),
      ));
      expect(
          tester
              .widget<AnimatedPositionedDirectional>(
                  find.byKey(const ValueKey('ohos-nav-indicator')))
              .duration,
          Duration.zero);
      expect(find.byKey(const ValueKey('ohos-play-light')), findsNothing);
      expect(
          find.descendant(
              of: find.byType(OhosScrollLayer),
              matching: find.byType(Transform)),
          findsNothing);
      await tester.tap(find.text('播放'));
      await tester.pump();
      expect(activations, 1);
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
    }
  });
  testWidgets(
      'phone can select a source at narrow width and keeps its tab indicator when the play action disappears',
      (tester) async {
    await profile(26);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final storage = await initTestStorage(initialPrefs: {
      StorageService.keyShowCuratedDiscovery: false,
      OnboardingPrefs.doneVersionKey: OnboardingPrefs.currentVersion,
      OnboardingPrefs.officialChannelNoticeVersionKey:
          OnboardingPrefs.currentOfficialChannelNoticeVersion,
    });
    final config = await storage.saveConfig(jsonEncode({
      'sites': [
        {'key': 'a', 'name': '甲站', 'type': 1, 'api': 'https://a.example/vod'},
        {'key': 'b', 'name': '乙站', 'type': 1, 'api': 'https://b.example/vod'},
      ],
    }));
    final a = config.sites.first;
    await storage.upsertWatchHistory(WatchHistoryEntry(
        site: a.key,
        sourceId: a.historySourceId,
        id: '1',
        title: '甲片',
        line: '原线',
        episode: '第05集',
        position: 4500,
        duration: 200000));
    final client = CmsClient(
        client: MockClient((request) async => http.Response(
                jsonEncode({
                  'list': [
                    {
                      'vod_id': '1',
                      'vod_name': request.url.host == 'a.example' ? '甲片' : '乙片',
                      'vod_play_from': '原线',
                      'vod_play_url': '第05集\$https://media.example/x.mp4'
                    }
                  ],
                  'page': 1,
                  'pagecount': 1,
                }),
                200,
                headers: const {
                  'content-type': 'application/json; charset=utf-8'
                })));
    await tester.pumpWidget(MarcoMovieApp(storage: storage, client: client));
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final play = find.byKey(const ValueKey('ohos-home-play'));
    expect(find.descendant(of: play, matching: find.text('继续观看 · 第5集')),
        findsOneWidget);
    final source = find.byKey(const ValueKey('ohos-home-source')).hitTestable();
    expect(source, findsOneWidget);
    await tester.tap(source);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.textContaining('切换片源 (可用'), findsOneWidget);
    final next = find.text('乙站').hitTestable();
    expect(next, findsOneWidget);
    await tester.tap(next);
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(
        find.descendant(of: play, matching: find.text('播放')), findsOneWidget);
    expect(find.text('乙片'), findsWidgets);
    expect(find.byKey(const ValueKey('ohos-home-search')).hitTestable(),
        findsOneWidget);

    final indicator = find.byKey(const ValueKey('ohos-nav-indicator'));
    final left = tester.getCenter(indicator).dx;
    final target = find.byKey(const ValueKey('ohos-nav-2'));
    final right = tester.getCenter(target).dx;
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(tester.getCenter(indicator).dx,
        allOf(greaterThan(left), lessThan(right)));
    await tester.pump(const Duration(milliseconds: 270));
    expect(tester.getCenter(indicator).dx, closeTo(right, 1));
    expect(play, findsNothing);
    await tester.tap(find.byKey(const ValueKey('ohos-nav-0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(tester.getCenter(indicator).dx,
        allOf(greaterThan(left), lessThan(right)));
    await tester.pump(const Duration(milliseconds: 270));
    expect(play.hitTestable(), findsOneWidget);
    expect(tester.getCenter(indicator).dx, closeTo(left, 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });
}
