# Marco Movie iOS / iPadOS 0.8.9 (build 116)

> 仅包含 `iOS / iPadOS` 独立原生版本变更；Android 手机、Android 电视、Android Lite、Windows、macOS、Apple TV 与 HarmonyOS NEXT 保持各自独立发布节奏。

发布日期：2026-12-08。应用版本 `0.8.9`（构建号 `116`），保持原包名 `com.pilipala.marcoMovie` 不变（支持老版本覆盖升级并完整保留本地配置与收藏），同时产出 **Xcode 26 主包（iOS 15.0+ / iOS 26 Liquid Glass SDK）** 与 **Xcode 16 兼容包（iOS 14.0+）**，并原生支持在 **Apple Silicon（M 系列）Mac** 上直接安装与窗口化运行。

## 本版更新内容

1. **零 VPN 场景透明艺术字（ClearLogo）拉取深度加速与 DoH 引擎升级**
   - **RFC 8484 二进制 DoH 与防明文抢跑**：在 `DohResolver` 实现 RFC 8484 二进制 DNS Wire 编解码，接入 `223.5.5.5/dns-query`（AliDNS）与 `1.12.12.12/dns-query`（DNSPod）真实加密端点；将明文 HTTP-DNS（`119.29.29.29/d`）延后 `0.35s` 启动以杜绝抢跑取消加密 DoH。
   - **多源共识合并、IPv4 优先与好/坏 IP 亲和记忆**：新增 `0.22s` 多源合并窗口（跨解析器共识 IP 优先 + 轮询交错）、`AAAA` 最多宽限 `120ms` 不阻塞快 `A` 记录、单域名好 IP 固定（10 分钟）与坏 IP 冷却（5 分钟），并扩充已知 DNS 污染黑洞 IPv4/网段过滤表。
   - **0.75s 对冲并发与粘性快车道**：重构 `TmdbNetworkCoordinator` 的 API、图床与免 Key 网页请求调度，无 VPN 遭遇直连卡顿时不再傻等完整 `3.2s–4.5s` 超时，而是 `0.75s` 即并发拉起 DoH 与官方备用域（`api.tmdb.org` / `media.themoviedb.org`）；一旦走通则当前网络会话后续多跳请求直接 `0ms` 并发，切网或开关 VPN 时自动重置并清空 DoH 缓存。
   - **免 Key 网页通道补全中文艺术字**：`www.themoviedb.org` 搜索补齐 `language=zh-CN`，并并发拉取 `/images/logos?language=zh-CN&image_language=zh` 与默认 `/images/logos` 去重合并，避免中文透明片名藏在默认英文标签页之外。
2. **自定义 TMDB 反向代理纠错、单域反代图床兜底与一键连通性诊断**
   - **反代地址自动规范化**：`normalizeApiMirrorBaseUrl` / `normalizeImageMirrorBaseUrl` 支持直接输入裸域名（自动补全 `https://`），并自动剥离多余 `/3`、`/t/p` 及 `/t/p/<size>` 后缀，彻底消除拼接出 `/3/3/...` 或 `/t/p/t/p/...` 导致的 HTTP 404。
   - **单域统一反代与状态联动**：修复自定义镜像 `2xx` 未同步刷新 API 连通状态的问题；当用户仅填写单域 API 反代（留空图片镜像）且官方图床受阻时，自动回退探测 `<apiMirror>/t/p/...` 并校验真实图片魔数与 `Content-Type`（拒绝伪 200 HTML 报错页）；保存或清空 Key 与镜像时联动清理 `DohResolver` 缓存。
   - **设置页一键连通性测试**：在「外观与片源显示 → 片方艺术字标与高清剧照」新增 **「测试 TMDB 连通性（API / 反代 / 图床）」**，并行实测 API 与图床路由及耗时，精准提示 401 缺/错 Key、404 路径转发错误或缺少图片反代。

## 云端双包构建与自动化验证

