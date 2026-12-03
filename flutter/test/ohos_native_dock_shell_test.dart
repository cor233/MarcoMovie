// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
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
import 'package:marco_movie/main.dart';
import 'package:marco_movie/ui/detail_screen.dart';
import 'package:marco_movie/ui/ohos_mobile_controls.dart';
import 'package:marco_movie/ui/onboarding/onboarding_prefs.dart';
import 'package:marco_movie/ui/tv/tv_living_room_shell.dart';

import 'test_storage_helper.dart';

void main() {
  testWidgets('native Dock drives the app and yields to menus, detail and TV',
      (tester) async {
    OhosRuntime.debugIsOhosOverride = true;
    OhosRuntime.debugDeviceTypeOverride = 'phone';
    addTearDown(OhosRuntime.resetForTesting);
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(780, 1688);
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
        {
          'key': 'local',
          'name': '本地片库',
          'type': 1,
          'api': 'https://example.test/cms'
        }
      ]
    }));
    final site = config.sites.single;
    await storage.upsertWatchHistory(
        WatchHistoryEntry(
          site: site.key,
          sourceId: site.historySourceId,
          id: 'a',
          title: '测试电影',
          line: '本地',
          episode: '第5集',
          position: 147000,
          duration: 900000,
        ),
        immediate: true,
        triggerSync: false);
    final client = CmsClient(
        client: MockClient((_) async => http.Response.bytes(
            utf8.encode(jsonEncode({
              'page': 1,
              'pagecount': 1,
              'list': [
                {
                  'vod_id': 'a',
                  'vod_name': '测试电影',
                  'vod_play_from': '本地',
                  'vod_play_url': r'第5集$https://example.test/a.mp4'
                }
              ],
            })),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'})));

    const channel = MethodChannel('com.pilipala.marcomovie/ohos_dock');
    final messenger = tester.binding.defaultBinaryMessenger;
    var session = 0;
    var state = <Object?, Object?>{};
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'connect') return ++session;
      if (call.method == 'update') {
        state = Map.of(call.arguments as Map);
        return true;
      }
      throw MissingPluginException();
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> advance() async {
      await tester.pump();
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 70));
      }
    }

    Future<void> act(int index, {String kind = 'select'}) async {
      expect(state['visible'], true);
      await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('action', {
            'session': state['session'],
            'revision': state['revision'],
            'kind': kind,
            'index': index,
          })),
          (_) {});
      await advance();
    }

    await tester.pumpWidget(MarcoMovieApp(storage: storage, client: client));
    await advance();
    expect(state['selected'], 0);
    expect(find.byType(OhosMobileNavigation), findsNothing);

    for (final index in [1, 3, 0, 2]) {
      await act(index);
      expect(state['selected'], index);
    }
    expect(find.text('我的片库'), findsOneWidget);
    await act(0, kind: 'longPress');
    expect(find.text('回到顶部'), findsOneWidget);
    expect(state['visible'], false);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // The native sibling is above the Flutter surface, even while a dismissed
    // modal is still animating out and visibly covers the bottom hit targets.
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(state['visible'], false);
    await advance();
    expect(state['visible'], true);
    expect(state['selected'], 2);

    await tester.tap(find.text('观看历史').first);
    await advance();
    await tester.tap(find.text('测试电影').first);
    await advance();
    expect(
        tester.widget<DetailScreen>(find.byType(DetailScreen)).initialVideo.id,
        'a');
    expect(state['visible'], false);
    await tester.binding.handlePopRoute();
    await advance();
    expect(find.text('我的片库'), findsOneWidget);
    expect(state['selected'], 2);

    tester.view.physicalSize = const Size(3840, 2160);
    await advance();
    await storage.setTvUiMode('tv');
    await advance();
    expect(find.byType(TvLivingRoomShell), findsOneWidget);
    expect(state['visible'], false);
    await tester.pumpWidget(const SizedBox.shrink());
    await advance();
    expect(tester.takeException(), isNull);
  });
}
