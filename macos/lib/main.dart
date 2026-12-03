import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'package:window_manager/window_manager.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:media_kit/media_kit.dart';
import 'core/app_log.dart';
import 'core/cms_client.dart';
import 'core/download_service.dart';
import 'core/macos_headless_core.dart';
import 'core/macos_window_bounds.dart';
import 'core/mdk_platform_player.dart';
import 'core/ohos_runtime.dart';
import 'core/storage_service.dart';
import 'ui/adaptive_shell.dart';
import 'ui/apple_theme.dart';
import 'ui/ios_liquid_glass.dart';
import 'ui/tv/tv_living_room_shell.dart';
import 'ui/windows_title_bar.dart';
import 'ui/windows_appearance.dart';

/// Headless background Dart engine entry point launched by the native SwiftUI
/// macOS shell (`AppDelegate.swift`) via `FlutterDartProject.dartEntrypoint`.
///
/// Strictly avoids `runApp`, `windowManager`, `MediaKit`, and `SystemChrome` so
/// no Flutter UI window or graphics surface is initialized.
@pragma('vm:entry-point')
Future<void> macosHeadlessCoreMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLog.init();
  if (Platform.isMacOS && !Platform.environment.containsKey('FLUTTER_TEST')) {
    try {
      fvp.registerWith(
        options: <String, dynamic>{
          'platforms': <String>['macos'],
          'global': <String, dynamic>{
            'log': 'warning',
            'subtitle.fonts.file': '/System/Library/Fonts/PingFang.ttc',
          },
        },
      );
    } catch (e) {
      debugPrint('fvp MDK init warning (headless): $e');
    }
  }
  final storage = await StorageService.init();
  AppLog.instance.setLogDirectory(
    Directory('${storage.dataDirectory.path}/logs'),
  );
  final client = CmsClient();
  try {
    await DownloadService.instance.init(client);
  } catch (e) {
    debugPrint('DownloadService init warning (headless): $e');
  }
  await MacosHeadlessCoreBridge.start(
    storage: storage,
    client: client,
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLog.init();
  await OhosRuntime.ensureInitialized();
  await IosLiquidGlassBridge.ensureInitialized();
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(720, 520));
    if (Platform.isWindows) {
      await windowManager.setTitleBarStyle(
        TitleBarStyle.hidden,
        windowButtonVisibility: false,
      );
      await windowManager.setBackgroundColor(AppleColors.background);
    }
  }
  if (!OhosRuntime.isOhos) {
    try {
      MediaKit.ensureInitialized();
    } catch (e) {
      debugPrint('MediaKit init warning: $e');
    }
    if (Platform.isWindows) {
      MdkPlatformPlayer.ensureInitialized();
    }
  }
  try {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarBrightness: Brightness.dark,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: AppleColors.background,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );
  } catch (_) {}
  final storage = await StorageService.init();
  AppLog.instance.setLogDirectory(Directory('${storage.dataDirectory.path}/logs'));
  GlassworkBackdrop.reduceTransparency.value = false;
  GlassworkBackdrop.intensity.value = 0.68;
  AppleTheme.mode.value = AppleTheme.fromPref(storage.appThemeMode);
  await IosLiquidGlassBridge.setAppearanceMode(storage.appThemeMode);
  if (Platform.isMacOS) {
    final macBounds = MacosWindowBoundsController.installShared(storage);
    await macBounds.syncOnStartup(initialThemeMode: AppleTheme.mode.value);
    AppleTheme.mode.addListener(() {
      macBounds.applyAppearanceMode(AppleTheme.mode.value);
    });
  }
  final client = CmsClient();
  try {
    await DownloadService.instance.init(client);
  } catch (e) {
    debugPrint('DownloadService init warning: $e');
  }
  runApp(MarcoMovieApp(storage: storage, client: client));
}
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  static bool get isDesktopPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux ||
          (OhosRuntime.isOhos &&
              OhosRuntime.deviceProfile.deviceType.toLowerCase() == '2in1'));

  @override
  Set<PointerDeviceKind> get dragDevices => isDesktopPlatform
      ? const {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          PointerDeviceKind.unknown,
        }
      : const {
          PointerDeviceKind.touch,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          PointerDeviceKind.unknown,
        };
}

