// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/ui/adaptive_shell.dart';
import 'package:marco_movie/ui/detail_screen.dart';
import 'package:marco_movie/ui/ohos_library_panes.dart';
import 'package:marco_movie/ui/onboarding/onboarding_prefs.dart';
import 'package:marco_movie/ui/player_screen.dart';
import 'test_storage_helper.dart';

void main() {
  for (final device in ['tablet', 'phone', '2in1']) {
    testWidgets(
        '$device library keeps the selected work, episode and position while folding',
        (tester) async {
      final storage = await initTestStorage(initialPrefs: {
        OnboardingPrefs.officialChannelNoticeVersionKey:
            OnboardingPrefs.currentOfficialChannelNoticeVersion,
      });
      OhosRuntime.debugIsOhosOverride = true;
      OhosRuntime.debugDeviceTypeOverride = device;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 820);
      addTearDown(OhosRuntime.resetForTesting);
      addTearDown(tester.view.reset);

      await storage.saveConfig(jsonEncode({
        'sites': [
          {
            'key': 's',
            'name': '片库站点',
            'type': 1,
            'api': 'https://localhost/cms'
          },
        ],
      }));
      final site = storage.loadSavedConfig()!.publicAvailableSites.single;
      for (final (id, title) in [('first', '第一部测试剧'), ('other', '第二部测试剧')]) {
        await storage.upsertWatchHistory(
            WatchHistoryEntry(
              site: site.key,
              sourceId: site.historySourceId,
              id: id,
              title: title,
              episode: '第5集',
              index: 4,
              line: '线路',
              position: 147000,
              duration: 1200000,
              episodeUrl: 'https://localhost/$id/5.mp4',
              updated: 10,
            ),
            immediate: true,
            triggerSync: false);
      }
      final detailRequests = <String>[];
      final client = CmsClient(client: MockClient((req) async {
        final id = req.url.queryParameters['ids'];
        if (id != null) detailRequests.add(id);
        return http.Response.bytes(
            utf8.encode(jsonEncode({
              'code': 1,
              'page': 1,
              'pagecount': 1,
              'list': [
                if (id != null)
                  {
                    'vod_id': id,
                    'vod_name': id == 'first' ? '第一部测试剧' : '第二部测试剧',
                    'vod_play_from': '线路',
                    'vod_play_url': [
                      for (var i = 1; i <= 6; i++)
                        '第$i集\$https://localhost/$id/$i.mp4'
                    ].join('#'),
                  },
              ],
            })),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }));
      final calls = <MethodCall>[];
      const av = MethodChannel('com.pilipala.marcomovie/ohos_avplayer');
      const events =
          EventChannel('com.pilipala.marcomovie/ohos_avplayer/events/78');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      late MockStreamHandlerEventSink native;
      messenger.setMockStreamHandler(events,
          MockStreamHandler.inline(onListen: (_, sink) {
        native = sink;
      }));
      messenger.setMockMethodCallHandler(av, (call) async {
        calls.add(call);
        if (call.method == 'create') return {'playerId': 78, 'textureId': 78};
        if (call.method == 'getTracks') return [];
        return true;
      });
      addTearDown(() {
        messenger.setMockStreamHandler(events, null);
        messenger.setMockMethodCallHandler(av, null);
      });
      Future<void> advance() async {
        await tester.pump();
        for (var frame = 0; frame < 12; frame++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pump();
      }

      await tester.pumpWidget(
          MaterialApp(home: AdaptiveShell(storage: storage, client: client)));
      await advance();
      await tester.tap(find.byKey(const ValueKey('ohos-nav-2')));
      await advance();
      await tester.tap(find.text('观看历史').first);
      await advance();
      await tester.tap(find.text('第一部测试剧').first);
      await advance();
      expect(find.byType(DetailScreen), findsOneWidget);
      final firstDetail = tester.state(find.byType(DetailScreen));
      await tester.tap(find.text('第二部测试剧').first);
      await advance();
      final selected = tester.state(find.byType(DetailScreen));
      expect(identical(selected, firstDetail), isFalse);
      expect(
          tester
              .widget<DetailScreen>(find.byType(DetailScreen))
              .initialVideo
              .id,
          'other');
      final selectedRequests = detailRequests.length;
      final details = find.byKey(const ValueKey('ohos-library-detail'));
      expect(tester.getTopLeft(details).dx, greaterThan(200));
      tester.view.physicalSize = const Size(840, 720);
      await advance();
      expect(tester.getTopLeft(details).dx, greaterThan(200));
      expect(tester.state(find.byType(DetailScreen)), same(selected));
      // A fold or a switch to the cover display must keep the same work
      // selected in the library and preserve the episode and resume point.
      tester.view.physicalSize = const Size(1200, 820);
      const safe = FakeViewPadding(left: 24, top: 30, right: 16, bottom: 12);
      tester.view.viewPadding = safe;
      tester.view.padding = safe;
      tester.view.systemGestureInsets =
          const FakeViewPadding(left: 12, right: 14, bottom: 16);
      tester.view.displayFeatures = const [
        ui.DisplayFeature(
            bounds: Rect.fromLTWH(592, 0, 16, 820),
            type: ui.DisplayFeatureType.hinge,
            state: ui.DisplayFeatureState.postureHalfOpened),
        // The cutout spans the hinge and must be clipped to each pane.
        ui.DisplayFeature(
            bounds: Rect.fromLTWH(586, 0, 28, 14),
            type: ui.DisplayFeatureType.cutout,
            state: ui.DisplayFeatureState.unknown),
        ui.DisplayFeature(
            bounds: Rect.fromLTWH(660, 0, 22, 14),
            type: ui.DisplayFeatureType.cutout,
            state: ui.DisplayFeatureState.unknown),
      ];
      await advance();
      final browser = find.byKey(const ValueKey('ohos-library-browser'));
      expect(tester.getRect(browser), const Rect.fromLTWH(0, 0, 592, 820));
      expect(tester.getRect(details), const Rect.fromLTWH(608, 0, 592, 820));
      MediaQueryData paneMedia(Finder pane) => tester
          .widget<MediaQuery>(find
              .descendant(of: pane, matching: find.byType(MediaQuery))
              .first)
          .data;
      final leftMedia = paneMedia(browser);
      final rightMedia = paneMedia(details);
      expect(leftMedia.size, const Size(592, 820));
      expect(rightMedia.size, leftMedia.size);
      expect(leftMedia.padding.left, 24);
      expect(leftMedia.padding.right, 0);
      expect(rightMedia.padding.left, 0);
      expect(rightMedia.padding.right, 16);
      final parentMedia =
          MediaQuery.of(tester.element(find.byType(OhosLibraryPanes)));
      expect(leftMedia.viewPadding,
          EdgeInsets.fromLTRB(24, 30, 0, parentMedia.viewPadding.bottom));
      expect(rightMedia.viewPadding,
          EdgeInsets.fromLTRB(0, 30, 16, parentMedia.viewPadding.bottom));
      expect(leftMedia.padding.bottom, parentMedia.padding.bottom);
      expect(rightMedia.padding.bottom, parentMedia.padding.bottom);
      expect(leftMedia.systemGestureInsets.right, 0);
      expect(rightMedia.systemGestureInsets.left, 0);
      expect(rightMedia.systemGestureInsets.right, 14);
      expect(leftMedia.displayFeatures.map((f) => f.bounds),
          [const Rect.fromLTWH(586, 0, 6, 14)]);
      expect(rightMedia.displayFeatures.map((f) => f.bounds), [
        const Rect.fromLTWH(0, 0, 6, 14),
        const Rect.fromLTWH(52, 0, 22, 14)
      ]);
      expect(tester.state(find.byType(DetailScreen)), same(selected));

      final dock = find.byKey(const ValueKey('ohos-floating-dock'));
      expect(dock, findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      tester.view.padding = const FakeViewPadding(left: 24, top: 30, right: 16);
      await advance();
      expect(dock, findsNothing);
      expect(tester.state(find.byType(DetailScreen)), same(selected));
      tester.view.resetViewInsets();
      tester.view.padding = safe;
      await advance();
      expect(dock, findsOneWidget);
      expect(tester.state(find.byType(DetailScreen)), same(selected));
      expect(
          tester.getCenter(find.byKey(const ValueKey('ohos-nav-indicator'))).dx,
          closeTo(tester.getCenter(find.byKey(const ValueKey('ohos-nav-2'))).dx,
              1));
      tester.view.displayFeatures = [];
      tester.view.physicalSize = const Size(485, 820);
      await advance();
      expect(tester.getTopLeft(details).dx, 0);
      expect(tester.state(find.byType(DetailScreen)), same(selected));
      expect(find.text('我的片库'), findsNothing);
      tester.view.physicalSize = const Size(1200, 820);
      await advance();
      expect(tester.getTopLeft(details).dx, greaterThan(200));
      expect(tester.state(find.byType(DetailScreen)), same(selected));
      expect(detailRequests.length, selectedRequests);
      final play = find.byKey(const Key('detail-primary-play-button'));
      await tester.ensureVisible(play);
      await tester.tap(play);
      await advance();
      final player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
      expect(player.video.id, 'other');
      expect(player.initialEpisodeIndex, 4);
      expect(player.initialPositionMs, 147000);
      final open = calls.lastWhere((c) => c.method == 'open');
      expect(open.arguments['url'], 'https://localhost/other/5.mp4');
      native.success({
        'type': 'firstFrame',
        'mediaGeneration': open.arguments['mediaGeneration'],
        'width': 640,
        'height': 360
      });
      native.success({'type': 'state', 'playing': true, 'buffering': false});
      native.success(
          {'type': 'position', 'positionMs': 169000, 'durationMs': 1200000});
      await advance();
      native.success(
          {'type': 'position', 'positionMs': 169000, 'durationMs': 1200000});
      await advance();
      tester.view.physicalSize = const Size(485, 820);
      await advance();
      await tester.binding.handlePopRoute();
      await advance();
      expect(find.byType(PlayerScreen), findsNothing);
      expect(tester.state(find.byType(DetailScreen)), same(selected));
      expect(
          storage.getWatchHistory().firstWhere((h) => h.id == 'other').position,
          169000);
      tester.view.physicalSize = const Size(1200, 820);
      await advance();
      await tester.ensureVisible(play);
      await tester.tap(play);
      await advance();
      expect(
          tester
              .widget<PlayerScreen>(find.byType(PlayerScreen))
              .initialPositionMs,
          169000);
      await tester.binding.handlePopRoute();
      await advance();
      await tester.binding.handlePopRoute();
      await advance();
      expect(find.byType(DetailScreen), findsNothing);
      expect(find.text('我的片库'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    });
  }
}
