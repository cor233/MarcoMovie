// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/ui/detail_screen.dart';
import 'test_storage_helper.dart';

void main() {
  testWidgets(
      'phone detail sheets show the active line and saved episode; a different episode reaches the player',
      (tester) async {
    OhosRuntime.debugIsOhosOverride = true;
    addTearDown(OhosRuntime.resetForTesting);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final storage = await initTestStorage();
    await storage.saveConfig(
        '{"sites":[{"key":"s","name":"Source","api":"https://catalog.invalid/list","type":1}]}');
    final site = storage.loadSavedConfig()!.sites.single;
    final lines = [
      for (final name in ['第一线路', '第二线路'])
        CmsLine(name: name, episodes: [
          for (int i = 0; i < 40; i++)
            CmsEpisode(
                name: '第${i + 1}集',
                url:
                    'https://media.invalid/${name == '第一线路' ? 'a' : 'b'}/${i + 1}.mp4')
        ])
    ];
    final video = CmsVideo(id: 'series', title: '离线测试剧', lines: lines);
    await storage.upsertWatchHistory(
        WatchHistoryEntry(
            site: site.key,
            sourceId: site.historySourceId,
            id: video.id,
            title: video.title,
            line: lines[1].name,
            episode: lines[1].episodes[29].name,
            episodeUrl: lines[1].episodes[29].url,
            index: 29,
            position: 13000,
            duration: 90000,
            updated: 1),
        immediate: true,
        triggerSync: false);
    final client = CmsClient(
        client: MockClient((req) async => http.Response(
            jsonEncode({
              'list': req.url.queryParameters.containsKey('wd')
                  ? []
                  : [
                      {
                        'vod_id': video.id,
                        'vod_name': video.title,
                        'vod_play_from': lines.map((l) => l.name).join(r'$$$'),
                        'vod_play_url': lines
                            .map((l) => l.episodes
                                .map((e) => '${e.name}\$${e.url}')
                                .join('#'))
                            .join(r'$$$')
                      }
                    ]
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'})));
    final played = <(int, int, int)>[];
    await tester.pumpWidget(MaterialApp(
        home: DetailScreen(
            site: site,
            initialVideo: video,
            storage: storage,
            client: client,
            debugPlayerBuilder: (_, s, v, l, e, t) {
              played.add((l, e, t));
              return const Scaffold(body: Text('Opened player'));
            })));
    for (var i = 0; i < 5; i++)
      await tester.pump(const Duration(milliseconds: 150));
    final sources = find.byKey(const ValueKey('source_picker_button'));
    await tester.tap(sources);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ohos-player-sheet')), findsOneWidget);
    final activeLine = find.byKey(const ValueKey('ohos-choice-1'));
    expect(tester.widget<ListTile>(activeLine).selected, isTrue);
    Navigator.of(tester.element(activeLine)).pop();
    await tester.pumpAndSettle();
    final all = find.textContaining('全部剧集');
    await tester.ensureVisible(all.first);
    await tester.tap(all.first);
    await tester.pumpAndSettle();
    final saved = find.byKey(const ValueKey('ohos-choice-29'));
    expect(saved.hitTestable(), findsOneWidget);
    expect(tester.widget<ListTile>(saved).selected, isTrue);
    final next = find.byKey(const ValueKey('ohos-choice-30'));
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(played, [(1, 30, 0)]);
    expect(find.text('Opened player'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });
}
