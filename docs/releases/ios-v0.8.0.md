# Marco Movie iOS / iPadOS 0.8.0 (build 107)

> 仅包含 `iOS / iPadOS` 独立原生版本变更；Android 手机、Android 电视、Android Lite、Windows、macOS、Apple TV 与 HarmonyOS NEXT 保持各自独立发布节奏。

发布日期：2026-12-03。应用版本 `0.8.0`（构建号 `107`），保持原包名 `com.pilipala.marcoMovie` 不变（支持老版本覆盖升级并完整保留本地配置与收藏），同时产出 **Xcode 26 主包（iOS 15.0+ / iOS 26 Liquid Glass SDK）** 与 **Xcode 16 兼容包（iOS 14.0+）**，并原生支持在 **Apple Silicon（M 系列）Mac** 上直接安装与窗口化运行。

## 本版更新内容

1. **100% 原生 Swift / UIKit + C/ObjC++ 重构（独立 `ios/` 客户端工程）**
   - 彻底脱离 Flutter 界面宿主，以纯原生 Swift / UIKit 构建全套 iPhone / iPad / Apple Silicon Mac 客户端界面，内置 `CPython`、`QuickJS`、`NodeMobile` 与 `AVPlayer` + `libmpv` 双引擎播放内核。
   - iOS 26+ 自动启用原生 Liquid Glass 液态玻璃交互体系，iOS 14–18 与自签/巨魔环境自动平滑降级。
2. **全链路剧名净洗与 ClearLogo 透明艺术字修复**
   - 新增 `CanonicalTitleCleaner` 统一剧名净洗与多级回退检索引擎：精准剥离画质/码率/编码/音轨/更新进度与尾随年份描述串，保留合法季号与副标题；统一接入搜索智能聚合、海报补全、剧集刮削与标题视图。
   - 修复 TMDB ClearLogo 非法尺寸桶（优先请求 `/t/p/original` 并即时回退 `/t/p/w500`），避免 HTTP 400/404 误触发图片熔断器；兼容受限沙盒环境下备用域名与 DoH 兜底及国内零代理透明艺术字回退通道。
   - 详情页 Stage 1 与分屏小窗 Stage 2 的「换源控制卡」与「选集区域」正中间新增 `SourceResourceTitleBarView`，展示当前片源与线路的原始未裁剪资源名称及规格并支持长按/点击复制。
3. **网盘分享展开、提取码解析与脚本/采集源兼容性加固**
   - 补齐多网盘分享列表 Cookie 透传、夸克标准请求头与过期 Cookie 匿名重试、主备域自动故障转移，以及联合扫描链接/集名/线路上下文提取常见格式提取码与死链静默过滤。
   - 升级 Guard 静态提取器、扩展多 DEX/资源预算与解析容错，并补齐视频站防风控 `HTTP 412` 自愈重试。
4. **iPadOS 空间视觉重塑 & iPhone Duo 全姿态适配（遵循 Apple HIG）**
   - iPadOS 横屏采用 16:9 宽屏影院 Hero、多列画廊、60/40 分屏小窗详情与统一 34pt 胶囊选集。
   - 新增 `DuoPostureLayoutMath`、`MarcoFormFactorPostureCoordinator` 与右侧竖直液态玻璃控制栏 `MarcoVerticalSideDockView`：完整适配合盖外屏（右侧竖直 Dock + 自动避让右上相机区）、横屏展开内屏（延续右侧竖直 Dock 维持垂直拇指热区）、竖屏展开内屏（回切底部水平悬浮 Dock）、半折书本态（中缝折痕避让 + 双舱布局）及半折帐篷态（上屏纯净视频舞台 + 下屏级联换源与选集操控台）。
5. **精选宇宙归属引擎与播放器铺满/拉伸全屏解锁**
   - 引入 `FranchiseAttributionEngine` 严格校正精选专题宇宙归属，消除跨片厂混排。
   - 修复播放器铺满（`.fill`）/ 拉伸（`.stretch`）及横屏/iPad 画面比例解锁与 `libmpv` Metal 绘制尺寸等比约束。
