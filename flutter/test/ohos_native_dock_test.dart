// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/ui/ohos_mobile_controls.dart';
import 'package:marco_movie/ui/ohos_native_dock.dart';

const channel = MethodChannel('com.pilipala.marcomovie/ohos_dock');
final messenger =
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

Future<void> event(String method, [Map? args]) =>
    messenger.handlePlatformMessage(channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, args)), (_) {});

Future<void> action(Map state, String kind, int index, {int? session}) =>
    event('action', {
      'session': session ?? state['session'],
      'revision': state['revision'],
      'kind': kind,
      'index': index
    });

class _Host extends StatefulWidget {
  final double leftInset;
  const _Host({this.leftInset = 0});

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  int selected = 0;
  int home = 0;
  final menus = <int>[];
  @override
  Widget build(BuildContext context) => MaterialApp(
        theme: ThemeData.dark(),
        home: Padding(
            padding: EdgeInsets.only(left: widget.leftInset),
            child: Scaffold(
              extendBody: true,
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => showDialog<void>(
                          context: context,
                          builder: (ctx) => AlertDialog(actions: [
                                TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const Text('关闭'))
                              ])),
                      child: Text('page-$selected'))),
              bottomNavigationBar: OhosNativeDock(
                  selectedIndex: selected,
                  onSelect: (i) => setState(() => selected = i),
                  onLongPress: menus.add,
                  onHomeReselect: () => home++),
            )),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<Map> updates;
  late int connects;
  FutureOr<bool> Function(Map) response = (_) => true;

  setUp(() {
    connects = 0;
    updates = [];
    response = (_) => true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'connect') return ++connects;
      expect(call.method, 'update');
      final args = Map.from(call.arguments);
      updates.add(args);
      return response(args);
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets(
      'native owns visual, semantics and input; receives actual physical coordinates',
      (t) async {
    t.view.devicePixelRatio = 2.5;
    t.view.physicalSize = const Size(2400, 2000);
    t.view.padding = const FakeViewPadding(bottom: 60);
    addTearDown(t.view.reset);
    final semantics = t.ensureSemantics();
    await t.pumpWidget(const _Host(leftInset: 32));
    await t.pumpAndSettle();
    final s = updates.single;
    expect(connects, 1);
    expect(s['visible'], true);
    expect(s['session'], 1);
    expect(s['selected'], 0);
    expect(s['labels'], ['首页', '直播', '片库', '设置']);
    expect(s['dark'], true);
    expect(s['viewportWidthPx'], 2400);
    expect(s['viewportHeightPx'], 2000);
    final media = MediaQuery.of(t.element(find.byType(OhosNativeDock)));
    final rect = OhosMobileNavigation.rectFor(media, width: 960 - 32)
        .shift(const Offset(32, 0));
    expect(s['xPx'], (rect.left * 2.5).round());
    expect(s['yPx'], (rect.top * 2.5).round());
    expect(s['widthPx'], (rect.right * 2.5).round() - s['xPx']);
    expect(find.byType(OhosMobileNavigation), findsNothing);
    expect(find.bySemanticsLabel('片库'), findsNothing);

    final host = t.state<_HostState>(find.byType(_Host));
    await action(s, 'select', 0);
    await action(s, 'longPress', 2);
    await action(s, 'select', 3, session: 42);
    await action(s, 'select', 8);
    await action(s, 'unknown', 1);
    expect(host.home, 1);
    expect(host.menus, [2]);
    expect(host.selected, 0);
    await action(s, 'select', 2);
    await t.pumpAndSettle();
    expect(host.selected, 2);
    final newer = updates.last;
    expect(newer['selected'], 2);
    expect(newer['revision'], greaterThan(s['revision']));
    await action(s, 'select', 3);
    expect(host.selected, 2);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    expect(updates.last['visible'], false);
    semantics.dispose();
  });

  testWidgets(
      'fold resize ignores a previous show response and previous revision',
      (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 800);
    addTearDown(t.view.reset);
    final oldResponse = Completer<bool>();
    response = (_) => oldResponse.future;
    await t.pumpWidget(const _Host());
    await t.pump();
    final old = updates.single;
    await action(old, 'select', 2);
    expect(find.text('page-0'), findsOneWidget);
    response = (_) => true;
    t.view.physicalSize = const Size(960, 800);
    const hinge = Rect.fromLTWH(472, 0, 16, 800);
    t.view.displayFeatures = const [
      ui.DisplayFeature(
          bounds: hinge,
          type: ui.DisplayFeatureType.hinge,
          state: ui.DisplayFeatureState.postureHalfOpened)
    ];
    await t.pumpAndSettle();
    final latest = updates.last;
    final x = latest['xPx'] as int;
    expect(x + latest['widthPx'] <= hinge.left || x >= hinge.right, isTrue);
    oldResponse.complete(false);
    await t.pumpAndSettle();
    await action(old, 'select', 1);
    expect(find.text('page-0'), findsOneWidget);
    await action(latest, 'select', 1);
    await t.pumpAndSettle();
    expect(find.text('page-1'), findsOneWidget);
    expect(find.byType(OhosMobileNavigation), findsNothing);
    expect(updates.where((u) => u['visible'] == false), isEmpty);
  });

  testWidgets(
      'rollback completes before fallback is drawn and availability retries once',
      (t) async {
    final rollback = Completer<bool>();
    response =
        (args) async => args['visible'] == true ? false : await rollback.future;
    await t.pumpWidget(const _Host());
    await t.pump();
    expect(updates.map((u) => u['visible']), [true, false]);
    expect(find.byType(OhosMobileNavigation), findsNothing);
    rollback.complete(true);
    await t.pumpAndSettle();
    expect(find.byType(OhosMobileNavigation), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ohos-nav-3')));
    await t.pumpAndSettle();
    expect(find.text('page-3'), findsOneWidget);
    expect(updates, hasLength(2));
    response = (_) => true;
    await event('availabilityChanged');
    await t.pumpAndSettle();
    expect(updates.last['visible'], true);
    expect(updates.last['selected'], 3);
    expect(find.byType(OhosMobileNavigation), findsNothing);
    expect(connects, 1);
  });

  testWidgets(
      'device startup reserves one slot and a timed-out handshake safely falls back',
      (t) async {
    OhosNativeDock.debugNativeHost = true;
    addTearDown(() => OhosNativeDock.debugNativeHost = null);
    final handshake = Completer<int>();
    messenger.setMockMethodCallHandler(channel, (_) => handshake.future);
    await t.pumpWidget(const _Host());
    await t.pump();
    expect(find.byType(OhosMobileNavigation), findsNothing);
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.byType(OhosMobileNavigation), findsOneWidget);
    handshake.complete(1);
    await t.pumpAndSettle();
    expect(find.byType(OhosMobileNavigation), findsOneWidget);
  });

  testWidgets(
      'ArkTS numeric session and index work; malformed handshakes fall back',
      (t) async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'connect') return 7.0;
      updates.add(Map.from(call.arguments));
      return true;
    });
    await t.pumpWidget(const _Host());
    await t.pumpAndSettle();
    final state = updates.last;
    expect(state['session'], 7);
    await event('action', {
      'session': 7.0,
      'revision': state['revision'],
      'kind': 'select',
      'index': 2.0
    });
    await t.pumpAndSettle();
    expect(find.text('page-2'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    messenger.setMockMethodCallHandler(channel, (_) async => 'invalid');
    await t.pumpWidget(const _Host());
    await t.pumpAndSettle();
    expect(find.byType(OhosMobileNavigation), findsOneWidget);
  });

  testWidgets('missing plugin still provides all four Flutter destinations',
      (t) async {
    messenger.setMockMethodCallHandler(channel, null);
    await t.pumpWidget(const _Host());
    await t.pumpAndSettle();
    expect(find.byType(OhosMobileNavigation), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ohos-nav-1')));
    await t.pumpAndSettle();
    expect(find.text('page-1'), findsOneWidget);
  });

  testWidgets(
      'dialog, keyboard and background hide native input before reactivation',
      (t) async {
    addTearDown(t.view.resetViewInsets);
    await t.pumpWidget(const _Host());
    await t.pumpAndSettle();
    final first = updates.last;
    await t.tap(find.text('page-0'));
    await t.pumpAndSettle();
    expect(updates.last['visible'], false);
    await action(first, 'select', 1);
    expect(find.text('page-0'), findsOneWidget);
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    expect(updates.last['visible'], true);
    final shown = updates.last;
    t.view.viewInsets = const FakeViewPadding(bottom: 280);
    await t.pumpAndSettle();
    expect(updates.last['visible'], false);
    await action(shown, 'select', 3);
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    expect(updates.last['selected'], 0);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(updates.last['visible'], false);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(updates.last['visible'], true);
    expect(updates.last['revision'], greaterThan(shown['revision']));
  });
}
