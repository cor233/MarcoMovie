// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/ohos_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The window's drawable at (120, 240) occupies only part of the display.
  const snapshot = {
    'viewport': [120, 240, 800, 1000],
    'creases': [
      [510, 0, 20, 1600],
      [0, 760, 1800, 0],
      [50, 120, 30, 1500],
      [920, 100, 40, 1400],
      [510, 0, 20, 1600],
    ],
    'posture': 'half',
  };

  test(
      'clips display-space bands and dividing lines to the current view at its DPR',
      () {
    final geometry = OhosFoldGeometry.fromChannel(snapshot)!;
    final features = geometry.featuresFor(const Size(400, 500), 2);
    expect(features.map((f) => f.bounds), [
      const Rect.fromLTWH(195, 0, 10, 500),
      const Rect.fromLTWH(0, 260, 400, 0),
    ]);
    expect(
        features.every((f) =>
            f.type == DisplayFeatureType.fold &&
            f.state == DisplayFeatureState.postureHalfOpened),
        isTrue);
    expect(geometry.featuresFor(const Size(800, 1000), 1).first.bounds,
        const Rect.fromLTWH(390, 0, 20, 1000));
    expect(geometry.featuresFor(const Size(500, 400), 2), isEmpty);
    expect(geometry.featuresFor(const Size(400, 500), double.nan), isEmpty);
    expect(OhosFoldGeometry.fromChannel(null), isNull);
    expect(
        OhosFoldGeometry.fromChannel({
          'viewport': [0, 0, 800, 1000],
          'creases': []
        }),
        isNull);
  });

  test(
      'later native update wins over an old in-flight query and clears on unfolding/exit',
      () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const codec = StandardMethodCodec();
    final pending = Completer<Object?>();
    messenger.setMockMethodCallHandler(OhosRuntime.systemChannel, (call) async {
      if (call.method == 'getFoldGeometry') return await pending.future;
      return <String, Object?>{};
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(OhosRuntime.systemChannel, null);
      OhosRuntime.resetForTesting();
    });
    OhosRuntime.debugIsOhosOverride = true;
    await OhosRuntime.ensureInitialized();
    Future<void> emit(Object? value) => messenger.handlePlatformMessage(
        OhosRuntime.systemChannel.name,
        codec.encodeMethodCall(MethodCall('foldGeometryChanged', value)),
        null);
    await emit(snapshot);
    expect(OhosRuntime.foldGeometry.value?.featuresFor(const Size(400, 500), 2),
        hasLength(2));
    pending.complete(null);
    await Future<void>.delayed(Duration.zero);
    expect(OhosRuntime.foldGeometry.value, isNotNull);
    await emit(null);
    expect(OhosRuntime.foldGeometry.value, isNull);
  });
}