6. **Apple Silicon（M1/M2/M3/M4）Mac 原生 `.ipa` 安装与运行兼容**
   - 开启 `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = YES` 与 `LSApplicationCategoryType = public.app-category.entertainment`，将 `OpenGLES` 改为弱链接并补充运行时符号检查。
   - 移除会阻塞免费 Apple ID / Sideloadly / PlayCover 在 Mac 安装的受限多播权限，完善嵌套 `.dylib`/`.so` 由内到外重签与 POSIX ZIP 目录项，新增 `validate_info_plist` Mac 兼容性自动验收。
   - `SystemKeychainStore` 在无钥匙串权限环境（`-34018` / `-25291`）自动切换 AES-256-GCM 加密本地保险库；适配 Mac 自由窗口缩放（最小 `760×540`）、放开方向锁定、跳过强制转屏及 `AVQueuePlayer` 直控音量。

## 云端双包构建与自动化验证

- GitHub Actions `iOS & iPadOS Native Verify, Simulator QA & Dual-Toolchain IPA`（[`47073344664`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47073344664) · 精确 `ios/` 构建提交 [`6336cfd9`](https://github.com/Pilipala9919/MarcoMovie/commit/6336cfd93beadb005302bb258dd87452c6ad6bb1)，`main` 合并后 `ios/` 目录与该提交字节一致）：
  - **Offline Guardrails, README Sync & iOS Python Tests**（[`144138104175`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47073344664/job/144138104175)）：公开合规守卫、README 版本同步校验、`test_ios_project.py`（含 Mac `.ipa` 兼容性契约）及 `test_v10_catpaw_patches.py` 全部通过。
  - **iOS & iPadOS Simulator QA**（[`144138103847`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47073344664/job/144138103847)）：`MarcoIOSCore` `swift test` 全部通过；5 轮模拟器全场景回归（`iphone_portrait`、`iphone_landscape`、`ipad_portrait`、`ipad_landscape` 与 `iphone_duo`，覆盖 `testSim01`–`testSim16`）全部通过并完成高清截图人工抽检。
  - **Build iOS & iPadOS Native IPA（Xcode 26 / iOS 15.0+ & Liquid Glass SDK）**（[`144138104282`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47073344664/job/144138104282)）：通过 `swift test`、Mach-O / `Info.plist` / Mac 兼容验收与 `codesign --verify --deep --strict`。
  - **Build iOS 14.0+ Native Compat IPA（Xcode 16 / iOS 14.0+ Universal）**（[`144138104180`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47073344664/job/144138104180)）：通过 Mach-O / `Info.plist` / Mac 兼容验收与 `codesign --verify --deep --strict`。
- **已知边界**：安装包为未签名/临时签名 `.ipa`，需通过巨魔（TrollStore）、AltStore、Sideloadly、LiveContainer、PlayCover 或自签工具安装；真机物理 iPhone / iPad、实体折叠形态设备与多型号 Apple Silicon Mac 的实机长时播放及第三方在线服务联调仍以实机反馈为准。

## Apple Silicon Mac 安装指引

在配备 M1/M2/M3/M4 芯片的 Mac 上可直接安装本版 `.ipa`：
1. **Sideloadly**（推荐，免费 Apple ID 即可）：选择目标设备为本机 Mac，拖入 `MarcoMovie-0.8.0-ios-iphone-ipad-unsigned.ipa` 即可签名安装。
2. **PlayCover**：直接拖入未签名 `.ipa` 即可运行（已内置钥匙串本地加密保险库降级）。

## 资产校验清单（SHA-256）

| 文件 | 大小 (Bytes) | SHA-256 |
|---|---:|---|
| `MarcoMovie-0.8.0-ios-iphone-ipad-unsigned.ipa` | 60547094 | `a402bef9f0e2088090c308f588563d2b196780db3ce1eead7b1c1f3c7536e0dc` |
| `MarcoMovie-0.8.0-ios-iphone-ipad-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.0-ios-iphone-ipad-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.0-ios-unsigned.ipa` | 60547094 | `a402bef9f0e2088090c308f588563d2b196780db3ce1eead7b1c1f3c7536e0dc` |
| `MarcoMovie-0.8.0-ios-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.0-ios-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.0-ios14-unsigned.ipa` | 62983084 | `2cb72e658d0ce5ed1711b0d90c33ec04fee0456150437e5c9ba8cbb0b156efc5` |
| `MarcoMovie-0.8.0-ios14-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.0-ios14-unsigned.ipa` 校验摘要 |
| `MarcoMovie-ios-v0.8.0-source.zip` | 见 Release 页 | 对应主线提交完整源码包（精确字节与 SHA-256 见对应 GitHub Release 发布页） |
| `MarcoMovie-ios-v0.8.0-source.zip.sha256` | — | `MarcoMovie-ios-v0.8.0-source.zip` 校验摘要 |
