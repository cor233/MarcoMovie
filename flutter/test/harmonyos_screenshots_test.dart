// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/main.dart';
import 'package:marco_movie/ui/apple_theme.dart';
import 'package:marco_movie/ui/detail_screen.dart';
import 'package:marco_movie/ui/ohos_hero_artwork.dart';
import 'package:marco_movie/ui/onboarding/onboarding_prefs.dart';
import 'package:marco_movie/ui/poster_image.dart';
import 'package:marco_movie/ui/tv/tv_detail_screen.dart';

import 'test_storage_helper.dart';

const _origin = 'https://open-film.example';
const _fixture = 'test/fixtures/harmony_art';
const _captureKey = ValueKey('harmony-viewport');
const _catalog = [
  {
    'vod_id': 'bbb',
    'vod_name': '大雄兔',
    'vod_pic': '$_origin/bunny.png',
    'vod_backdrop': '$_origin/bunny.png',
    'vod_clearlogo': '$_origin/bunny-title.png',
    'vod_year': '2008',
    'vod_area': '荷兰',
    'vod_remarks': '动画短片',
    'vod_content': '林间的蝴蝶引来了一只好奇的大兔子。由 Blender 基金会制作的开放动画短片。',
    'vod_play_from': '开放电影',
    'vod_play_url': '正片\$$_origin/bunny.mp4',
  },
  {
    'vod_id': 'ed',
    'vod_name': '大象之梦',
    'vod_pic': '$_origin/dream.png',
    'vod_year': '2006',
    'vod_remarks': '动画短片',
    'vod_play_from': '开放电影',
    'vod_play_url': '正片\$$_origin/dream.mp4',
  },
];

Future<void> _loadCaptureFonts(String path) async {
  final data = ByteData.sublistView(await File(path).readAsBytes());
  for (final family in [
    'Roboto',
    'HarmonyOS Sans',
    'HarmonyOS Sans SC',
    'Microsoft YaHei UI',
    'CupertinoSystemText',
    'CupertinoSystemDisplay'
  ]) {
    await (FontLoader(family)..addFont(Future.value(data))).load();
  }
  for (final (family, path) in [
    ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    (
      'packages/cupertino_icons/CupertinoIcons',
      'packages/cupertino_icons/assets/CupertinoIcons.ttf'
    ),
  ]) {
    await (FontLoader(family)..addFont(rootBundle.load(path))).load();
  }
}

Future<void> _waitForArtwork(WidgetTester tester) async {
  for (var attempt = 0; attempt < 60; attempt++) {
    await tester.pump(const Duration(milliseconds: 60));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    final artwork = find.descendant(
        of: find.byType(OhosHeroArtwork), matching: find.byType(RawImage));
    if (tester
            .widgetList<RawImage>(artwork)
            .where((image) => image.image != null)
            .length >=
        2) {
      return;
    }
  }
  fail('The landscape and transparent title have not both decoded');
}

