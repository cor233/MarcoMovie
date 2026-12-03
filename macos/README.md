# Marco Movie — macOS 桌面端（100% 纯原生 macOS 14+ 独立工程）

`macos/` 是 Marco Movie 的**独立 macOS 桌面端（macOS 14.0 Sonoma+，Apple Silicon & Intel Universal）**工程目录，与 `flutter/`（iOS / iPadOS / Windows / HarmonyOS）彻底解耦、各自独立演进与发版。

## 架构概览

- **100% 纯原生 UI（零 Flutter 画布）**：`macos/macos_native/` 下全部采用 SwiftUI + AppKit（`NavigationSplitView` + 原生 `NSToolbar` + 原生 `NSMenu` 系统菜单栏 + 独立 `⌘,` 偏好设置窗口 `toolbarStyle = .preference`），彻底移除 `FlutterViewController` / `FlutterView`。
- **原生硬件渲染播放器**：原生 `CAOpenGLLayer` + `mpv_render_context` OpenGL FBO + `CVDisplayLink` 硬件垂直同步 + `videotoolbox` 硬解 + 4K HDR（BT.2390）+ ASS/PGS 字幕与多音轨 + 音画分离 HLS，并在 `Mpv.framework` 不可用时平滑回退原生 `AVPlayerView`；弹幕层采用原生 `TimelineView(.animation)` + `Canvas`。
- **无头后台 Dart 核心**：`MainFlutterWindow` 启动 `FlutterEngine(name: "marco_headless_core", project: nil, allowHeadlessExecution: true)` 运行 `@pragma('vm:entry-point') macosHeadlessCoreMain()`，通过单一双向 `marco_movie/native_core` JSON 通道复用 `CmsClient`、QuickJS、Python、CatPaw、4K 网盘、`LocalMediaLease`、弹弹Play、剧集刮削、离线下载与 WebDAV/局域网同步。

## 构建与验证

- **版本清单**：`macos/edition-versions.json`
- **CI 构建任务**：`.github/workflows/build-multiplatform.yml` → `build-macos`（`workflow_dispatch` `target=macos`）
- **更新通道**：`updates/macos.json`
- **独立验证命令**：
  - Runner 回归：`python3 -m unittest discover -s macos -p "test_*.py"`
  - 代码分析与测试：`cd macos && flutter pub get && flutter analyze --no-fatal-infos --no-fatal-warnings && flutter test`
  - 成品验包：`python3 scripts/verify_macos_candidate.py --app <MarcoMovie.app> --flutter-dir macos`
