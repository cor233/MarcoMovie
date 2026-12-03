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

  testWidgets(
      'phone HUD routes: expandable current episode, line, native track acknowledgments, subtitle clearance and back',
      (t) async {
    OhosRuntime.debugIsOhosOverride = true;
    OhosRuntime.debugDeviceTypeOverride = 'phone';
    addTearDown(OhosRuntime.resetForTesting);
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.init();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(430, 880);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const av = MethodChannel('com.pilipala.marcomovie/ohos_avplayer');
    final opens = <String>[];
    final switches = <Completer<bool?>>[];
    messenger.setMockMethodCallHandler(av, (call) async {
      if (call.method == 'create') return {'playerId': 16, 'textureId': 16};
      if (call.method == 'getTracks') {
        return [
          {'trackType': 0, 'index': 1, 'title': '原声', 'selected': true},
          {'trackType': 0, 'index': 2, 'title': '配音', 'selected': false},
          {'trackType': 0, 'index': 3, 'title': '解说', 'selected': false},
          {'trackType': 2, 'index': 4, 'title': '字幕甲', 'selected': true},
          {'trackType': 2, 'index': 5, 'title': '字幕乙', 'selected': false},
        ];
      }
      if (call.method == 'selectTrack' || call.method == 'deselectTrack') {
        final ack = Completer<bool?>();
        switches.add(ack);
        return ack.future;
      }
      if (call.method == 'open') opens.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(av, null));
    final native = OhosPlatformPlayer();
    final video = CmsVideo(id: 'work', title: '原影片', lines: [
      for (final line in ['主线', '备用线路'])
        CmsLine(name: line, id: line, episodes: [
          for (var i = 1; i <= 32; i++)
            CmsEpisode(
                name: '第${i.toString().padLeft(2, '0')}集',
                url: 'https://localhost/${line == '主线' ? 'a' : 'b'}/$i.mp4'),
        ]),
    ]);
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                    body: TextButton(
                  child: const Text('打开播放器'),
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => PlayerScreen(
                                site: const CmsSite(
                                    key: 'site',
                                    name: '站点',
                                    type: 1,
                                    api: 'https://localhost'),
                                video: video,
                                storage: storage,
                                initialLineIndex: 0,
                                initialEpisodeIndex: 19,
                                debugPlayer: Player(platformPlayer: native),
                                debugVideoSurface:
                                    const ColoredBox(color: Colors.white),
                              ))),
                )))));
    Future<void> advance() async {
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.pump();
    }

    Future<void> back() async {
      await t.binding.handlePopRoute();
      await advance();
      await advance();
    }

    final sheet = find.byKey(const Key('ohos-player-sheet-body'));
    Finder choice(int index) => find.byKey(ValueKey('ohos-choice-$index'));
    bool selected(int i) => t.widget<ListTile>(choice(i)).selected;
    Future<void> show(String label) async {
      await t.tap(find.text(label).hitTestable().first);
      await advance();
      await advance();
      expect(sheet, findsOneWidget);
    }

    await t.tap(find.text('打开播放器'));
    await advance();
    expect(opens.single, endsWith('/20.mp4'));
    native.handleNativeEvent({
      'type': 'firstFrame',
      'mediaGeneration': native.mediaGeneration,
      'width': 1920,
      'height': 1080
    });
    await advance();
    await show('选集');
    expect(choice(19).hitTestable(), findsOneWidget);
    expect(selected(19), isTrue);
    final collapsedHeight = t.getSize(sheet).height;
    await t.tap(find.text('展开'));
    await advance();
    expect(t.getSize(sheet).height, greaterThan(collapsedHeight));
    await t.tap(choice(20));
    await advance();
    await advance();
    expect(opens.last, endsWith('/a/21.mp4'));
    await show('线路');
    expect(selected(0), isTrue);
    await t.tap(choice(1));
    await advance();
    await advance();
    expect(opens.last, endsWith('/b/21.mp4'));
    await show('音轨');
    await t.tap(choice(1));
    await advance();
    expect(find.text('正在切换…'), findsOneWidget);
    expect(selected(0), isTrue);
    expect(selected(1), isFalse);
    switches.single.complete(null);
    await advance();
    expect(find.text('切换失败'), findsOneWidget);
    expect(selected(0), isTrue);
    await t.tap(find.text('重试'));
    await advance();
    switches.last.complete(true);
    await advance();
    expect(selected(1), isTrue);
    expect(find.text('正在切换…'), findsNothing);
    await back();
    expect(find.byType(PlayerScreen), findsOneWidget);
    await show('字幕');
    expect(selected(1), isTrue);
    native.handleNativeEvent({
      'type': 'subtitle',
      'mediaGeneration': native.mediaGeneration - 1,
      'text': '过期字幕'
    });
    native.handleNativeEvent({
      'type': 'subtitle',
      'mediaGeneration': native.mediaGeneration,
      'text': '当前字幕',
      'startMs': 0,
      'durationMs': 3000
    });
    await advance();
    expect(find.text('过期字幕', skipOffstage: false), findsNothing);
    final safeArea = t.widget<Padding>(
        find.byKey(const Key('ohos-video-safe-area'), skipOffstage: false));
    expect((safeArea.padding as EdgeInsets).bottom,
        closeTo(t.getSize(sheet).height, 1));
    final caption = find.byKey(const Key('ohos-caption'), skipOffstage: false);
    expect(
        t.getBottomLeft(caption).dy, lessThanOrEqualTo(t.getTopLeft(sheet).dy));
    await t.tap(choice(0));
    await advance();
    expect(selected(1), isTrue);
    switches.last.complete(false);
    await advance();
    expect(find.text('重试'), findsOneWidget);
    await t.tap(find.text('重试'));
    await advance();
    switches.last.complete(true);
    await advance();
    expect(selected(0), isTrue);
    expect(caption, findsNothing);
    await back();
    expect(sheet, findsNothing);
    expect(find.byType(PlayerScreen), findsOneWidget);
    // An acknowledgment for a closed sheet belongs to its original episode.
    await show('音轨');
    await t.tap(choice(2));
    await advance();
    expect(find.text('正在切换…'), findsOneWidget);
    await back();
    await t.sendKeyEvent(LogicalKeyboardKey.keyN);
    await advance();
    switches.last.complete(true);
    await advance();
    expect(native.state.track.audio.id, '1');
    await back();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.text('打开播放器'), findsOneWidget);
  });
}
