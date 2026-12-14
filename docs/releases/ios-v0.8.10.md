# Marco Movie iOS / iPadOS 0.8.10 (build 117)

> 仅包含 `iOS / iPadOS` 独立原生版本变更；Android 手机、Android 电视、Android Lite、Windows、macOS、Apple TV 与 HarmonyOS NEXT 保持各自独立发布节奏。

发布日期：2026-12-08。应用版本 `0.8.10`（构建号 `117`），保持原包名 `com.pilipala.marcoMovie` 不变（支持老版本覆盖升级并完整保留本地配置与收藏），同时产出 **Xcode 26 主包（iOS 15.0+ / iOS 26 Liquid Glass SDK）** 与 **Xcode 16 兼容包（iOS 14.0+）**，并原生支持在 **Apple Silicon（M 系列）Mac** 上直接安装与窗口化运行。

## 本版更新内容

1. **iPad 首页沉浸式海报、顶部导航齐平、专题满行自适应与片库标题放大**
   - **消除 Hero 底部分割横线与主体裁切**：将左侧叙事压暗渐变迁入 `artworkContainer.layer` 内统一受 8 段底部渐隐遮罩控制，彻底消除横/竖屏下的硬切横线；升级 `PosterImageLoader.applyUpperThirdCinematicCrop` 按画幅比例精确计算偏上安全区构图，并优化 iPad 静止态视差缩放（静止态 `1.01x` 不裁剪主体、横滑按位移量动态提升防露边）。
   - **iPad 竖屏顶部导航单行齐平**：新增 `MarcoPadTopTabBarView` 竖屏紧凑模式（保持 46pt 高度与同心圆角，搜索胶囊收拢为圆形图标），通过 `DuoPostureLayoutMath.padHeaderAlignedTopOffset` 将左侧品牌 Logo、中间浮动 Dock 与右侧功能胶囊在 700–979pt iPad 竖屏宽度严格对齐同一中轴线（仅窄分屏换行）。
   - **专题满行自适应 & 片库标题放大**：重构 iPad 首页专题布局算法（制片厂画廊与精选海报墙 3 板块在横/竖屏均等分铺满整行 100% 宽度，4 板块与 6 板块自适应横屏单行、竖屏 2×2 / 3×2 排版，海报三联图等比拉伸）；放大 iPad 端片库/剧集卡片标题与副标题字号（`16.5pt semibold` / `13.5pt`）。
2. **iPad 详情页横/竖屏专属重构与全端选源/线路零回弹修复**
   - **iPad 详情页全新排版**：压缩横/竖屏 Hero 高度，将原本三条通栏拆分为双栏控制区（左 56% 换源换线卡、右 44% 资源标题与状态提示）；多集剧集切换为紧凑 4–5 列（横屏）/ 3–4 列（竖屏）网格并修复剧照卡底部 90pt 黑边留白（严格 16:9）；单集电影升级为横向影院卡片并隐藏冗余单集胶囊。
   - **全端（iPhone / iPhone Duo / iPad）选源与线路防闪退回弹**：新增 `SelectedLineSnapshot` 与 `PlaybackLineSelectionResolver`，在 Stage 1 → Stage 2 网盘分享展开、ID 扩展、已登录优先重排及详情页 → 分屏小窗衔接期间锁定用户显式选择的线路，禁止对主动选线静默回退默认线路，并加入请求代次防并发覆盖与线路抽屉签名去重。
3. **播放器防息屏、艺术字与 HUD 互斥隐藏、电视端风格悬浮时间显示**
   - **播放过程防自动息屏**：新增引用计数 `MarcoScreenAwakeGuard` 统一托管 `UIApplication.shared.isIdleTimerDisabled`，覆盖全屏播放器、分屏小窗与直播播放/缓冲状态，暂停或离场自动恢复系统息屏。
   - **HUD 与艺术字互斥自动隐藏**：全屏播放器拉起 HUD 时自动隐藏透明剧名艺术字，打开艺术字调节面板时同步隐藏主 HUD，彻底杜绝叠字遮挡影响可读性。
   - **电视端风格右上角时间与时钟悬浮**：替换为无边框阴影排版的 `已播 / 总时长 | 当前时间`（直播显示红点 `LIVE | 当前时间`），每秒实时刷新、默认开启，支持在播放器「更多」菜单及播放设置中一键开关。
