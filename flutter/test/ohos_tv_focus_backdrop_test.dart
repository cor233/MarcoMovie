// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/ui/poster_image.dart';
import 'package:marco_movie/ui/ohos_hero_artwork.dart';
import 'package:marco_movie/ui/tv/tv_detail_screen.dart';
import 'package:marco_movie/ui/tv/tv_living_room_shell.dart';

import 'test_storage_helper.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
        'TV D-pad highlights immediately, holds the decoded still and restores the selected film (reduce motion $reduced)',
        (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      OhosRuntime.debugIsOhosOverride = true;
      OhosRuntime.debugDeviceTypeOverride = 'tv';
      addTearDown(OhosRuntime.resetForTesting);
      final storage = await initTestStorage(initialPrefs: {
        StorageService.keyShowHeroBanner: reduced,
      });
      const origin = 'https://tv-fixture.example';
      await storage.saveConfig(jsonEncode({
        'sites': [
          {'key': 'tv', 'name': '影院', 'type': 1, 'api': '$origin/api'}
        ],
      }));
      final films = List.generate(
          5,
          (i) => {
                'vod_id': '$i',
                'vod_name': '影片$i',
                'vod_backdrop': '$origin/still-$i.png',
                'vod_pic': '$origin/poster-$i.png',
                'vod_play_from': '本地',
                'vod_play_url': '正片\$$origin/play/$i.mp4',
              });
      await tester.runAsync(() async {
        for (var i = 0; i < films.length; i++) {
          final bytes =
              await File('test/fixtures/harmony_art/bunny.png').readAsBytes();
          if (i.isOdd) {
            final recorder = ui.PictureRecorder();
            final surface = ui.Canvas(recorder);
            surface.drawColor(const Color(0xFF1748A0), ui.BlendMode.src);
            final picture = recorder.endRecording();
            final image = await picture.toImage(
                i == 3 ? 2560 : 1280, i == 3 ? 1080 : 720);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            PosterLoader.seedMemoryForTest(
                '$origin/still-$i.png', data!.buffer.asUint8List());
            picture.dispose();
            image.dispose();
          } else {
            PosterLoader.seedMemoryForTest('$origin/still-$i.png', bytes);
          }
          PosterLoader.seedMemoryForTest('$origin/poster-$i.png', bytes);
        }
      });
      final client = CmsClient(client: MockClient((request) async {
        final id = request.url.queryParameters['ids'];
        return http.Response(
            jsonEncode({
              'list':
                  films.where((f) => id == null || f['vod_id'] == id).toList(),
              'class': [],
              'page': 1,
              'pagecount': 1
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }));
      final lateResponse = Completer<Uint8List?>();
      final fetched = <String>[];
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!),
        home: TvLivingRoomShell(
            storage: storage,
            client: client,
            backdropLoader: (site, video) {
              fetched.add(video.id);
              return video.id == '4'
                  ? lateResponse.future
                  : OhosHeroArtwork.loadBackdrop(site, video);
            }),
      ));
      Finder card(int i) => find.byKey(ValueKey(('tv-home-card', 'tv', '$i')));
      Finder backdrop(int i) =>
          find.byKey(ValueKey(('tv-backdrop', 'tv', '$i')));
      FocusNode node(int i) => tester
          .widget<Focus>(
              find.descendant(of: card(i), matching: find.byType(Focus)).first)
          .focusNode!;
      Future<void> awaitPicture(int i) async {
        for (var frame = 0;
            frame < 80 && backdrop(i).evaluate().isEmpty;
            frame++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(backdrop(i), findsOneWidget);
      }

      await tester.pump();
      await tester.pumpAndSettle();
      if (reduced) {
        final stage = find.byKey(const ValueKey('ohos-immersive-hero-stage'));
        expect(
            tester.getRect(stage), const Rect.fromLTWH(0, 0, 1920, 1080 * .82));
        final dock = find.byKey(const ValueKey('tv-navigation-dock'));
        expect(dock, findsOneWidget);
        final surface =
            tester.widget<Container>(dock).decoration as BoxDecoration;
        expect(surface.color!.a, 1);
        expect(surface.boxShadow, isNull);
        Finder tab(String title) =>
            find.descendant(of: dock, matching: find.text(title));
        expect(tester.getRect(tab('发现')).center.dy, lessThan(100));
        BoxDecoration pill(String title) => tester
            .widget<Container>(find
                .ancestor(of: tab(title), matching: find.byType(Container))
                .first)
            .decoration as BoxDecoration;
        final live = tab('直播');
        final liveText = tester.widget<Text>(live).style!;
        final ink = Color.alphaBlend(liveText.color!, surface.color!);
        expect(
            (ink.computeLuminance() + .05) /
                (surface.color!.computeLuminance() + .05),
            greaterThanOrEqualTo(7));
        Focus.of(tester.element(tab('发现'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(Focus.of(tester.element(live)).hasPrimaryFocus, isTrue);
        final focused = pill('直播');
        final ring = (focused.border! as Border).top;
        expect(ring.width, greaterThanOrEqualTo(3));
        expect(ring.color.a, 1);
        expect(focused.boxShadow, isNull);
        expect(pill('发现').boxShadow, isNull);
        final firstCard = tester.getRect(card(0));
        expect(
            firstCard.top, greaterThanOrEqualTo(tester.getRect(stage).bottom));
        expect(firstCard.top, lessThan(1080));
      }
      node(0).requestFocus();
      await tester.pump();
      await awaitPicture(0);
      // Held remote buttons cross a row faster than new frames can be fetched.
      for (var i = 1; i <= 3; i++) {
        if (i == 1) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        } else {
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
        }
        await tester.pump(const Duration(milliseconds: 35));
        expect(node(i).hasPrimaryFocus, isTrue,
            reason: 'focus should be on film $i');
        final boxes = tester.widgetList<Container>(
            find.descendant(of: card(i), matching: find.byType(Container)));
        final outline = boxes
            .map((box) => box.decoration)
            .whereType<BoxDecoration>()
            .map((box) => box.border)
            .whereType<Border>()
            .any((b) => b.top.width >= 3.5 && b.top.color == Colors.white);
        expect(outline, isTrue);
        expect(backdrop(0), findsOneWidget);
        expect(backdrop(i), findsNothing);
        if (reduced) {
          final scale = tester.widget<AnimatedScale>(find
              .descendant(of: card(i), matching: find.byType(AnimatedScale))
              .first);
          expect(scale.scale, 1);
          expect(scale.duration, Duration.zero);
        }
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await awaitPicture(3);
      expect(backdrop(1), findsNothing);
      expect(backdrop(2), findsNothing);
      final title = tester.widget<Text>(
          find.descendant(of: card(3), matching: find.text('影片3')));
      expect(title.style!.fontSize!, greaterThanOrEqualTo(20));
      final image = tester.widget<Image>(backdrop(3));
      expect((image.image as ResizeImage).width, 2560);
      final brightest = Color.alphaBlend(image.color!, Colors.white);
      final contrast = 1.05 / (brightest.computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(7));
      expect(fetched, ['0', '3']);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 250));
      expect(node(4).hasPrimaryFocus, isTrue);
      expect(fetched.last, '4');
      expect(backdrop(3), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      lateResponse.complete(null);
      await tester.pump(const Duration(milliseconds: 250));
      expect(backdrop(4), findsNothing);
      expect(backdrop(3), findsOneWidget);
      final position = tester.getTopLeft(card(3));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<TvDetailScreen>(find.byType(TvDetailScreen))
              .initialVideo
              .id,
          '3');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(TvDetailScreen), findsNothing);
      expect(node(3).hasPrimaryFocus, isTrue);
      expect(tester.getTopLeft(card(3)), position);
      if (reduced) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump();
        expect(backdrop(3), findsNothing);
        final view = tester
            .widget<CustomScrollView>(find.byType(CustomScrollView).first);
        view.controller!.jumpTo(0);
        await tester.pumpAndSettle();
        final hero = find.byType(OhosFeaturedHero);
        final committed = tester.widget<OhosFeaturedHero>(hero);
        expect((committed.site.key, committed.video.id), ('tv', '4'));
        expect(committed.backdropResolved, isTrue);
        expect(committed.readyBackdrop, isNull);
        expect(find.descendant(of: hero, matching: find.text('影片4')),
            findsOneWidget);
        final details = find.descendant(of: hero, matching: find.text('详情'));
        Focus.of(tester.element(details)).requestFocus();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.widget<OhosFeaturedHero>(hero).video.id, '4');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        final picked =
            tester.widget<TvDetailScreen>(find.byType(TvDetailScreen));
        expect((picked.site.key, picked.initialVideo.id), ('tv', '4'));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        Focus.of(tester.element(details)).requestFocus();
        await tester.pump();
        expect(Focus.of(tester.element(details)).hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        final play = find.byKey(const ValueKey('ohos-home-play'));
        final playText =
            find.descendant(of: play, matching: find.byType(Text)).first;
        expect(Focus.of(tester.element(playText)).hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(Focus.of(tester.element(details)).hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final playRequest = tester.widget<TvDetailScreen>(
            find.byType(TvDetailScreen, skipOffstage: false));
        expect((
          playRequest.site.key,
          playRequest.initialVideo.id,
          playRequest.playOnOpen
        ), (
          'tv',
          '4',
          true
        ));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