- GitHub Actions `iOS & iPadOS Native Verify, Simulator QA & Dual-Toolchain IPA`（[`48010794901`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48010794901) · 精确 `ios/` 构建提交 [`c34eb28a`](https://github.com/Pilipala9919/MarcoMovie/commit/c34eb28a2e107bb5d1f8b526931f95d2e8135c5f)，`main` 合并后 `ios/` 目录与该提交字节一致）：
  - **Offline Guardrails, README Sync & iOS Python Tests**（[`147287966155`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48010794901/job/147287966155)）：公开合规守卫（3458 文件）、README 版本同步校验及全部 34 项 iOS Python 工程与契约测试通过。
  - **iOS & iPadOS Simulator QA**（[`147287966570`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48010794901/job/147287966570)）：`MarcoIOSCore` 全量 `swift test`（277/277 通过，含 6 组零 VPN DoH/对冲竞速/反代规范化与连通性诊断专项单测）与多形态模拟器（iPhone / iPad 横竖屏与 iPhone Duo）全场景回归及高清截图验收全部通过。
  - **Build iOS & iPadOS Native IPA（Xcode 26 / iOS 15.0+ & Liquid Glass SDK）**（[`147287966400`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48010794901/job/147287966400)）：通过 `swift test`（277/277）、132 个 `arm64` Mach-O / `Info.plist` / Apple Silicon Mac 兼容验收与 `codesign --verify --deep --strict`。
  - **Build iOS 14.0+ Native Compat IPA（Xcode 16 / iOS 14.0+ Universal）**（[`147287966259`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48010794901/job/147287966259)）：通过 133 个 `arm64` Mach-O / `Info.plist` / Apple Silicon Mac 兼容验收与 `codesign --verify --deep --strict`。
- **已知边界**：安装包为未签名/临时签名 `.ipa`，需通过巨魔（TrollStore）、AltStore、Sideloadly、LiveContainer、PlayCover 或自签工具安装；若所在运营商网络对 TMDB 官方 IP 段实施直接 TCP/SNI 阻断，仍建议在设置页填入自建 TMDB 反代并用「测试 TMDB 连通性」一键验证。

## Apple Silicon Mac 安装指引

在配备 M1/M2/M3/M4 芯片的 Mac 上可直接安装本版 `.ipa`：
1. **Sideloadly**（推荐，免费 Apple ID 即可）：选择目标设备为本机 Mac，拖入 `MarcoMovie-0.8.9-ios-iphone-ipad-unsigned.ipa` 即可签名安装。
2. **PlayCover**：直接拖入未签名 `.ipa` 即可运行（已内置钥匙串本地加密保险库降级）。

## 资产校验清单（SHA-256）

| 文件 | 大小 (Bytes) | SHA-256 |
|---|---:|---|
| `MarcoMovie-0.8.9-ios-iphone-ipad-unsigned.ipa` | 62565560 | `e3f1b1436f02afbe62a763a461214b46ae6337b31fc77db47c577eadefaae9e4` |
| `MarcoMovie-0.8.9-ios-iphone-ipad-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.9-ios-iphone-ipad-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.9-ios-unsigned.ipa` | 62565560 | `e3f1b1436f02afbe62a763a461214b46ae6337b31fc77db47c577eadefaae9e4` |
| `MarcoMovie-0.8.9-ios-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.9-ios-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.9-ios14-unsigned.ipa` | 64981344 | `df4a2f983b2c8a3c07117915bf0874771d880c2ff72c7acb1cc58c8f267b59d6` |
| `MarcoMovie-0.8.9-ios14-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.9-ios14-unsigned.ipa` 校验摘要 |
| `MarcoMovie-ios-v0.8.9-source.zip` | 见 Release 页 | 对应主线提交完整源码包（精确字节与 SHA-256 见对应 GitHub Release 发布页） |
| `MarcoMovie-ios-v0.8.9-source.zip.sha256` | — | `MarcoMovie-ios-v0.8.9-source.zip` 校验摘要 |