class MarcoMovieApp extends StatelessWidget {
  final StorageService storage;
  final CmsClient client;
  static const List<String> _cjkFontFallback = [
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'PingFang SC',
    'Heiti SC',
    'SimHei',
  ];
  const MarcoMovieApp({
    super.key,
    required this.storage,
    required this.client,
  });
  @override
  Widget build(BuildContext context) {
    final isWin = defaultTargetPlatform == TargetPlatform.windows;
    final primaryFont = isWin ? 'Microsoft YaHei UI' : null;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppleTheme.mode,
      builder: (context, themeMode, _) {
        return MaterialApp(
          scrollBehavior: const AppScrollBehavior(),
          title: 'Marco Movie',
          debugShowCheckedModeBanner: false,
          themeMode: themeMode,
          theme: ThemeData(
            brightness: Brightness.light,
            fontFamily: primaryFont,
            fontFamilyFallback: _cjkFontFallback,
            scaffoldBackgroundColor: ApplePalette.light.background,
            canvasColor: ApplePalette.light.groupedPrimary,
            primaryColor: ApplePalette.light.accent,
            cupertinoOverrideTheme: CupertinoThemeData(
              brightness: Brightness.light,
              primaryColor: ApplePalette.light.accent,
              scaffoldBackgroundColor: ApplePalette.light.background,
              barBackgroundColor: ApplePalette.light.navBarBg,
              textTheme: CupertinoTextThemeData(
                primaryColor: ApplePalette.light.labelPrimary,
                textStyle: TextStyle(
                  color: ApplePalette.light.labelPrimary,
                  fontFamily: primaryFont,
                  fontFamilyFallback: _cjkFontFallback,
                ),
              ),
            ),
            colorScheme: ColorScheme.light(
              primary: ApplePalette.light.accent,
              secondary: AppleColors.systemIndigo,
              surface: ApplePalette.light.groupedPrimary,
              error: AppleColors.systemRed,
            ),
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.windows: WindowsSmoothPageTransitionsBuilder(),
                TargetPlatform.android: CupertinoPageTransitionsBuilder(),
              },
            ),
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.black.withValues(alpha: 0.05),
            useMaterial3: true,
          ),
          darkTheme: ThemeData(
            brightness: Brightness.dark,
            fontFamily: primaryFont,
            fontFamilyFallback: _cjkFontFallback,
            scaffoldBackgroundColor: AppleColors.background,
            canvasColor: AppleColors.groupedPrimary,
            primaryColor: AppleColors.systemBlue,
            cupertinoOverrideTheme: CupertinoThemeData(
              brightness: Brightness.dark,
              primaryColor: AppleColors.systemBlue,
              scaffoldBackgroundColor: AppleColors.background,
              barBackgroundColor: const Color(0xB81C1C1E),
              textTheme: CupertinoTextThemeData(
                primaryColor: AppleColors.labelPrimary,
                textStyle: TextStyle(
                  color: AppleColors.labelPrimary,
                  fontFamily: primaryFont,
                  fontFamilyFallback: _cjkFontFallback,
                ),
              ),
            ),
            colorScheme: const ColorScheme.dark(
              primary: AppleColors.systemBlue,
              secondary: AppleColors.systemIndigo,
              surface: AppleColors.groupedPrimary,
              error: AppleColors.systemRed,
            ),
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.windows: WindowsSmoothPageTransitionsBuilder(),
                TargetPlatform.android: CupertinoPageTransitionsBuilder(),
              },
            ),
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.white10,
            useMaterial3: true,
          ),
          builder: (context, child) {
            if (child == null) return const SizedBox.shrink();
            final isDark = Theme.of(context).brightness == Brightness.dark;
            final overlayStyle = isDark
                ? const SystemUiOverlayStyle(
                    statusBarBrightness: Brightness.dark,
                    statusBarIconBrightness: Brightness.light,
                    systemNavigationBarColor: AppleColors.background,
                    systemNavigationBarIconBrightness: Brightness.light,
                  )
                : SystemUiOverlayStyle(
                    statusBarBrightness: Brightness.light,
                    statusBarIconBrightness: Brightness.dark,
                    systemNavigationBarColor: ApplePalette.light.background,
                    systemNavigationBarIconBrightness: Brightness.dark,
                  );
            final wrapped = (!kIsWeb &&
                    Platform.isWindows &&
                    !Platform.environment.containsKey('FLUTTER_TEST'))
                ? WindowsImmersiveFrame(child: child)
                : child;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlayStyle,
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontFamily: primaryFont,
                  fontFamilyFallback: _cjkFontFallback,
                ),
                child: isWin
                    ? WindowsAppearanceHost(
                        directory: storage.dataDirectory,
                        child: wrapped,
                      )
                    : wrapped,
              ),
            );
          },
          home: ValueListenableBuilder<int>(
            valueListenable: OhosRuntime.uiModeRevision,
            builder: (context, _, __) {
              if (OhosRuntime.shouldUseTvUi(storage.tvUiMode)) {
                return TvLivingRoomShell(storage: storage, client: client);
              }
              return AdaptiveShell(storage: storage, client: client);
            },
          ),
        );
      },
    );
  }
}
