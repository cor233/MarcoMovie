// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/core/video_kernel.dart';
import 'package:marco_movie/ui/player_screen.dart';
import 'package:marco_movie/ui/detail_screen.dart';
import 'package:marco_movie/ui/tv/tv_detail_screen.dart';
import 'package:marco_movie/ui/tv/tv_living_room_shell.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _av = MethodChannel('com.pilipala.marcomovie/ohos_avplayer');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(_av, null);
    OhosRuntime.resetForTesting();
  });

  test(
      'track checkmark follows native acknowledgment, including rejection, serial off and media replacement',
      () async {
    final replies = <Completer<bool>>[];
    final actions = <String>[];
    messenger.setMockMethodCallHandler(_av, (call) async {
      if (call.method == 'create') return {'playerId': 23, 'textureId': 23};
      if (call.method == 'getTracks') {
        return [
          {'index': 5, 'trackType': 0, 'selected': false},
          {'index': 6, 'trackType': 0, 'selected': true},
          {'index': 7, 'trackType': 2, 'selected': true},
          {'index': 8, 'trackType': 2, 'selected': false},
        ];
      }
      if (call.method == 'selectTrack' || call.method == 'deselectTrack') {
        actions.add('${call.method}/${call.arguments['index']}');
        final ack = Completer<bool>();
        replies.add(ack);
        return ack.future;
      }
      return true;
    });
    final player = OhosPlatformPlayer();
    await player.open(Media('https://localhost/a.mp4'));
    await Future<void>.delayed(Duration.zero);
    expect(player.state.track.audio.id, '6');
    expect(player.activeSubtitleTrackIndex, 7);

    final first = player.setAudioTrack(player.state.tracks.audio.first);
    await Future<void>.delayed(Duration.zero);
    expect(player.state.track.audio.id, '6');
    replies.last.complete(false);
    await expectLater(first, throwsStateError);
    expect(player.state.track.audio.id, '6');

    final sub = player.setSubtitleTrack(player.state.tracks.subtitle.last);
    final off = player.setSubtitleTrack(SubtitleTrack.no());
    await Future<void>.delayed(Duration.zero);
    expect(player.activeSubtitleTrackIndex, 7);
    replies.last.complete(true);
    await sub;
    await Future<void>.delayed(Duration.zero);
    expect(player.activeSubtitleTrackIndex, 8);
    expect(actions, ['selectTrack/5', 'selectTrack/8', 'deselectTrack/8']);
    replies.last.complete(false);
    await expectLater(off, throwsStateError);
    expect(player.state.track.subtitle.id, '8');

    final stale = player.setAudioTrack(player.state.tracks.audio.first);
    await Future<void>.delayed(Duration.zero);
    await player.open(Media('https://localhost/b.mp4'));
    await Future<void>.delayed(Duration.zero);
    replies.last.complete(true);
    await expectLater(stale, throwsStateError);
    expect(player.state.track.audio.id, '6');
    expect(player.activeSubtitleTrackIndex, 7);
    await player.dispose();
  });

  test(
      'colliding subscription keys preserve owners through disable, delete and backup',
      () async {
    SharedPreferences.setMockInitialValues({});
    OhosRuntime.debugIsOhosOverride = true;
    final storage = await StorageService.init();
    SubscriptionEntry sub(String id) => SubscriptionEntry(
          id: id,
          name: id,
          url: 'https://localhost/$id.json',
          rawContent: jsonEncode({
            'sites': [
              {
                'key': 'same',
                'name': id,
                'type': 1,
                'api': 'https://localhost/$id'
              },
            ]
          }),
        );
    await storage.upsertSubscriptions([sub('a'), sub('b')]);
    final sites = storage.loadSavedConfig()!.sites;
    final a = sites.firstWhere((site) => site.subscriptionId == 'a');
    final b = sites.firstWhere((site) => site.subscriptionId == 'b');
    final stamped = WatchHistoryEntry(
        site: a.key, sourceId: a.historySourceId, id: '001', title: '来源甲');
    final legacy = WatchHistoryEntry(site: a.key, id: '002', title: '旧记录');
    expect(storage.matchesHistorySite(legacy, a), isFalse);
    expect(storage.matchesHistorySite(stamped, a), isTrue);
    expect(storage.matchesHistorySite(stamped, b), isFalse);
    await storage.upsertWatchHistory(stamped,
        immediate: true, triggerSync: false);
    await storage.toggleSubscriptionEnabled('a', false);
    var remaining = storage.loadSavedConfig()!.sites.single;
    expect(remaining.key, b.key);
    expect(storage.matchesHistorySite(stamped, remaining), isFalse);
    await storage.toggleSubscriptionEnabled('a', true);
    expect(
        storage.matchesHistorySite(
            stamped,
            storage
                .loadSavedConfig()!
                .sites
                .firstWhere((site) => site.subscriptionId == 'a')),
        isTrue);
    await storage.deleteSubscription('a');
    remaining = storage.loadSavedConfig()!.sites.single;
    expect(remaining.key, b.key);
    expect(storage.matchesHistorySite(legacy, remaining), isFalse);
    final backup = storage.exportBackupJson();
    expect(backup, isNot(contains('https://localhost/a')));
    await storage.importBackupJson(backup);
    final restored = storage.getWatchHistory().single;
    expect(restored.sourceId, a.historySourceId);
    expect(
        storage.matchesHistorySite(
            restored, storage.loadSavedConfig()!.sites.single),
        isFalse);
  });

  test(
      'deleted private source history stays out of public backup with a duplicate public key',
      () async {
    SharedPreferences.setMockInitialValues({});
    OhosRuntime.debugIsOhosOverride = true;
    final storage = await StorageService.init();
    final raw = jsonEncode({
      'sites': [
        {
          'key': 'duplicate',
          'name': '站点',
          'type': 1,
          'api': 'https://localhost/cms'
        },
      ]
    });
    await storage.upsertSubscriptions([
      SubscriptionEntry(
          id: 'priv', name: '隐私', rawContent: raw, isPrivate: true),
      SubscriptionEntry(id: 'visible', name: '公开', rawContent: raw),
    ]);
    final private = storage
        .loadSavedConfig()!
        .sites
        .firstWhere((s) => s.isEffectivelyPrivate);
    await storage.upsertWatchHistory(
        WatchHistoryEntry(
          site: private.key,
          sourceId: private.historySourceId,
          id: '001',
          title: '仅私有片单',
        ),
        immediate: true,
        triggerSync: false);
    await storage.deleteSubscription('priv');
    expect(storage.getWatchHistory(), isEmpty);
    expect(storage.exportBackupJson(), isNot(contains('仅私有片单')));
  });

  testWidgets(
      'both TV history entries retain their site; reordered episodes resume after resize, background and back',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.init();
    OhosRuntime.debugIsOhosOverride = true;
    OhosRuntime.debugDeviceTypeOverride = 'tv';
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await storage.saveConfig(jsonEncode({
      'sites': [
        for (final key in ['current', 'original'])
          {'key': key, 'name': key, 'type': 1, 'api': 'https://localhost/$key'},
      ],
    }));
    await storage.setShowContinueWatching(true);
    for (final site in ['missing', 'original']) {
      await storage.upsertWatchHistory(
          WatchHistoryEntry(
            site: site,
            id: 'same',
            title: 'saved-$site',
            line: '影院',
            episode: '第二集',
            index: 0,
            episodeMediaId: WatchHistoryEntry.mediaIdentityForUrl(
                'https://localhost/2.mp4'),
            position: 123000,
            duration: 800000,
            updated: 10,
          ),
          immediate: true,
          triggerSync: false);
    }
    final details = <String>[];
    final client = CmsClient(client: MockClient((r) async {
      final isDetail = r.url.queryParameters['ids'] == 'same';
      if (isDetail) details.add(r.url.path);
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'code': 1,
            'page': 1,
            'pagecount': 1,
            'list': [
              if (isDetail)
                {
                  'vod_id': 'same',
                  'vod_name': 'saved-original',
                  'vod_play_from': '影院',
                  'vod_play_url':
                      r'第一集$https://localhost/1.mp4#第二集$https://localhost/2.mp4',
                },
            ],
          })),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }));
    const events =
        EventChannel('com.pilipala.marcomovie/ohos_avplayer/events/13');
    late MockStreamHandlerEventSink native;
    messenger.setMockStreamHandler(events,
        MockStreamHandler.inline(onListen: (_, sink) {
      native = sink;
    }));
    addTearDown(() => messenger.setMockStreamHandler(events, null));
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_av, (call) async {
      calls.add(call);
      if (call.method == 'create') return {'playerId': 13, 'textureId': 13};
      if (call.method == 'getTracks') return [];
      return true;
    });
    await tester.pumpWidget(
        MaterialApp(home: TvLivingRoomShell(storage: storage, client: client)));
    Future<void> advance() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await advance();
    await tester.ensureVisible(find.text('saved-missing'));
    await tester.tap(find.text('saved-missing'));
    await advance();
    expect(details, isEmpty);
    expect(find.byType(TvDetailScreen), findsNothing);
    expect(find.textContaining('原片源已移除'), findsOneWidget);
    await tester.tap(find.text('片库'));
    await advance();
    await tester.tap(find.text('saved-missing'));
    await advance();
    expect(details, isEmpty);
    await tester.tap(find.text('saved-original'));
    await advance();
    await advance();
    expect(details, ['/original']);
    await tester.tap(find.textContaining('续播 第二集'));
    await advance();
    await advance();
    final player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.site.key, 'original');
    expect(player.video.id, 'same');
    expect(player.initialEpisodeIndex, 1);
    expect(player.initialPositionMs, 123000);
    final open = calls.where((call) => call.method == 'open').single;
    expect(open.arguments['url'], 'https://localhost/2.mp4');
    expect(open.arguments['startPositionMs'], 123000);
    native.success({'type': 'firstFrame', 'mediaGeneration': open.arguments['mediaGeneration'], 'width': 1920, 'height': 1080});
    native.success({'type': 'state', 'playing': true, 'buffering': false});
    native.success(
        {'type': 'position', 'positionMs': 149000, 'durationMs': 800000});
    await advance();
    native.success(
        {'type': 'position', 'positionMs': 149000, 'durationMs': 800000});
    await advance();
    for (final size in [
      const Size(900, 1200),
      const Size(640, 720),
      const Size(1920, 1080)
    ]) {
      tester.view.physicalSize = size;
      await advance();
      expect(
          tester.widget<PlayerScreen>(find.byType(PlayerScreen)), same(player));
    }
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await advance();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await advance();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await advance();
    expect(calls.where((call) => call.method == 'open'), hasLength(1));
    expect(calls.where((call) => call.method == 'pause'), hasLength(1));
    expect(calls.where((call) => call.method == 'play'), hasLength(1));
    for (var i = 0;
        i < 2 && find.byType(PlayerScreen).evaluate().isNotEmpty;
        i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await advance();
    }
    await advance();
    await advance();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(tester.widget<TvDetailScreen>(find.byType(TvDetailScreen)).site.key,
        'original');
    expect(find.textContaining('续播 第二集'), findsOneWidget);
    final saved =
        storage.getWatchHistory().singleWhere((h) => h.site == 'original');
    expect((saved.id, saved.episode, saved.index, saved.resumePosition),
        ('same', '第二集', 1, 149000));
    await tester.tap(find.text('← 返回'));
    await advance();
    await advance();
    expect(find.byType(TvDetailScreen), findsNothing);
    expect(find.text('saved-original'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
  for (final device in ['phone', 'tablet', '2in1']) {
    testWidgets(
        '$device touch back returns to the same detail and position after rotation and split view',
        (tester) async {
      OhosRuntime.debugIsOhosOverride = true;
      OhosRuntime.debugDeviceTypeOverride = device;
      SharedPreferences.setMockInitialValues({});
      final storage = await StorageService.init();
      final initialSize =
          device == 'phone' ? const Size(430, 880) : const Size(1080, 760);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = initialSize;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const site = CmsSite(
          key: 'origin', name: '原站', type: 1, api: 'https://localhost/api');
      const video = CmsVideo(id: 's', title: '剧集', lines: [
        CmsLine(name: '主线', episodes: [
          CmsEpisode(name: '第一集', url: 'https://localhost/a.mp4'),
          CmsEpisode(name: '第二集', url: 'https://localhost/b.mp4'),
        ]),
      ]);
      await storage.upsertWatchHistory(
          WatchHistoryEntry(
            site: site.key,
            id: video.id,
            title: video.title,
            line: '主线',
            episode: '第二集',
            index: 0,
            episodeMediaId: WatchHistoryEntry.mediaIdentityForUrl(
                'https://localhost/b.mp4'),
            position: 38000,
            duration: 600000,
            updated: 1,
          ),
          immediate: true,
          triggerSync: false);
      final client = CmsClient(
          client: MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode({
                'list': [
                  {
                    'vod_name': video.title,
                    'vod_id': video.id,
                    'vod_play_from': '主线',
                    'vod_play_url':
                        r'第一集$https://localhost/a.mp4#第二集$https://localhost/b.mp4'
                  },
                ],
              })),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'})));
      final native = OhosPlatformPlayer();
      final opens = <MethodCall>[];
      messenger.setMockMethodCallHandler(_av, (call) async {
        if (call.method == 'create') return {'playerId': 44, 'textureId': 44};
        if (call.method == 'getTracks') return [];
        if (call.method == 'open') opens.add(call);
        return true;
      });
      await tester.pumpWidget(MaterialApp(
          home: DetailScreen(
        site: site,
        initialVideo: video,
        client: client,
        storage: storage,
        playOnOpen: true,
        debugPlayerBuilder: (_, source, detail, line, episode, position) =>
            PlayerScreen(
          site: source,
          video: detail,
          storage: storage,
          initialLineIndex: line,
          initialEpisodeIndex: episode,
          initialPositionMs: position,
          debugPlayer: Player(platformPlayer: native),
          debugVideoSurface: const SizedBox.expand(),
        ),
      )));
      Future<void> advance() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      await advance();
      await advance();
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(opens.single.arguments['url'], 'https://localhost/b.mp4');
      expect(opens.single.arguments['startPositionMs'], 38000);
      native.handleNativeEvent(
          {'type': 'firstFrame', 'mediaGeneration': native.mediaGeneration, 'width': 1920, 'height': 1080});
      native.handleNativeEvent(
          {'type': 'state', 'playing': true, 'buffering': false});
      native.handleNativeEvent(
          {'type': 'position', 'positionMs': 38000, 'durationMs': 600000});
      await advance();
      native.handleNativeEvent(
          {'type': 'position', 'positionMs': 52700, 'durationMs': 600000});
      await advance();
      final session = tester.state(find.byType(PlayerScreen));
      for (final size in [
        Size(initialSize.height, initialSize.width),
        const Size(530, 720),
        initialSize
      ]) {
        tester.view.physicalSize = size;
        await advance();
        expect(tester.state(find.byType(PlayerScreen)), same(session));
      }
      expect(opens, hasLength(1));
      // The platform back gesture reaches this handler on touch devices.
      if (device == 'phone') {
        await tester.tap(find.text('返回').hitTestable().first);
      } else {
        await tester.binding.handlePopRoute();
      }
      await advance();
      await advance();
      expect(find.byType(PlayerScreen), findsNothing);
      final detail = tester.widget<DetailScreen>(find.byType(DetailScreen));
      expect((detail.site.key, detail.initialVideo.id), (site.key, video.id));
      final saved = storage.getWatchHistory().single;
      expect((
        saved.site,
        saved.id,
        saved.index,
        saved.episode,
        saved.resumePosition
      ), (
        site.key,
        video.id,
        1,
        '第二集',
        52700
      ));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