4. **原生 iOS「软件更新」样式页面、巨魔/轻松签一键导入与一键导出备份**
   - **原生软件更新体验**：重构「关于与更新」页面为 iOS 系统设置风格的「软件更新」卡片，支持版本更新说明展示、实时下载进度条与强制 SHA-256 校验，一键下载并拉起巨魔（`apple-magnifier://install?url=...`）或通过系统分享表导入轻松签等自签工具（iPad 正确锚定 Popover）。
   - **一键导出 / 导入 `.json` 备份**：在「云同步与本地备份」及「关于与更新」新增一键导出 `.json` 备份文件（支持存储到「文件」/ iCloud / 隔空投送）及一键选择 `.json` 文件还原。

## 云端双包构建与自动化验证

- GitHub Actions `iOS & iPadOS Native Verify, Simulator QA & Dual-Toolchain IPA`（[`48052029045`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48052029045) · 精确 `ios/` 构建提交 [`3c862451`](https://github.com/Pilipala9919/MarcoMovie/commit/3c862451c7f4c4098df3b6a90aec9c2c46c942b8)，`main` 合并后 `ios/` 目录与该提交字节一致）：
  - **Offline Guardrails, README Sync & iOS Python Tests**（[`147427906361`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48052029045/job/147427906361)）：公开合规守卫（3463 文件）、README 版本同步校验及全部 35 项 iOS Python 工程与契约测试通过。
  - **iOS & iPadOS Simulator QA**（[`147427906383`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48052029045/job/147427906383)）：`MarcoIOSCore` 全量 `swift test`（285/285 通过，含 8 项 iPad 布局/防回弹选线/更新进度/电视时钟偏好单测）与 5 形态模拟器（iPhone 竖/横、iPhone Duo、iPad 竖/横）全场景回归（零失败、零崩溃）及高清截图验收全部通过。
  - **Build iOS & iPadOS Native IPA（Xcode 26 / iOS 15.0+ & Liquid Glass SDK）**（[`147427906017`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48052029045/job/147427906017)）：通过 `swift test`（285/285）、132 个 `arm64` Mach-O / `Info.plist` / Apple Silicon Mac 兼容验收与 `codesign --verify --deep --strict`。
  - **Build iOS 14.0+ Native Compat IPA（Xcode 16 / iOS 14.0+ Universal）**（[`147427906386`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48052029045/job/147427906386)）：通过 133 个 `arm64` Mach-O / `Info.plist` / Apple Silicon Mac 兼容验收与 `codesign --verify --deep --strict`。
- **已知边界**：安装包为未签名/临时签名 `.ipa`，需通过巨魔（TrollStore）、轻松签、AltStore、Sideloadly、LiveContainer、PlayCover 或自签工具安装；真机实测体验与第三方签名器跳转行为仍以各硬件与系统版本为准。

## Apple Silicon Mac 安装指引

在配备 M1/M2/M3/M4 芯片的 Mac 上可直接安装本版 `.ipa`：
1. **Sideloadly**（推荐，免费 Apple ID 即可）：选择目标设备为本机 Mac，拖入 `MarcoMovie-0.8.10-ios-iphone-ipad-unsigned.ipa` 即可签名安装。
2. **PlayCover**：直接拖入未签名 `.ipa` 即可运行（已内置钥匙串本地加密保险库降级）。

## 资产校验清单（SHA-256）

| 文件 | 大小 (Bytes) | SHA-256 |
|---|---:|---|
| `MarcoMovie-0.8.10-ios-iphone-ipad-unsigned.ipa` | 62622650 | `4bb5b7974f2719adcba5cbe44a7b9d4e53b43092549333ec9821ca9ec6a39453` |
| `MarcoMovie-0.8.10-ios-iphone-ipad-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.10-ios-iphone-ipad-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.10-ios-unsigned.ipa` | 62622650 | `4bb5b7974f2719adcba5cbe44a7b9d4e53b43092549333ec9821ca9ec6a39453` |
| `MarcoMovie-0.8.10-ios-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.10-ios-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.10-ios14-unsigned.ipa` | 65045247 | `2fbf0917c6514982c424ad17d0b784c59e8369e77da2f7b2dcfed9fe18016878` |
| `MarcoMovie-0.8.10-ios14-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.10-ios14-unsigned.ipa` 校验摘要 |
| `MarcoMovie-ios-v0.8.10-source.zip` | 见 Release 页 | 对应主线提交完整源码包（精确字节与 SHA-256 见对应 GitHub Release 发布页） |
| `MarcoMovie-ios-v0.8.10-source.zip.sha256` | — | `MarcoMovie-ios-v0.8.10-source.zip` 校验摘要 |
