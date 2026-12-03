// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/ui/adaptive_shell.dart';
import 'package:marco_movie/ui/detail_screen.dart';
import 'package:marco_movie/ui/ohos_hero_artwork.dart';
import 'package:marco_movie/ui/ohos_mobile_controls.dart';
import 'package:marco_movie/ui/onboarding/onboarding_prefs.dart';
import 'package:marco_movie/ui/player_screen.dart';
import 'package:marco_movie/ui/poster_image.dart';

import 'test_storage_helper.dart';

void main() {
  testWidgets(
      'selected hero keeps its own ClearLogo, CTA and resume target across window sizes',
      (tester) async {
    const origin = 'https://localhost/docket';
    final storage = await initTestStorage(initialPrefs: {
      StorageService.keyShowCuratedDiscovery: false,
      OnboardingPrefs.officialChannelNoticeVersionKey:
          OnboardingPrefs.currentOfficialChannelNoticeVersion,
    });
    OhosRuntime.debugIsOhosOverride = true;
    OhosRuntime.debugDeviceTypeOverride = 'tablet';
    addTearDown(OhosRuntime.resetForTesting);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1140, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await storage.saveConfig(jsonEncode({
      'sites': [
        {'key': 'home', 'name': '首页测试源', 'type': 1, 'api': '$origin/catalog'}
      ],
    }));
    final site = storage.loadSavedConfig()!.publicAvailableSites.single;
    const names = ['首部影片', '大雄兔', '第三部影片', '第四部影片'];
    final data = [
      for (var i = 0; i < names.length; i++)
        {
          'vod_id': 'w$i',
          'vod_name': names[i],
          'vod_pic': '$origin/${i == 1 ? 'bunny' : 'dream'}.png',
          'vod_backdrop': '$origin/${i == 1 ? 'bunny' : 'dream'}.png',
          if (i == 1) 'vod_clearlogo': '$origin/bunny-title.png',
          'vod_play_from': '片库',
          'vod_remarks': '共5集',
          'vod_play_url': [
            for (var ep = 1; ep <= 5; ep++) '第${ep}集\$$origin/w$i/$ep.mp4'
          ].join('#'),
        },
    ];
    await storage.upsertWatchHistory(
        WatchHistoryEntry(
          site: site.key,
          sourceId: site.historySourceId,
          id: 'w1',
          title: names[1],
          line: '片库',
          episode: '第5集',
          index: 4,
          episodeUrl: '$origin/w1/5.mp4',
          position: 147000,
          duration: 1200000,
          updated: 10,
        ),
        immediate: true,
        triggerSync: false);
    final client = CmsClient(client: MockClient((request) async {
      final id = request.url.queryParameters['ids'];
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'class': [
              {'type_id': 1, 'type_name': '电影'}
            ],
            'page': 1,
            'pagecount': 1,
            'list': data.where((w) => id == null || w['vod_id'] == id).toList(),
          })),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }));
    late Uint8List wordmark;
    await tester.runAsync(() async {
      for (final asset in ['dream.png', 'bunny.png', 'bunny-title.png']) {
        final bytes =
            await File('test/fixtures/harmony_art/$asset').readAsBytes();
        if (asset == 'bunny-title.png') wordmark = bytes;
        PosterLoader.seedMemoryForTest('$origin/$asset', bytes, asHd: true);
      }
    });
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const av = MethodChannel('com.pilipala.marcomovie/ohos_avplayer');
    const events =
        EventChannel('com.pilipala.marcomovie/ohos_avplayer/events/68');
    final opened = <MethodCall>[];
    messenger.setMockStreamHandler(
        events, MockStreamHandler.inline(onListen: (_, __) {}));
    messenger.setMockMethodCallHandler(av, (call) async {
      if (call.method == 'create') return {'playerId': 68, 'textureId': 68};
      if (call.method == 'getTracks') return [];
      if (call.method == 'open') opened.add(call);
      return true;
    });
    addTearDown(() {
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(av, null);
    });
    Future<void> frames() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
        MaterialApp(home: AdaptiveShell(storage: storage, client: client)));
    await frames();
    final swipe = find.byKey(const ValueKey('ohos-featured-swipe'));
    final rect = tester.getRect(swipe);
    await tester.dragFrom(Offset(rect.left + rect.width * .65, rect.center.dy),
        Offset(-rect.width * .45, 0));
    await frames();
    final hero = find.byType(OhosFeaturedHero);
    final cta = find.descendant(
        of: hero, matching: find.byKey(const ValueKey('ohos-home-play')));
    for (final size in [
      const Size(1140, 800),
      const Size(485, 820),
      const Size(1140, 800)
    ]) {
      tester.view.physicalSize = size;
      await frames();
      final selected = tester.widget<OhosFeaturedHero>(hero);
      expect(selected.site.key, site.key);
      expect(selected.video.id, 'w1');
      final button = tester.widget<OhosPlayButton>(cta);
      expect(button.title, names[1]);
      expect(button.label, '继续观看 · 第5集');
      final art = find.descendant(
          of: hero,
          matching:
              find.byWidgetPredicate((w) => w is OhosHeroArtwork && w.logo));
      final logo = find.descendant(of: art, matching: find.byType(Image));
      for (var attempt = 0;
          logo.evaluate().isEmpty && attempt < 35;
          attempt++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 45));
      }
      final provider = tester.widget<Image>(logo).image;
      final memory = provider is ResizeImage
          ? provider.imageProvider as MemoryImage
          : provider as MemoryImage;
      expect(memory.bytes, orderedEquals(wordmark));
    }
    await tester.ensureVisible(cta);
    await tester.tap(cta);
    await frames();
    final player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.site.key, site.key);
    expect(player.video.id, 'w1');
    expect(player.initialEpisodeIndex, 4);
    expect(opened.single.arguments['startPositionMs'], 147000);
    expect(opened.single.arguments['url'], '$origin/w1/5.mp4');
    // Return from the actual player and detail routes before exercising the
    // same selected recommendation with physical display cutouts.
    await tester.binding.handlePopRoute();
    await frames();
    await tester.binding.handlePopRoute();
    await frames();
    expect(find.byType(DetailScreen), findsNothing);
    final brand = find.byKey(const ValueKey('home-brand-logo'));
    final source = find.byKey(const ValueKey('ohos-home-source'));
    final search = find.byKey(const ValueKey('ohos-home-search'));
    final scene = find.byKey(const ValueKey('ohos-immersive-hero-stage'));
    final clearLogo = find.descendant(
        of: hero,
        matching:
            find.byWidgetPredicate((w) => w is OhosHeroArtwork && w.logo));
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    for (final (size, insets) in [
      (
        const Size(320, 568),
        const FakeViewPadding(left: 24, top: 40, right: 12, bottom: 18)
      ),
      (
        const Size(800, 360),
        const FakeViewPadding(left: 54, top: 8, right: 28, bottom: 12)
      ),
    ]) {
      tester.view.physicalSize = size;
      tester.view.padding = insets;
      tester.view.viewPadding = insets;
      await frames();
      await tester.tap(find.byKey(const ValueKey('ohos-nav-0')));
      await frames();
      expect(tester.widget<OhosFeaturedHero>(hero).video.id, 'w1');
      final stageBounds = tester.getRect(scene);
      expect(stageBounds.left, 0);
      expect(stageBounds.right, size.width);
      final topControls = [
        for (final finder in [brand, source, search]) tester.getRect(finder),
      ];
      for (final finder in [brand, source, search]) {
        expect(finder.hitTestable(), findsOneWidget);
      }
      for (var i = 0; i < topControls.length; i++) {
        final area = topControls[i];
        expect(area.top, greaterThanOrEqualTo(insets.top));
        expect(area.left, greaterThanOrEqualTo(insets.left));
        expect(area.right, lessThanOrEqualTo(size.width - insets.right));
        if (i > 0) expect(area.overlaps(topControls[i - 1]), isFalse);
        expect(area.overlaps(tester.getRect(cta)), isFalse);
        expect(area.overlaps(tester.getRect(clearLogo)), isFalse);
      }
      for (final finder in [cta, clearLogo]) {
        final area = tester.getRect(finder);
        expect(area.left, greaterThanOrEqualTo(insets.left),
            reason: '$size hero controls clear the left cutout');
        expect(area.right, lessThanOrEqualTo(size.width - insets.right));
      }
      expect(cta.hitTestable(), findsOneWidget);
      final card = find.byKey(ValueKey('vcard_${site.key}_w1_'));
      // Real drags also exercise the horizontal featured gesture's competition
      // with the parent vertical CustomScrollView.
      for (var i = 0;
          i < 24 &&
              (cta.hitTestable().evaluate().isNotEmpty ||
                  card.hitTestable().evaluate().isEmpty);
          i++) {
        await tester.dragFrom(
            Offset(size.width * .72, size.height * .62), const Offset(0, -110));
        await frames();
      }
      expect(find.byKey(const ValueKey('ohos-home-play')).hitTestable(),
          findsNothing);
      expect(card.hitTestable(), findsOneWidget);
      await tester.tap(card);
      await frames();
      final detail = tester.widget<DetailScreen>(find.byType(DetailScreen));
      expect(detail.site.key, site.key);
      expect(detail.initialVideo.id, 'w1');
      final play = find.byKey(const Key('detail-primary-play-button'));
      await tester.ensureVisible(play);
      await tester.tap(play);
      await frames();
      final resumed = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
      expect(resumed.video.id, 'w1');
      expect(resumed.initialEpisodeIndex, 4);
      expect(opened.last.arguments['startPositionMs'], 147000);
      await tester.binding.handlePopRoute();
      await frames();
      await tester.binding.handlePopRoute();
      await frames();
      for (var i = 0; i < 30 && cta.hitTestable().evaluate().isEmpty; i++) {
        await tester.dragFrom(
            Offset(size.width * .72, size.height * .35), const Offset(0, 150));
        await frames();
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });
}
