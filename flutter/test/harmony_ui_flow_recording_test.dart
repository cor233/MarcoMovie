// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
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
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/ui/player_screen.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/main.dart';
import 'package:marco_movie/ui/apple_theme.dart';
import 'package:marco_movie/ui/detail_screen.dart';
import 'package:marco_movie/ui/ohos_hero_artwork.dart';
import 'package:marco_movie/ui/onboarding/onboarding_prefs.dart';
import 'package:marco_movie/ui/poster_image.dart';
import 'package:marco_movie/ui/tv/tv_detail_screen.dart';
import 'package:marco_movie/ui/tv/tv_focus_widgets.dart';

import 'test_storage_helper.dart';

const _origin = 'https://open-film.example';
const _fixture = 'test/fixtures/harmony_art';
const _captureKey = ValueKey('harmony-viewport');
final _catalog = [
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
    'vod_play_url':
        [for (int i = 1; i <= 12; i++) '第$i集\$$_origin/ep$i.mp4'].join('#'),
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

// The two full-resolution backdrops and transparent titles are the exact Apple
// TV showcase assets at 0c5662f7. The third card exercises missing HD art.
const _filmId = 'film-a';
const _secondFilm = 'film-b';
// Translate the actor's face from original 07_3f.jpg (3840 x 1600) into
// Apple TV's native-resolution crop (left 244, top 8, 2816 x 1584).
const _movieFocus = Offset((.57 * 3840 - 244) / 2816, (.33 * 1600 - 8) / 1584);
final _appleCatalog = [
  {
    'vod_id': _filmId,
    'vod_name': 'Tears of Steel',
    'vod_pic': '$_origin/apple-tv/film-a-backdrop.png',
    'vod_backdrop': '$_origin/apple-tv/film-a-backdrop.png',
    'vod_clearlogo': '$_origin/apple-tv/film-a-clearlogo.png',
    'vod_backdrop_focus_x': _movieFocus.dx,
    'vod_backdrop_focus_y': _movieFocus.dy,
    'vod_year': '2012',
    'vod_area': '荷兰',
    'vod_remarks': '科幻短片',
    'vod_content': '在未来的阿姆斯特丹，一队科学家和士兵试图重演一段往事，阻止机器人摧毁人类。',
    'vod_play_from': '开放电影',
    'vod_play_url': '正片\$$_origin/steel.mp4',
  },
  {
    'vod_id': _secondFilm,
    'vod_name': 'The Daily Dweebs',
    'vod_pic': '$_origin/apple-tv/film-b-backdrop.png',
    'vod_backdrop': '$_origin/apple-tv/film-b-backdrop.png',
    'vod_clearlogo': '$_origin/apple-tv/film-b-clearlogo.png',
    'vod_backdrop_focus_x': .60,
    'vod_backdrop_focus_y': .42,
    'vod_year': '2017',
    'vod_remarks': '动画短片',
    'vod_content': '傍晚的后院，小狗 Dixey 等着吃晚饭。一只来访的母鸡，让平常的一餐变成了一场意外。',
    'vod_play_from': '开放电影',
    'vod_play_url': '正片\$$_origin/dweebs.mp4',
  },
  _catalog.last,
];
const _appleFiles = [
  ('apple-tv/film-a-backdrop.png', 'Tears of Steel'),
  ('apple-tv/film-a-clearlogo.png', ''),
  ('apple-tv/film-b-backdrop.png', 'The Daily Dweebs'),
  ('apple-tv/film-b-clearlogo.png', ''),
  ('dream.png', '大象之梦'),
];

Future<void> _loadCaptureFonts(String path) async {
  final data = ByteData.sublistView(await File(path).readAsBytes());
  for (final family in [
    'Roboto',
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

Future<void> _loadSdkFonts(String directory) async {
  for (final (family, filename) in [
    ('HarmonyOS Sans', 'HarmonyOS_Sans.ttf'),
    ('HarmonyOS Sans SC', 'HarmonyOS_Sans_SC.ttf'),
    ('HM Symbol', 'HMSymbolVF.ttf'),
  ]) {
    final bytes = await File('$directory/$filename').readAsBytes();
    await (FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(bytes))))
        .load();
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

/// Record only frames rendered by the real widget tree. Time moves in fixed
/// 50 ms steps, including between pointer moves and while sheets animate.
class _Recorder {
  _Recorder(this.tester, this.dir, this.name);
  final WidgetTester tester;
  final String dir, name;
  final stillsOnly = Platform.environment['MARCO_FLOW_STILLS'] == '1';
  late Process ffmpeg;
  late Future<String> errors;
  final events = <Map<String, dynamic>>[];
  int frame = 0;
  late Size size;

  Future<void> start(Size dimensions) async {
    size = dimensions;
    await tester.runAsync(() async {
      await Directory(dir).create(recursive: true);
      if (stillsOnly) return;
      ffmpeg = await Process.start('ffmpeg', [
        '-hide_banner',
        '-loglevel',
        'error',
        '-nostdin',
        '-y',
        '-f',
        'rawvideo',
        '-pixel_format',
        'rgba',
        '-video_size',
        '${size.width.toInt()}x${size.height.toInt()}',
        '-framerate',
        '20',
        '-i',
        'pipe:0',
        '-an',
        '-c:v',
        'libx264',
        '-threads',
        '2',
        '-preset',
        'veryfast',
        '-crf',
        '18',
        '-pix_fmt',
        'yuv420p',
        '-movflags',
        '+faststart',
        '$dir/$name.mp4',
      ]);
      errors = ffmpeg.stderr.transform(utf8.decoder).join();
    });
  }

  void note(String action, [Map<String, dynamic> details = const {}]) {
    events.add(
        {'frame': frame, 'seconds': frame / 20, 'action': action, ...details});
  }

  Future<void> frames(int count) async {
    for (int i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (stillsOnly) {
        frame++;
        continue;
      }
      final b =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
      await tester.runAsync(() async {
        final original = await b.toImage(pixelRatio: 1);
        ui.Image img = original;
        if (original.width != size.width.toInt() ||
            original.height != size.height.toInt()) {
          // MP4 has a fixed canvas; pad live split-window frames at native scale.
          final picture = ui.PictureRecorder();
          final canvas = Canvas(picture);
          canvas.drawColor(const Color(0xff242424), BlendMode.src);
          canvas.drawImage(
              original,
              Offset((size.width - original.width) / 2,
                  (size.height - original.height) / 2),
              Paint());
          final rendered = picture.endRecording();
          img = await rendered.toImage(size.width.toInt(), size.height.toInt());
          rendered.dispose();
          original.dispose();
        }
        try {
          final data =
              await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
          ffmpeg.stdin.add(
              data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
          await ffmpeg.stdin.flush();
        } finally {
          img.dispose();
        }
      });
      frame++;
    }
  }

  Future<void> snapshot(String label) async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
    await tester.runAsync(() async {
      final image = await boundary.toImage(
          pixelRatio: stillsOnly ? tester.view.devicePixelRatio : 1);
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final filename = stillsOnly && label == 'full-home'
            ? '$name-home.png'
            : '$name-$label.png';
        await File('$dir/$filename').writeAsBytes(
            png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
      } finally {
        image.dispose();
      }
    });
    note('captured $label');
  }

  Future<void> finish() async {
    await tester.runAsync(() async {
      if (!stillsOnly) {
        await ffmpeg.stdin.close();
        final status = await ffmpeg.exitCode;
        final log = await errors;
        if (status != 0) throw StateError('encoder exited $status: $log');
      }
      await File('$dir/$name.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert({
        'recording':
            'Flutter Linux software renderer; touch navigation uses the Flutter fallback. Native player MethodChannel and events simulated, texture has no video image. Original production screens, no post-render replacements.',
        'fps': 20,
        'frames': frame,
        'logicalWindow': [size.width, size.height],
        'events': events
      }));
    });
  }
}

const _av = MethodChannel('com.pilipala.marcomovie/ohos_avplayer');
const _events = EventChannel('com.pilipala.marcomovie/ohos_avplayer/events/27');

class _Channel {
  _Channel(this.rec);
  final _Recorder rec;
  MockStreamHandlerEventSink? sink;
  int position = 147000;
  int track = 1;
  bool opened = false;
  int generation = 0;
  Completer<bool>? selection;
  final calls = <String>[];
  List<Map<String, dynamic>> get tracks => [
        {'index': 0, 'trackType': 1, 'codec': 'h264', 'title': 'H.264'},
        {
          'index': 1,
          'trackType': 0,
          'codec': 'aac',
          'title': '国语',
          'language': 'zh',
          'selected': track == 1
        },
        {
          'index': 2,
          'trackType': 0,
          'codec': 'aac',
          'title': 'English',
          'language': 'en',
          'selected': track == 2
        },
        {
          'index': 3,
          'trackType': 2,
          'codec': 'subrip',
          'title': '中文字幕',
          'language': 'zh',
          'selected': false
        },
      ];

  void bind() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockStreamHandler(
        _events,
        MockStreamHandler.inline(onListen: (_, events) {
          sink = events;
        }, onCancel: (_) {
          sink = null;
        }));
    m.setMockMethodCallHandler(_av, (call) async {
      calls.add(call.method);
      final args = Map<String, dynamic>.from(call.arguments as Map? ?? {});
      if (call.method == 'create') return {'playerId': 27, 'textureId': 27};
      if (call.method == 'getTracks') return tracks;
      if (call.method == 'open') {
        position = args['startPositionMs'] as int? ?? 0;
        generation = args['mediaGeneration'] as int? ?? 0;
        opened = true;
        rec.note('mock native open',
            {'url': args['url'], 'startPositionMs': position});
      }
      if (call.method == 'selectTrack') {
        rec.note('mock native selectTrack requested', {'index': args['index']});
        selection = Completer<bool>();
        final ack = await selection!.future;
        if (ack) track = args['index'] as int;
        return ack;
      }
      return true;
    });
    addTearDown(() {
      m.setMockStreamHandler(_events, null);
      m.setMockMethodCallHandler(_av, null);
      if (selection?.isCompleted == false) selection!.complete(false);
    });
  }

  void publish() {
    if (!opened) return;
    sink?.success({'type': 'videoSize', 'width': 1280, 'height': 720});
    sink?.success({
      'type': 'firstFrame',
      'mediaGeneration': generation,
      'width': 1280,
      'height': 720
    });
    sink?.success({
      'type': 'position',
      'positionMs': position,
      'durationMs': 1512000,
      'bufferedMs': position + 15000
    });
    sink?.success({
      'type': 'state',
      'playing': true,
      'buffering': false,
      'completed': false
    });
    rec.note(
        'mock native metadata and playing state', {'positionMs': position});
  }
}

Finder _words(String word) => find.textContaining(word, findRichText: true);
String _dump() => find
    .byType(Text)
    .evaluate()
    .map((e) => (e.widget as Text).data ?? '')
    .where((s) => s.trim().isNotEmpty)
    .toSet()
    .join(' | ');
Future<bool> _press(
    WidgetTester t, _Recorder rec, String action, List<Finder> options) async {
  for (final option in options) {
    final hit = option.hitTestable();
    if (hit.evaluate().isNotEmpty) {
      rec.note(action);
      await t.tap(hit.first);
      await rec.frames(8);
      return true;
    }
  }
  rec.note('control unavailable',
      {'actionRequested': action, 'visibleText': _dump()});
  return false;
}

Future<void> _artworkFlow(
    WidgetTester t, _Recorder rec, String scenario, Finder hero) async {
  String? focusedId() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<TvFocusablePosterCard>()
      ?.video
      .id;
  String heroId() => t.widget<OhosFeaturedHero>(hero).video.id;
  Finder art(bool logo) => find.descendant(
      of: hero,
      matching: find
          .byWidgetPredicate((w) => w is OhosHeroArtwork && w.logo == logo));
  final stage = find.byKey(const Key('ohos-immersive-hero-stage'));
  expect(stage, findsOneWidget);
  final primary = find.byKey(const ValueKey('ohos-home-play')).hitTestable();
  expect(primary, findsOneWidget);
  final photo =
      find.descendant(of: art(false), matching: find.byType(RawImage));
  final artwork = t.widget<RawImage>(photo);
  final native = artwork.image!;
  final bounds = t.getRect(photo);
  final source = Size(native.width.toDouble(), native.height.toDouble());
  final fit = applyBoxFit(artwork.fit ?? BoxFit.scaleDown, source, bounds.size);
  final align = artwork.alignment.resolve(TextDirection.ltr);
  final crop = align.inscribe(fit.source, Offset.zero & source);
  final destination = align.inscribe(fit.destination, bounds);
  final centre =
      Offset(source.width * _movieFocus.dx, source.height * _movieFocus.dy);
  expect(crop.contains(centre), isTrue,
      reason: 'the subject of the film still must remain in frame');
  final projected = Offset(
      destination.left +
          (centre.dx - crop.left) * destination.width / crop.width,
      destination.top +
          (centre.dy - crop.top) * destination.height / crop.height);
  rec.note('initial stage', {
    'film': heroId(),
    'suppliedFocus': [_movieFocus.dx, _movieFocus.dy],
    'originalScenePixels': [2816, 1584],
    'stage': t.getRect(stage).toString(),
    'decodedPixels': [source.width, source.height],
    'visibleSourceFraction': [
      crop.left / source.width,
      crop.top / source.height,
      crop.right / source.width,
      crop.bottom / source.height
    ],
    'projectedSubjectCentre': [projected.dx, projected.dy],
    'cta': t.getRect(primary).toString()
  });
  expect(heroId(), _filmId);
  await rec.snapshot('full-home');
  if (scenario == 'artwork') {
    if (Platform.environment['MARCO_FLOW_CHECK_FILTER'] == '1') {
      final filter = find.byKey(const ValueKey('home-filter-button'));
      final window = MediaQuery.sizeOf(t.element(primary));
      final resting = t.getRect(filter);
      expect(resting.top, greaterThanOrEqualTo(window.height));
      expect(filter.hitTestable(), findsNothing);
      await t.dragFrom(Offset(window.width / 2, window.height * .75),
          Offset(0, -window.height * .42));
      await rec.frames(12);
      final revealed = t.getRect(filter.hitTestable());
      expect(find.text('多维片库筛选'), findsNothing);
      await t.tap(filter.hitTestable());
      await rec.frames(8);
      expect(find.text('多维片库筛选'), findsOneWidget);
      rec.note('phone filter opened after scrolling', {
        'initialFilterBounds': resting.toString(),
        'visibleFilterBounds': revealed.toString(),
        'windowHeight': window.height,
      });
    }
    return;
  }
  Future<void> key(LogicalKeyboardKey key, {int frames = 2}) async {
    await t.sendKeyEvent(key);
    await rec.frames(frames);
    rec.note('remote ${key.keyLabel}', {
      'focusVideo': focusedId(),
      'heroVideo': hero.evaluate().isEmpty ? null : heroId()
    });
  }

  Future<void> settled(String id) async {
    for (int i = 0; i < 22 && heroId() != id; i++) {
      await rec.frames(1);
    }
    expect(heroId(), id);
    expect(t.widget<OhosHeroArtwork>(art(true)).video.id, id);
    final title = _appleCatalog
        .firstWhere((v) => v['vod_id'] == id)['vod_name']! as String;
    if (id == _filmId || id == _secondFilm) {
      expect(find.descendant(of: art(true), matching: find.byType(RawImage)),
          findsOneWidget);
    } else {
      expect(find.descendant(of: art(true), matching: find.text(title)),
          findsOneWidget);
      expect(find.descendant(of: art(false), matching: find.byType(RawImage)),
          findsNothing);
    }
    rec.note('focus and artwork committed',
        {'id': id, 'title': title, 'visibleText': _dump()});
  }

  for (int i = 0; i < 12 && focusedId() == null; i++) {
    await key(LogicalKeyboardKey.arrowDown);
  }
  expect(focusedId(), _filmId);
  await settled(_filmId);
  await rec.snapshot('first-focused');
  await key(LogicalKeyboardKey.arrowRight, frames: 1);
  expect(focusedId(), _secondFilm);
  await key(LogicalKeyboardKey.arrowLeft, frames: 1);
  expect(focusedId(), _filmId);
  await rec.frames(8);
  await settled(_filmId);
  for (final id in [_secondFilm, 'ed']) {
    await key(LogicalKeyboardKey.arrowRight, frames: 12);
    expect(focusedId(), id);
    await settled(id);
    await rec.snapshot('focused-$id');
    if (id == _secondFilm) {
      await key(LogicalKeyboardKey.arrowUp, frames: 7);
      await key(LogicalKeyboardKey.arrowUp, frames: 7);
      await key(LogicalKeyboardKey.pageUp, frames: 12);
      expect(heroId(), _secondFilm);
      rec.note('second film after upward traversal',
          {'stage': t.getRect(stage).toString()});
      await rec.snapshot('second-film-stage');
      for (int i = 0; i < 12 && focusedId() == null; i++) {
        await key(LogicalKeyboardKey.arrowDown);
      }
      // Directional traversal lands on the closest card to the upper control.
      if (focusedId() == _filmId) {
        await key(LogicalKeyboardKey.arrowRight, frames: 7);
      } else if (focusedId() == 'ed') {
        await key(LogicalKeyboardKey.arrowLeft, frames: 7);
      }
      expect(focusedId(), _secondFilm);
    }
  }
  // Return through the second HD film, then activate the original title.
  for (final id in [_secondFilm, _filmId]) {
    await key(LogicalKeyboardKey.arrowLeft, frames: 12);
    await settled(id);
  }
  await key(LogicalKeyboardKey.enter, frames: 12);
  expect(find.byType(TvDetailScreen), findsOneWidget);
  rec.note('remote confirmed detail', {'visibleText': _dump()});
  await rec.snapshot('detail');
  await key(LogicalKeyboardKey.escape, frames: 12);
  expect(find.byType(TvDetailScreen), findsNothing);
  expect(focusedId(), _filmId);
  expect(heroId(), _filmId);
  rec.note('remote returned home',
      {'focusVideo': focusedId(), 'heroVideo': heroId()});
  await rec.frames(8);
}

/// Change the host view metrics on one live app. Flutter receives the hinge as
/// a display feature, as it would from a device engine supporting this signal.
Future<void> _foldDockFlow(WidgetTester t, _Recorder rec) async {
  final tab = find.byKey(const ValueKey('ohos-nav-2'));
  await t.tap(tab);
  await rec.frames(8);
  expect(await _press(t, rec, 'select history', [find.text('观看历史')]), isTrue);

  Future<void> capturePosture(String label, Size window, [Rect? hinge]) async {
    t.view.physicalSize = window;
    t.view.displayFeatures = [
      if (hinge != null)
        ui.DisplayFeature(
          bounds: hinge,
          type: ui.DisplayFeatureType.hinge,
          state: ui.DisplayFeatureState.postureFlat,
        ),
    ];
    await rec.frames(15);
    final dock = find.byKey(const ValueKey('ohos-floating-dock'));
    expect(dock, findsOneWidget);
    expect(t.getSemantics(tab).flagsCollection.isSelected, ui.Tristate.isTrue);
    expect(find.text('Tears of Steel'), findsWidgets);
    final rect = t.getRect(dock);
    final items = [
      for (int i = 0; i < 4; i++)
        t.getRect(find.byKey(ValueKey('ohos-nav-$i')).hitTestable()),
    ];
    final media = MediaQuery.of(t.element(tab));
    if (hinge != null) {
      expect(media.displayFeatures.any((feature) => feature.bounds == hinge),
          isTrue,
          reason: 'the hinge must reach the running application');
      for (final item in items) {
        expect(item.overlaps(hinge), isFalse,
            reason: 'an actionable destination overlaps the hinge');
      }
    }
    rec.note('retained library history', {
      'posture': label,
      'window': [window.width, window.height],
      'simulatedHinge': hinge?.toString(),
      'safeBottom': media.viewPadding.bottom,
      'selectedTab': '片库',
      'bookmarkFilm': 'Tears of Steel',
      'dockBounds': rect.toString(),
      'destinations': [for (final item in items) item.toString()],
    });
    await rec.snapshot(label);
  }

  await capturePosture('folded', const Size(390, 844));
  await capturePosture('unfolded-hinge', const Size(960, 760),
      const Rect.fromLTWH(472, 0, 16, 760));
  await capturePosture('split-window', const Size(560, 760));
}

Future<void> _libraryFlow(WidgetTester t, _Recorder rec, _Channel channel,
    Size size, StorageService storage) async {
  await _press(t, rec, 'open library', [find.text('片库'), find.byTooltip('片库')]);
  await _press(t, rec, 'library history', [find.text('观看历史'), _words('观看历史')]);
  await _press(t, rec, 'select bookmarked film', [find.text('大雄兔')]);
  final details = find.byKey(const ValueKey('ohos-library-detail'));
  expect(details, findsOneWidget, reason: _dump());
  rec.note('wide selected film', {'visibleText': _dump()});
  await rec.snapshot('wide-history-detail');
  for (final width in [640.0, 1100.0]) {
    t.view.physicalSize = Size(width, size.height);
    await rec.frames(10);
    expect(details, findsOneWidget);
    rec.note(
        'resize with film selected', {'width': width, 'visibleText': _dump()});
    await rec.snapshot(width == 640 ? 'narrow-detail' : 'restored-wide');
    final opened = await _press(t, rec, 'resume episode from selected detail', [
      find.descendant(of: details, matching: _words('播放')),
      find.descendant(of: details, matching: _words('继续观看'))
    ]);
    expect(opened, isTrue);
    await rec.frames(8);
    channel.publish();
    await rec.frames(9);
    expect(find.byType(PlayerScreen), findsOneWidget);
    await t.binding.handlePopRoute();
    await rec.frames(12);
    expect(details, findsOneWidget);
    rec.note(
        'back to original detail', {'width': width, 'visibleText': _dump()});
  }
  await t.binding.handlePopRoute();
  await rec.frames(10);
  expect(find.byType(DetailScreen), findsNothing);
  expect(find.text('选择影片查看详情'), findsOneWidget);
  final entry = storage.getWatchHistory().single;
  expect(entry.id, 'bbb');
  expect(entry.index, 4);
  expect(entry.position, 147000);
  rec.note('returned to library', {
    'historyEpisode': entry.episode,
    'positionMs': entry.position,
    'visibleText': _dump()
  });
}

Future<void> _navigationFlow(WidgetTester t, _Recorder rec) async {
  await rec.snapshot('home');
  final button = find.byKey(const ValueKey('ohos-home-play'));
  final press = await t.startGesture(t.getCenter(button));
  await rec.frames(2);
  await rec.snapshot('play-pressed');
  // Sliding out before release cancels the real recognizer.
  await press.moveBy(const Offset(0, -85));
  await rec.frames(3);
  await press.up();
  await rec.frames(4);
  expect(find.byType(PlayerScreen), findsNothing);
  for (final tab in [2, 3, 1, 0]) {
    final dest = find.byKey(ValueKey('ohos-nav-$tab'));
    final indicator = find.byKey(const ValueKey('ohos-nav-indicator'));
    final before = t.getCenter(indicator).dx;
    rec.note('touch bottom tab', {'tab': tab, 'indicatorStart': before});
    await t.tap(dest);
    await rec.frames(3);
    final middle = t.getCenter(indicator).dx;
    if (tab == 3) await rec.snapshot('tab-transition');
    await rec.frames(5);
    rec.note('settled tab', {
      'tab': tab,
      'indicatorMiddle': middle,
      'indicatorEnd': t.getCenter(indicator).dx
    });
  }
  final drag = await t.startGesture(const Offset(163, 520));
  for (int i = 1; i <= 12; i++) {
    await drag.moveTo(Offset(163, 520 - i * 16));
    await rec.frames(1);
  }
  await drag.up();
  await rec.frames(8);
  await rec.snapshot('scroll');
}

Future<void> _resumeFlow(WidgetTester t, _Recorder rec, _Channel channel,
    Size size, StorageService storage, Finder hero) async {
  await _press(t, rec, 'open details',
      [find.descendant(of: hero, matching: find.text('详情')), find.text('大雄兔')]);
  await rec.frames(10);
  rec.note('detail before half-swipe', {'visibleText': _dump()});
  final g = await t.startGesture(Offset(2, size.height * .53));
  rec.note('edge drag to 44% then reverse and release');
  for (int i = 1; i <= 9; i++) {
    await g.moveTo(Offset(size.width * .44 * i / 9, size.height * .53));
    await rec.frames(1);
  }
  await rec.frames(3);
  final detailFinder = find.byType(DetailScreen);
  final route = detailFinder.evaluate().isEmpty
      ? null
      : ModalRoute.of(detailFinder.evaluate().first);
  rec.note('half drag sample', {'routeAnimation': route?.animation?.value});
  await rec.snapshot('half-swipe');
  for (int i = 8; i >= 1; i--) {
    await g.moveTo(Offset(size.width * .44 * i / 9, size.height * .53));
    await rec.frames(1);
  }
  await g.up();
  await rec.frames(8);
  rec.note('after cancelled drag', {
    'details': find.byType(DetailScreen).evaluate().isNotEmpty ||
        find.byType(TvDetailScreen).evaluate().isNotEmpty,
    'visibleText': _dump()
  });
  final hasDetails = find.byType(DetailScreen).evaluate().isNotEmpty ||
      find.byType(TvDetailScreen).evaluate().isNotEmpty;
  if (hasDetails) {
    await rec.snapshot('swipe-cancelled');
    if (find.byKey(const Key('ohos-back-gesture')).evaluate().isNotEmpty ||
        (route?.animation?.value != null &&
            rec.events.any((e) =>
                e['action'] == 'half drag sample' &&
                (e['routeAnimation'] as double? ?? 1) < .99))) {
      final back = await t.startGesture(Offset(2, size.height * .52));
      rec.note('complete edge swipe');
      for (int i = 1; i <= 11; i++) {
        await back.moveTo(Offset(size.width * .76 * i / 11, size.height * .52));
        await rec.frames(1);
      }
      await back.up();
      await rec.frames(10);
    }
    if (find.byType(DetailScreen).evaluate().isNotEmpty ||
        find.byType(TvDetailScreen).evaluate().isNotEmpty) {
      await t.binding.handlePopRoute();
      await rec.frames(10);
    }
  }
  await _press(t, rec, 'resume from home', [
    find.byKey(const ValueKey('ohos-home-play')),
    find.descendant(of: hero, matching: _words('继续观看')),
    find.descendant(of: hero, matching: _words('播放'))
  ]);
  await rec.frames(12);
  channel.publish();
  await rec.frames(8);
  rec.note('player controls', {
    'player': find.byType(PlayerScreen).evaluate().isNotEmpty,
    'visibleText': _dump()
  });
  final episodes = await _press(
      t, rec, 'open episodes', [_words('选集'), find.byTooltip('选集')]);
  if (episodes) {
    final body = find.byKey(const Key('ohos-player-sheet-body'));
    rec.note('episodes sheet', {
      'height': body.evaluate().isEmpty ? null : t.getSize(body).height,
      'visibleText': _dump()
    });
    await rec.frames(8);
    if (body.evaluate().isNotEmpty) {
      await rec.snapshot('episodes');
      if (find.text('展开').hitTestable().evaluate().isNotEmpty) {
        await _press(t, rec, 'expand episode chooser', [find.text('展开')]);
        await rec.snapshot('expanded-episodes');
      }
    }
    final closed = await _press(t, rec, 'close episodes sheet',
        [find.byTooltip('关闭'), find.text('关闭')]);
    if (!closed) {
      await t.binding.handlePopRoute();
      await rec.frames(12);
    }
  }
  // Expose an offscreen action with real pointer movement on its toolbar.
  final audioText = find.text('音轨');
  for (int pan = 0;
      pan < 6 &&
          audioText.evaluate().isNotEmpty &&
          audioText.hitTestable().evaluate().isEmpty;
      pan++) {
    final scroll = Scrollable.maybeOf(audioText.first.evaluate().single);
    if (scroll == null ||
        axisDirectionToAxis(scroll.axisDirection) != Axis.horizontal) {
      break;
    }
    final r = t.getRect(find.byWidget(scroll.widget));
    final start = Offset(r.left + r.width * .8, r.center.dy);
    final panGesture = await t.startGesture(start);
    rec.note('scroll player action bar to audio');
    for (int i = 1; i <= 6; i++) {
      await panGesture.moveTo(start - Offset(r.width * .65 * i / 6, 0));
      await rec.frames(1);
    }
    await panGesture.up();
    await rec.frames(2);
  }
  final audio =
      await _press(t, rec, 'open audio', [_words('音轨'), find.byTooltip('音轨')]);
  if (!audio) {
    await _press(t, rec, 'open more', [_words('更多'), find.byTooltip('更多')]);
    await _press(
        t, rec, 'audio from more', [_words('音轨'), find.byTooltip('音轨')]);
  }
  final chosen = await _press(t, rec, 'choose English', [_words('English')]);
  expect(chosen, isTrue, reason: _dump());
  if (channel.selection?.isCompleted == false) {
    await rec.frames(6);
    if (find.byKey(const Key('ohos-player-sheet')).evaluate().isNotEmpty) {
      await rec.snapshot('track-pending');
    }
    rec.note('mock native selectTrack acknowledged');
    channel.selection!.complete(true);
    await rec.frames(10);
    if (find.byKey(const Key('ohos-player-sheet')).evaluate().isNotEmpty) {
      await rec.snapshot('track-confirmed');
    }
  }
  rec.note('back toward home', {'visibleText': _dump()});
  for (int i = 0; i < 5; i++) {
    if (find.byType(OhosFeaturedHero).hitTestable().evaluate().isNotEmpty) {
      break;
    }
    await t.binding.handlePopRoute();
    await rec.frames(8);
  }
  expect(channel.track, 2);
  expect(find.byType(OhosFeaturedHero), findsOneWidget);
  final saved = storage.getWatchHistory().single;
  expect(saved.id, 'bbb');
  expect(saved.index, 4);
  expect(saved.position, 147000);
  rec.note('end', {
    'visibleText': _dump(),
    'nativeCalls': channel.calls,
    'history': storage
        .getWatchHistory()
        .map(
            (h) => {'id': h.id, 'episode': h.episode, 'positionMs': h.position})
        .toList()
  });
  await rec.frames(12);
}

void main() {
  final out = Platform.environment['MARCO_FLOW_DIR'];
  final device = Platform.environment['MARCO_FLOW_DEVICE'] ?? 'phone';
  final font = Platform.environment['MARCO_UI_CAPTURE_FONT'];
  final sdkFonts = Platform.environment['MARCO_HARMONY_FONTS'];
  final api =
      int.tryParse(Platform.environment['MARCO_FLOW_API'] ?? '26') ?? 26;
  final theme = Platform.environment['MARCO_FLOW_THEME'] ?? 'dark';
  final scenario = Platform.environment['MARCO_FLOW_SCENE'] ?? 'resume';
  final apple = {'artwork', 'remote', 'fold-dock'}.contains(scenario);
  testWidgets('record episode 5 through the production HarmonyOS routes',
      (t) async {
    final size = device == 'tv'
        ? const Size(1920, 1080)
        : (device == 'tablet' || device == '2in1')
            ? const Size(1100, 760)
            : const Size(390, 844);
    final pixelRatio = scenario == 'artwork'
        ? switch (device) { 'phone' => 2.0, 'tablet' => 1.5, _ => 1.0 }
        : 1.0;
    t.view.devicePixelRatio = pixelRatio;
    t.view.physicalSize = size * pixelRatio;
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    if (scenario == 'fold-dock') {
      t.view.padding = const FakeViewPadding(top: 28, bottom: 24);
      t.view.viewPadding = t.view.padding;
      addTearDown(t.view.resetPadding);
      addTearDown(t.view.resetViewPadding);
      addTearDown(t.view.resetDisplayFeatures);
    }
    OhosRuntime.debugIsOhosOverride = true;
    OhosRuntime.debugDeviceTypeOverride = device;
    addTearDown(OhosRuntime.resetForTesting);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(OhosRuntime.systemChannel, (call) async {
      if (call.method == 'getDeviceProfile') {
        return {
          'deviceType': device, 'sdkApiVersion': api,
          'interactiveMaterials': api >= 26,
          // Unicode values in the API 26 Previewer HMSymbolVF cmap. The real
          // application obtains these values from ResourceManager.getSymbol.
          'navigationSymbols': sdkFonts == null
              ? {}
              : {
                  'home': 0xf0027,
                  'live': 0xf0279,
                  'library': 0xf0583,
                  'settings': 0xf0020
                }
        };
      }
      if (call.method == 'getPackageInfo') {
        return {'versionName': '0.1.0', 'versionCode': 1};
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(OhosRuntime.systemChannel, null));
    await OhosRuntime.ensureInitialized();
    AppleTheme.mode.value = theme == 'light' ? ThemeMode.light : ThemeMode.dark;
    addTearDown(() => AppleTheme.mode.value = ThemeMode.system);
    if (font != null) await t.runAsync(() => _loadCaptureFonts(font));
    if (sdkFonts != null) await t.runAsync(() => _loadSdkFonts(sdkFonts));
    final rec = _Recorder(
        t,
        out!,
        scenario == 'resume' || scenario == 'artwork'
            ? device
            : '$device-$scenario-$theme-api$api');
    await rec.start(scenario == 'fold-dock' ? const Size(960, 844) : size);
    final channel = _Channel(rec)..bind();
    final storage = await initTestStorage(initialPrefs: {
      StorageService.keyShowCuratedDiscovery: false,
      if (scenario == 'remote') StorageService.keyShowContinueWatching: false,
      OnboardingPrefs.doneVersionKey: OnboardingPrefs.currentVersion,
      OnboardingPrefs.officialChannelNoticeVersionKey:
          OnboardingPrefs.currentOfficialChannelNoticeVersion
    });
    await storage.saveConfig(jsonEncode({
      'sites': [
        {'key': 'open', 'name': '开放电影', 'type': 1, 'api': '$_origin/vod'}
      ]
    }));
    final site = storage.loadSavedConfig()!.sites.first;
    await storage.upsertWatchHistory(
        WatchHistoryEntry(
            site: site.key,
            sourceId: site.historySourceId,
            id: apple ? _filmId : 'bbb',
            title: apple ? 'Tears of Steel' : '大雄兔',
            poster: apple
                ? '$_origin/apple-tv/film-a-backdrop.png'
                : '$_origin/bunny.png',
            line: '开放电影',
            episode: apple ? '正片' : '第5集',
            index: apple ? 0 : 4,
            episodeUrl: apple ? '$_origin/steel.mp4' : '$_origin/ep5.mp4',
            position: 147000,
            duration: apple ? 734000 : 1512000,
            updated: 1717000000000),
        immediate: true,
        triggerSync: false);
    await t.runAsync(() async {
      for (final pair in (apple
          ? _appleFiles
          : [
              ('bunny.png', '大雄兔'),
              ('dream.png', '大象之梦'),
              ('bunny-title.png', '')
            ])) {
        PosterLoader.seedMemoryForTest('$_origin/${pair.$1}',
            await File('$_fixture/${pair.$1}').readAsBytes(),
            title: pair.$2, asHd: true);
      }
    });
    final client = CmsClient(client: MockClient((r) async {
      final ids = r.url.queryParameters['ids'];
      final movies = apple ? _appleCatalog : _catalog;
      final rows = r.url.queryParameters.containsKey('wd')
          ? []
          : movies.where((v) => ids == null || v['vod_id'] == ids).toList();
      return http.Response(
          jsonEncode({
            'class': [
              {'type_id': 1, 'type_name': '动画'}
            ],
            'list': rows,
            'page': 1,
            'pagecount': 1
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'});
    }));
    await t.pumpWidget(RepaintBoundary(
        key: _captureKey,
        child: MarcoMovieApp(storage: storage, client: client)));
    await _waitForArtwork(t);
    try {
      rec.note('home', {
        'simulatedDeviceProfile': device,
        'simulatedApi': api,
        'theme': theme,
        'scenario': scenario,
        'sdkFontsLoaded': sdkFonts != null,
        'textScale': t.platformDispatcher.textScaleFactor,
        'pixelRatio': t.view.devicePixelRatio,
        'historyEpisode': apple ? '正片' : '第5集',
        'historyPositionMs': 147000,
        'visibleText': _dump()
      });
      await rec.frames(15);
      final hero = find.byType(OhosFeaturedHero);
      switch (scenario) {
        case 'artwork':
        case 'remote':
          await _artworkFlow(t, rec, scenario, hero);
          break;
        case 'fold-dock':
          await _foldDockFlow(t, rec);
          break;
        case 'library-resize':
          await _libraryFlow(t, rec, channel, size, storage);
          break;
        case 'navigation':
          await _navigationFlow(t, rec);
          break;
        case 'resume':
          await _resumeFlow(t, rec, channel, size, storage, hero);
          break;
        default:
          throw ArgumentError.value(scenario, 'MARCO_FLOW_SCENE');
      }
    } finally {
      await rec.finish();
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 3));
    }
  }, skip: out == null, timeout: const Timeout(Duration(minutes: 5)));
}
