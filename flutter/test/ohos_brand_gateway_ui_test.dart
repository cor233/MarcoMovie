// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/core/spider_plugin_registry.dart';
import 'package:marco_movie/ui/adaptive_shell.dart';
import 'package:marco_movie/ui/apple_theme.dart';
import 'package:marco_movie/ui/onboarding/onboarding_prefs.dart';
import 'package:marco_movie/ui/tv/tv_living_room_shell.dart';

import 'test_storage_helper.dart';

void main() {
  tearDown(() {
    OhosRuntime.resetForTesting();
    SpiderPluginRegistry.instance.resetForTesting();
  });

  testWidgets('Harmony branding selects the official asset for its surface',
      (tester) async {
    OhosRuntime.debugIsOhosOverride = true;
    for (final (brightness, forceLightInk, wordmark, name) in [
      (Brightness.dark, false, true, 'brand-horizontal-dark'),
      (Brightness.light, false, true, 'brand-horizontal-light'),
      (Brightness.light, true, true, 'brand-horizontal-dark'),
      (Brightness.light, false, false, 'logo_mark'),
    ]) {
      await tester.pumpWidget(MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: ThemeData(brightness: brightness),
        home: Center(
            child: MarcoBrandLogo(
                forceLightInk: forceLightInk, showWordmark: wordmark)),
      ));
      final image = tester.widget<Image>(find.byType(Image));
      final asset = (image.image as ResizeImage).imageProvider as AssetImage;
      expect(asset.assetName, 'assets/$name.png');
      expect(image.semanticLabel, 'Marco Movie');
      expect(find.byType(RichText), findsNothing);
    }
  });

  for (final tv in [false, true]) {
    testWidgets(
        'Harmony ${tv ? 'TV' : 'phone'} settings persist gateway credentials and enable routing',
        (tester) async {
      final storage = await initTestStorage(initialPrefs: {
        OnboardingPrefs.officialChannelNoticeVersionKey:
            OnboardingPrefs.currentOfficialChannelNoticeVersion,
      });
      final client = CmsClient();
      OhosRuntime.debugIsOhosOverride = true;
      OhosRuntime.debugDeviceTypeOverride = tv ? 'tv' : 'phone';
      tester.view.physicalSize =
          tv ? const Size(1920, 1080) : const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(MaterialApp(
        home: tv
            ? TvLivingRoomShell(storage: storage, client: client)
            : AdaptiveShell(storage: storage, client: client),
      ));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      if (tv) {
        await tester.tap(find.text('订阅与片源'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tv-open-spider-gateway')));
      } else {
        final row = find.byKey(const ValueKey('ohos-open-spider-extensions'));
        await tester.scrollUntilVisible(row, 220,
            scrollable: find.byType(Scrollable).last);
        await tester.ensureVisible(row);
        await tester.tap(row);
      }
      await tester.pumpAndSettle();
      final url = find
          .byKey(ValueKey(tv ? 'tv-gateway-url' : 'spider-gateway-url-input'));
      final token = find.byKey(
          ValueKey(tv ? 'tv-gateway-token' : 'spider-gateway-token-input'));
      await tester.ensureVisible(url);
      await tester.enterText(url, 'http://127.0.0.1:9981');
      await tester.ensureVisible(token);
      await tester.enterText(token, 'test-token');
      if (tv) {
        // Navigate from the token field through the real focus traversal tree.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
      } else {
        final toggle = find.byKey(const ValueKey('spider-gateway-switch'));
        await tester.ensureVisible(toggle);
        await tester.tap(find.descendant(
            of: toggle, matching: find.byType(CupertinoSwitch)));
      }
      await tester.pumpAndSettle();
      expect(storage.spiderGatewayConfig.token, 'test-token');
      expect(storage.spiderGatewayConfig.normalizedBaseUrl,
          'http://127.0.0.1:9981');
      expect(SpiderPluginRegistry.instance.gatewayConfig.isActive, isTrue);
      await tester.ensureVisible(url);
      await tester.enterText(url, 'http://127.0.0.1:9982');
      final tokenField = find.descendant(
        of: token,
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(tokenField).controller.text, isEmpty);
      expect(storage.spiderGatewayConfig.token, 'test-token');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    });
  }
}
