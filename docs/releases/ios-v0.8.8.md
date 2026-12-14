# Marco Movie iOS / iPadOS 0.8.8 (build 115)

> 仅包含 `iOS / iPadOS` 独立原生版本变更；Android 手机、Android 电视、Android Lite、Windows、macOS、Apple TV 与 HarmonyOS NEXT 保持各自独立发布节奏。

发布日期：2026-12-08。应用版本 `0.8.8`（构建号 `115`），保持原包名 `com.pilipala.marcoMovie` 不变（支持老版本覆盖升级并完整保留本地配置与收藏），同时产出 **Xcode 26 主包（iOS 15.0+ / iOS 26 Liquid Glass SDK）** 与 **Xcode 16 兼容包（iOS 14.0+）**，并原生支持在 **Apple Silicon（M 系列）Mac** 上直接安装与窗口化运行。

## 本版更新内容

1. **杜比视界（Dolby Vision）起播色偏、暗部死黑与亮部过曝全链路修复**
   - **消除起播瞬时色偏（绿/品红闪烁）**：对含杜比视界标识的点播流引入 ≤450ms 预载 Range 探测（带规范化 `User-Agent` / `Referer`），在 `MMMpvNativeBridge` 新增原子色域代际同步（`committedColorEpoch` / `commitColorEpochAndRender:`），结合 `MarcoMpvMetalView` 首帧等待与过期帧丢弃门禁，以及 VUI 非空校验（避免在流参数到达前误将 DV Profile 7/8 切入 DV5 管线），确保首帧即采用准确色域目标。
   - **补齐 HEVC RPU 多项式重塑 LUT（恢复暗部层次与抑止高光过冲）**：在 `DolbyVisionStreamProbe` 完整解析 `rpu_data_mapping` 分段多项式重塑曲线（支持多 RPU 扫描、`use_prev_vdr_rpu_flag` 继承、片头黑场退化曲线过滤、OLED 纯黑锚点 `lumaLut[0] = 0.0` 及 `source_min_pq` / `source_max_pq` 峰值提取），对大附件 MKV 补充后台 1.5 MiB 偏移探测，并在 Metal Shader Step 1.5 接入 33 点亮度 / 17 点色度 LUT 逆重塑。
   - **修复亮部过曝死白（BT.2390-9 实时 EDR 映射）**：将 DV Profile 5 EDR 输出切换为 `.extendedLinearDisplayP3`（`1.0 == 203 nits` BT.2408 漫反射白，避免 `itur_2100_PQ` 无元数据硬裁），引入 ITU-R BT.2390-9 感知 Hermite EETF 色调映射，并实时追踪 `UIScreen.currentEDRHeadroom` 与系统亮度变化通知，按实际可用 EDR 余量平滑滚降高光。
2. **修复直板 iPhone 误识别为 iPhone Duo 折叠形态**
   - 移除 `MarcoFormFactorPostureCoordinator` 在 iOS 27.1+ 所有直板机型上因挂接系统 `UIHingeInteraction` 而提前锁死 `hasConfirmedFoldableHardwareSession` 的逻辑，引入 `isDefinitiveStraightPhoneHardware` 硬件宽高比校验（直板手机短长比 `< 0.62` 绝不进入折叠态）；同步在 `DuoPostureLayoutMath` 加固短长比门禁，彻底杜绝直板 iPhone 出现侧栏竖直导航与折叠页边距错位。
3. **修复卸载重装后网盘 Cookie 残留（干净重装自动清理孤立钥匙串）**
   - 在 `IOSStorageManager` 引入沙盒安装哨兵（`UserDefaults` + 沙盒文件双校验）：检测到卸载后全新安装时自动清理残留于系统钥匙串的本机及旧版 Flutter 网盘凭据与敏感密钥；同时对 `0.8.0–0.8.7` 与旧版 Flutter 覆盖升级保持 100% 无损保留本地配置、收藏与网盘登录态。

## 云端双包构建与自动化验证

