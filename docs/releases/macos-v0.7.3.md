# Marco Movie macOS 0.7.3

发布日期：2026-12-03。应用版本 `0.7.3`（构建号 `79`）；Apple Silicon（`arm64`）与 Intel（`x86_64`）通用纯原生桌面应用（`.app` ZIP）。

## 本次更新

- **彻底修复全屏播放时顶部/底部 HUD 与鼠标指针无法自动隐藏**：
  - **移除 `NSTrackingArea` 虚假唤醒（`MarcoPlayerSurfaceContainerView`）**：去除 `.mouseEnteredAndExited` 选项及 `mouseEntered(with:)` 回调，仅保留 `[.mouseMoved, .activeInKeyWindow, .inVisibleRect]`；避免全屏窗口布局调整、HUD 隐藏或侧边抽屉开关重建跟踪区域时反复合成 `mouseEntered` 事件把 HUD 重新拉起。
  - **零位移指针抖动过滤与全屏过渡期保护（`MarcoPlayerHudTracker`）**：为 `libmpv`、`MDK · Metal`、`AVPlayer` 三套视频视图封装独立传递 `(NSEvent.mouseLocation, deltaX, deltaY)`，过滤距离 `< 1.5pt` 且增量 `< 1.0` 的系统合成 `mouseMoved`（如全屏切换或隐藏光标瞬间）；监听 `NSWindow.willEnterFullScreenNotification` / `didEnterFullScreenNotification` / `willExitFullScreenNotification` / `didExitFullScreenNotification` / `didBecomeKeyNotification` / `didResignKeyNotification`，进入全屏期间暂停计时并重置悬停抑制标志（`suppressHoverHoldUntilPointerMoves`），切入全屏后立即按真实状态调度自动隐藏。
  - **AppKit 实时坐标自愈校验，修复 SwiftUI `.onHover(false)` 丢失锁死**：引入 `MarcoPlayerViewportFrameReporter` 在 `.coordinateSpace(name: "marcoPlayerViewport")` 坐标系内实时记录顶栏左右交互按钮、底栏控制条与选集抽屉边界；自动隐藏定时器触发时通过 `NSWindow.mouseLocationOutsideOfEventStream` 实测指针是否仍位于可见 HUD 控件内，彻底消除点击全屏按钮/播放按钮/退出菜单后 `.onHover(false)` 丢失导致 HUD 永久不消失的问题。
  - **收窄顶栏悬停热区与隐藏期点击穿透、完善原生菜单追踪**：顶栏 `.onHover` 从整行宽幅 `HStack` 收窄至左上返回按钮与右上操作按钮组（保持无框顶栏风格）；HUD 隐藏时通过 `.allowsHitTesting(controller.hudVisible)` 禁止隐形控件继续截获悬停与点击；进度条拆分被动悬停（`onHoverActivity`）与主动拖拽（`onInteraction`）；通过 `NSMenu.didBeginTrackingNotification` / `didEndTrackingNotification` 嵌套计数（`menuTrackingDepth`）安全托管 `...` 更多菜单及子菜单打开/关闭后的自动隐藏恢复；仅在全屏且窗口激活且指针位于播放视口内时调用 `NSCursor.setHiddenUntilMouseMoves(true)`，避免双屏场景误藏其他屏幕光标。
  - **修复 `libmpv` / `MDK` 起播初始播放态不同步导致计时器不启动**：
    - `MarcoLibmpvEngine` 在 `MPV_EVENT_FILE_LOADED` 与 `MPV_EVENT_PLAYBACK_RESTART` 主动读取 `pause` 属性并回调 `onPausedChanged`，避免首帧前遗漏 `pause=false` 属性变更导致 `controller.isPlaying` 误停在 `false`。
    - `MarcoMdkEngine` 将 `load()` / `stop()` 初始 `lastPaused` 设为 `true`，确保首次 `MDK_STATE_STOPPED → MDK_STATE_PLAYING` 状态跃迁稳定派发 `onPausedChanged(false)`。
  - **回归测试覆盖**：在 `macos/test_prepare_macos_runner.py` 新增 `test_fullscreen_hud_autohide_contracts`，锁定跟踪区域配置、零位移过滤、AppKit 坐标自愈、全屏/菜单通知监听及 `libmpv` / `MDK` 播放态同步契约。

## 包信息与构建记录

- **macOS 桌面应用包**：`MarcoMovie-0.7.3-macos-desktop.zip`（`146749872` B，兼容别名 `MarcoMovie-0.7.3-macos.zip`），SHA-256：`7dcb65229dc63d1024a85c2834bbed8607a223cf6ddf26fa951a9c6639459a04`。
- **对应源码包**：`MarcoMovie-macos-v0.7.3-source.zip`（精确体积与 SHA-256 见对应 GitHub Release 发布页）。
- **构建提交与 CI 记录**：精确构建 `macos/` 提交 `593b58dd`。[Build macOS Desktop (Job 144098626220 · Run 47061282139)](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47061282139/job/144098626220) / [Public Guardrails (Job 144097132938)](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47061282139/job/144097132938)（`3172` 追踪文件公开合规守卫通过、`11/11` macOS Runner 回归检查通过、全量 `1599` 项 Flutter 测试通过 / `15` 项非桌面跳过、`82/82` 项未修改 `.app` `Mpv.framework` 实测通过、`UNMODIFIED_MPV_SUBTITLE_LIFT=PASS`、`UNMODIFIED_APP_INTEGRITY=PASS`、`codesign --verify --deep --strict` 无 `get-task-allow`、Universal `arm64 + x86_64` 覆盖主程序 / `FlutterMacOS` / `App` / `Mpv.framework` / `node` 且内嵌 `mdk.framework`（`0.40.1`） / `fvp.framework` / `Avcodec.framework` 签名校验通过、`INTEL_LAUNCH_SMOKE=ALIVE_3S`、`CFBundleShortVersionString = 0.7.3` / `CFBundleVersion = 79`）。
- **公证与已知限制**：应用采用 ad-hoc 签名未做 Apple 公证，首次运行如遇系统拦截请右键点击应用选择“打开”或核对官方 `.sha256` 校验和。
