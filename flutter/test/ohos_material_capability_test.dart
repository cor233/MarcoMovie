// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/ohos_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(OhosRuntime.systemChannel, null);
    OhosRuntime.resetForTesting();
  });

  for (final (api, supports, expected) in [
    (12, true, false),
    (26, false, false),
    (26, true, true),
  ]) {
    test('API $api with device material support $supports', () async {
      OhosRuntime.debugIsOhosOverride = true;
      messenger.setMockMethodCallHandler(OhosRuntime.systemChannel,
          (call) async {
        if (call.method != 'getDeviceProfile') return <String, Object>{};
        return {
          'sdkApiVersion': api,
          'interactiveMaterials': supports,
          'reduceMotion': true,
          'navigationSymbols': {
            'home': 0xf0027,
            'live': 0xd800,
            'library': -1,
            'settings': 'unavailable',
            'unknown': 123,
          },
        };
      });
      await OhosRuntime.ensureInitialized();
      expect(OhosRuntime.supportsInteractiveMaterials, expected);
      expect(OhosRuntime.deviceProfile.navigationSymbols, {'home': 0xf0027});
      expect(OhosRuntime.reduceMotion.value, isTrue);

      await messenger.handlePlatformMessage(
        OhosRuntime.systemChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('animationReduceChanged', false),
        ),
        null,
      );
      expect(OhosRuntime.reduceMotion.value, isFalse);
    });
  }
}