- GitHub Actions `iOS & iPadOS Native Verify, Simulator QA & Dual-Toolchain IPA`（[`47976308895`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47976308895) · 精确 `ios/` 构建提交 [`225cfac5`](https://github.com/Pilipala9919/MarcoMovie/commit/225cfac5628e897992d77241e3a65593b9283afb)，`main` 合并后 `ios/` 目录与该提交字节一致）：
  - **Offline Guardrails, README Sync & iOS Python Tests**（[`147174410621`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47976308895/job/147174410621)）：公开合规守卫（3454 文件）、README 版本同步校验及全部 33 项 iOS Python 工程与契约测试通过。
  - **iOS & iPadOS Simulator QA**（[`147174410544`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47976308895/job/147174410544)）：`MarcoIOSCore` 全量 `swift test`（含直板防误判、重装清钥匙串、杜比视界 RPU 重塑与 BT.2390 EDR 专项单测）与多形态模拟器（iPhone / iPad 横竖屏与 iPhone Duo）全场景回归及高清截图验收全部通过。
  - **Build iOS & iPadOS Native IPA（Xcode 26 / iOS 15.0+ & Liquid Glass SDK）**（[`147174410664`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47976308895/job/147174410664)）：通过 `swift test`、132 个 `arm64` Mach-O / `Info.plist` / Apple Silicon Mac 兼容验收与 `codesign --verify --deep --strict`。
  - **Build iOS 14.0+ Native Compat IPA（Xcode 16 / iOS 14.0+ Universal）**（[`147174410300`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47976308895/job/147174410300)）：通过 133 个 `arm64` Mach-O / `Info.plist` / Apple Silicon Mac 兼容验收与 `codesign --verify --deep --strict`。
- **已知边界**：安装包为未签名/临时签名 `.ipa`，需通过巨魔（TrollStore）、AltStore、Sideloadly、LiveContainer、PlayCover 或自签工具安装；真机物理 iPhone / iPad、折叠形态真机及多型号 Apple Silicon Mac 的杜比视界实机观感与长时播放以实机反馈为准。

## Apple Silicon Mac 安装指引

在配备 M1/M2/M3/M4 芯片的 Mac 上可直接安装本版 `.ipa`：
1. **Sideloadly**（推荐，免费 Apple ID 即可）：选择目标设备为本机 Mac，拖入 `MarcoMovie-0.8.8-ios-iphone-ipad-unsigned.ipa` 即可签名安装。
2. **PlayCover**：直接拖入未签名 `.ipa` 即可运行（已内置钥匙串本地加密保险库降级）。

## 资产校验清单（SHA-256）

| 文件 | 大小 (Bytes) | SHA-256 |
|---|---:|---|
| `MarcoMovie-0.8.8-ios-iphone-ipad-unsigned.ipa` | 62487725 | `b04a6f1e5cc8079a2b83fcee4dde47bb2e04bb86cba641964d8f2190e7840180` |
| `MarcoMovie-0.8.8-ios-iphone-ipad-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.8-ios-iphone-ipad-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.8-ios-unsigned.ipa` | 62487725 | `b04a6f1e5cc8079a2b83fcee4dde47bb2e04bb86cba641964d8f2190e7840180` |
| `MarcoMovie-0.8.8-ios-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.8-ios-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.8-ios14-unsigned.ipa` | 64902443 | `1280ce019b4b23ab69ee6946f27f03552ec0b368a6ccc3aea506457abfe597bb` |
| `MarcoMovie-0.8.8-ios14-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.8-ios14-unsigned.ipa` 校验摘要 |
| `MarcoMovie-ios-v0.8.8-source.zip` | 见 Release 页 | 对应主线提交完整源码包（精确字节与 SHA-256 见对应 GitHub Release 发布页） |
| `MarcoMovie-ios-v0.8.8-source.zip.sha256` | — | `MarcoMovie-ios-v0.8.8-source.zip` 校验摘要 |
