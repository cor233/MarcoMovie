// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/core/video_kernel.dart';
import 'package:marco_movie/ui/player_screen.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const av = MethodChannel('com.pilipala.marcomovie/ohos_avplayer');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    OhosRuntime.debugIsOhosOverride = true;
    OhosRuntime.debugDeviceTypeOverride = 'phone';
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(av, null);
    messenger.setMockMethodCallHandler(OhosRuntime.systemChannel, null);
    OhosRuntime.resetForTesting();
  });

  testWidgets(
      'leaving before native create returns releases the late ID exactly once',
      (tester) async {
    final delayedCreate = Completer<void>();
    final delayedRelease = Completer<void>();
    final calls = <String>[];
    var nextId = 40;
    messenger.setMockMethodCallHandler(av, (call) async {
      if (call.method == 'create') {
        final id = ++nextId;
        calls.add('create $id');
        if (id == 41) await delayedCreate.future;
        return {'playerId': id, 'textureId': id};
      }
      final id = call.arguments['playerId'];
      calls.add('${call.method} $id');
      if (call.method == 'dispose' && id == 41) await delayedRelease.future;
      if (call.method == 'getTracks') return [];
      return true;
    });
    final old = OhosPlatformPlayer();
    final next = OhosPlatformPlayer();
    final first = old.open(Media('https://localhost/a.mp4'));
    await tester.pump();
    expect(calls, ['create 41']);
    old.beginRouteExit();
    final teardown = old.dispose();
    final second = next.open(Media('https://localhost/b.mp4'));
    await tester.pump();
    expect(calls, ['create 41']);
    delayedCreate.complete();
    await tester.pump();
    expect(calls, ['create 41', 'dispose 41']);
    expect(old.textureId, isNull);
    delayedRelease.complete();
    await Future.wait([first, teardown, second]);
    await next.dispose();
    expect(calls.where((call) => call != 'getTracks 42'), [
      'create 41',
      'dispose 41',
      'create 42',
      'open 42',
      'dispose 42',
    ]);
  });

  for (final (brightness, api, reduced) in [
    (Brightness.dark, 12, false),
    (Brightness.light, 26, false),
    (Brightness.dark, 26, true),
  ]) {
    testWidgets(
        '$brightness API $api reduced=$reduced player holds the chosen cover until the matching native render callback',
        (tester) async {
      messenger.setMockMethodCallHandler(OhosRuntime.systemChannel,
          (call) async {
        if (call.method == 'getDeviceProfile') {
          return {
            'deviceType': 'phone',
            'sdkApiVersion': api,
            'interactiveMaterials': api >= 26
          };
        }
        return null;
      });
      await OhosRuntime.ensureInitialized();
      final storage = await StorageService.init();
      tester.view.physicalSize = const Size(430, 880);
      tester.view.devicePixelRatio = 1;
      const systemInsets = FakeViewPadding(top: 40, bottom: 28);
      tester.view.viewPadding = systemInsets;
      tester.view.padding = systemInsets;
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final opens = <MethodCall>[];
      var nextPlayer = 10;
      var delay = Completer<void>();
      final oldRelease = Completer<void>();
      final activeNative = <int>{};
      var peakNative = 0;
      messenger.setMockMethodCallHandler(av, (call) async {
        if (call.method == 'create') {
          activeNative.add(++nextPlayer);
          if (activeNative.length > peakNative)
            peakNative = activeNative.length;
          return {'playerId': nextPlayer, 'textureId': nextPlayer};
        }
        if (call.method == 'dispose') {
          if (call.arguments['playerId'] == 11) await oldRelease.future;
          activeNative.remove(call.arguments['playerId']);
        }
        if (call.method == 'open') {
          opens.add(call);
          await delay.future;
        }
        if (call.method == 'getTracks') return [];
        return true;
      });
      final players = <OhosPlatformPlayer>[];
      const cover =
          ColoredBox(key: Key('still-on-detail'), color: Colors.amber);
      const site =
          CmsSite(key: 's', name: '片源', type: 1, api: 'http://localhost/cms');
      const video = CmsVideo(id: '1', title: '原片', lines: [
        CmsLine(name: '原线路', episodes: [
          CmsEpisode(name: '上', url: 'https://localhost/1.mp4'),
          CmsEpisode(name: '下', url: 'https://localhost/2.mp4'),
        ]),
      ]);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: Builder(
            builder: (context) => Scaffold(
                    body: Center(
                  child: TextButton(
                      child: const Text('播放'),
                      onPressed: () {
                        final platform = OhosPlatformPlayer();
                        players.add(platform);
                        Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => PlayerScreen(
                                  site: site,
                                  video: video,
                                  initialLineIndex: 0,
                                  initialEpisodeIndex: 0,
                                  storage: storage,
                                  initialCover: cover,
                                  debugPlayer: Player(platformPlayer: platform),
                                  debugVideoSurface: ColoredBox(
                                      color: brightness == Brightness.light
                                          ? Colors.white
                                          : Colors.black),
                                )));
                      }),
                ))),
      ));
      Future<void> advance() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      Future<void> enter() async {
        await tester.tap(find.text('播放'));
        await advance();
      }

      void frame(OhosPlatformPlayer p, int? generation) {
        p.handleNativeEvent({
          'type': 'firstFrame',
          'mediaGeneration': generation,
          'width': 1920,
          'height': 1080,
        });
      }

      await enter();
      final videoBounds =
          tester.getRect(find.byKey(const Key('player-video-stack')));
      expect(videoBounds.size, const Size(430, 880));
      expect(videoBounds.top, 0);
      final statusBar = find.byKey(const Key('ohos-player-status-bar'));
      expect(tester.getSize(statusBar), const Size(430, 40));
      final scrim = tester.widget<ColoredBox>(statusBar).color;
      for (final background in [Colors.white, Colors.black, Colors.amber]) {
        final surface = Color.alphaBlend(scrim, background);
        expect(1.05 / (surface.computeLuminance() + .05), greaterThan(4.5));
      }
      expect(tester.getTopLeft(find.text('返回').first).dy,
          greaterThanOrEqualTo(40));
      expect(
          tester
              .getBottomLeft(find.byKey(const Key('player-tool-dock-portrait')))
              .dy,
          lessThanOrEqualTo(880 - 28));
      final old = players.single;
      final oldGeneration = opens.single.arguments['mediaGeneration'] as int;
      expect(find.byKey(cover.key!), findsOneWidget);
      old.handleNativeEvent(
          {'type': 'state', 'playing': true, 'buffering': false});
      old.handleNativeEvent(
          {'type': 'position', 'positionMs': 9000, 'durationMs': 60000});
      old.handleNativeEvent(
          {'type': 'videoSize', 'width': 1920, 'height': 1080});
      frame(old, null);
      frame(old, oldGeneration - 1);
      await advance();
      expect(find.byKey(cover.key!), findsOneWidget);

      // Exit before a slow open completes and immediately enter again.
      await tester.binding.handlePopRoute();
      await advance();
      final oldOpen = delay;
      delay = Completer<void>();
      await enter();
      expect(players, hasLength(2));
      expect(peakNative, 1, reason: '旧播放器尚未释放时不能申请第二个解码器');
      expect(opens, hasLength(1));
      oldRelease.complete();
      await advance();
      expect(opens, hasLength(2), reason: '弱网旧 open 不应阻塞重新进入');
      oldOpen.complete();
      await advance();
      final current = players.last;
      final generation = opens.last.arguments['mediaGeneration'] as int;
      frame(old, oldGeneration);
      await advance();
      expect(find.byKey(cover.key!), findsOneWidget);
      delay.complete();
      await advance();
      frame(current, generation);
      await advance();
      expect(find.byKey(cover.key!), findsNothing);
      expect(opens, hasLength(2));

      for (final key in ['player-progress-bar', 'player-tool-dock-portrait']) {
        final surface = tester.widget<Container>(find.byKey(Key(key)));
        final fill = (surface.decoration! as BoxDecoration).color!;
        expect(fill.a == 1, reduced || api == 12);
        for (final frameColor in [Colors.white, Colors.black, Colors.amber]) {
          final backdrop = Color.alphaBlend(fill, frameColor);
          final label = const Color(0xFFD1D1DA);
          expect(
              (label.computeLuminance() + .05) /
                  (backdrop.computeLuminance() + .05),
              greaterThan(4.5));
          final selected = Color.alphaBlend(const Color(0x2E3E9BFF), backdrop);
          expect(
              (const Color(0xFF80C0FF).computeLuminance() + .05) /
                  (selected.computeLuminance() + .05),
              greaterThan(4.5));
        }
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await advance();
      expect(opens.last.arguments['url'], 'https://localhost/2.mp4');
      final next = opens.last.arguments['mediaGeneration'] as int;
      expect(next, greaterThan(generation));
      frame(current, generation);
      await advance();
      expect(find.byKey(cover.key!), findsOneWidget);
      frame(current, next);
      await advance();
      expect(find.byKey(cover.key!), findsNothing);
      expect(opens, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