Future<void> _saveShot(
    WidgetTester tester, String folder, String name, double ratio) async {
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: ratio);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir = Directory(folder);
      await dir.create(recursive: true);
      await File('${dir.path}/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  final capture = Platform.environment['MARCO_UI_CAPTURE_DIR'];
  final font = Platform.environment['MARCO_UI_CAPTURE_FONT'];
  for (final (device, size, ratio) in [
    ('phone', const Size(390, 844), 2.0),
    ('tablet', const Size(1100, 760), 1.5),
    ('2in1', const Size(640, 800), 1.5),
    ('tv', const Size(1920, 1080), 1.0),
  ]) {
    testWidgets(
        'HarmonyOS $device home to details renders matching film artwork',
        (tester) async {
      tester.view.devicePixelRatio = ratio;
      final initialSize = device == '2in1' ? const Size(1280, 800) : size;
      tester.view.physicalSize = initialSize * ratio;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      OhosRuntime.debugIsOhosOverride = true;
      OhosRuntime.debugDeviceTypeOverride = device;
      addTearDown(OhosRuntime.resetForTesting);
      AppleTheme.mode.value = ThemeMode.dark;
      addTearDown(() => AppleTheme.mode.value = ThemeMode.system);

      if (capture != null && font != null) {
        await tester.runAsync(() => _loadCaptureFonts(font));
      }
      final storage = await initTestStorage(initialPrefs: {
        // The catalogue is supplied offline; enable only the imported shelf.
        StorageService.keyShowCuratedDiscovery: false,
        OnboardingPrefs.doneVersionKey: OnboardingPrefs.currentVersion,
        OnboardingPrefs.officialChannelNoticeVersionKey:
            OnboardingPrefs.currentOfficialChannelNoticeVersion,
      });
      await storage.saveConfig(jsonEncode({
        'sites': [
          {'key': 'open', 'name': '开放电影', 'type': 1, 'api': '$_origin/vod'},
        ]
      }));
      await tester.runAsync(() async {
        for (final file in ['bunny.png', 'dream.png', 'bunny-title.png']) {
          final bytes = await File('$_fixture/$file').readAsBytes();
          PosterLoader.seedMemoryForTest('$_origin/$file', bytes,
              title: file == 'bunny.png'
                  ? '大雄兔'
                  : (file == 'dream.png' ? '大象之梦' : ''),
              asHd: true);
        }
      });
      final client = CmsClient(client: MockClient((request) async {
        final query = request.url.queryParameters;
        final ids = query['ids'];
        final data = {
          'class': [
            {'type_id': 1, 'type_name': '动画'}
          ],
          'list': query.containsKey('wd')
              ? []
              : _catalog
                  .where((movie) => ids == null || ids == movie['vod_id'])
                  .toList(),
          'page': 1,
          'pagecount': 1,
        };
        return http.Response(jsonEncode(data), 200,
            headers: const {'content-type': 'application/json; charset=utf-8'});
      }));
      await tester.pumpWidget(RepaintBoundary(
          key: _captureKey,
          child: MarcoMovieApp(storage: storage, client: client)));
      await _waitForArtwork(tester);
      if (device == '2in1') {
        tester.view.physicalSize = size * ratio;
        await tester.pump();
        await _waitForArtwork(tester);
      }
      final hero = find.byType(OhosFeaturedHero);
      expect(hero, findsOneWidget);
      if (device == 'phone') {
        final primary = find.byKey(const ValueKey('ohos-home-play'));
        expect(primary.hitTestable(), findsOneWidget);
        final changeSource = find.byKey(const ValueKey('ohos-featured-change-source'));
        expect(changeSource.hitTestable(), findsOneWidget);
        await tester.tap(changeSource);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.textContaining('切换片源'), findsWidgets);
        Navigator.of(tester.element(find.textContaining('切换片源').last)).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.getCenter(primary).dy, greaterThan(size.height * .65));
      }
      final open = find.descendant(of: hero, matching: find.text('详情'));
      expect(open, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      if (capture != null) {
        await _saveShot(tester, capture, '$device-home', ratio);
      }
      await tester.tap(open);
      if (device == 'phone') {
        // The second command can already have been dispatched when the first
        // pointer pushes the route. Exercise both entries before the next frame.
        tester.widget<OhosFeaturedHero>(hero).onOpen();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      expect(find.byType(device == 'tv' ? TvDetailScreen : DetailScreen),
          findsOneWidget);
      await _waitForArtwork(tester);
      expect(find.text('正片'), findsWidgets);
      if (capture != null) {
        await _saveShot(tester, capture, '$device-detail', ratio);
      }
      if (device == 'phone') {
        final detail = tester.widget<DetailScreen>(find.byType(DetailScreen));
        expect(detail.initialPoster, isNotNull);
        final navigator = Navigator.of(tester.element(find.byType(DetailScreen)));
        navigator.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(navigator.canPop(), isFalse);
        expect(open.hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    });
  }
}
