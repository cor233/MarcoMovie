# Marco Movie macOS 0.7.1

发布日期：2026-12-02。应用版本 `0.7.1`（构建号 `77`）；Apple Silicon（`arm64`）与 Intel（`x86_64`）通用纯原生桌面应用（`.app` ZIP）。

## 本次更新

- **Retina 高清横版海报与无损原图解码升级**：
  - 首页巨幕与剧集详情页横版底图优先拉取 TMDB 原画级 `/t/p/original/`（内置 12 MB 体积上限、6 秒超时与自动回退 `/t/p/w1280/`），竖版海报升级至 `/t/p/w780/`。
  - 原生图片解码新增无损直通路径：当原图尺寸处于档位上限内时改用 `CGImageSourceCreateImageAtIndex` 原像素解码，同时提升 Retina 解码上限（`.hero = 3840`、`.landscape = 1920`、`.card = 800`）。
  - 修复豆瓣剧照请求 `/view/photo/raw/` 触发 `HTTP 403` 导致回退低清图的问题（统一规范为无鉴权高画质 `/view/photo/l/`），并升级横版缓存命名空间至 `backdrop_hd3|` / `hd3:` / `hero_hd3_`，升级后自动刷新旧版模糊缓存。
- **Anime4K 超分默认关闭与防卡顿优化**：
  - 强制新装与老版本升级（`0.7.1` 一次性启动迁移）均默认关闭 Anime4K 实时超分（`desktop_anime4k_preset = "off"`），避免用户无感开启后触发 GPU 帧率卡顿。
  - 修复播放器 HUD 关闭超分未持久化写回 `off` 的缺陷（重新进入播放不再自动反弹开启），同时将播放页临时开启超分改为仅本次会话生效（不永久写死）。
  - 优化 `libmpv` 默认渲染配置（`glsl-shaders=""`、`scale/cscale/dscale=bilinear`、`hdr-compute-peak=no`、`gpu-shader-cache=yes`），开启超分时自动关闭 `interpolation` 避免双倍 GPU 负载。
- **修复进入播放画面卡住不动（有声无画 / 拖动进度条画面不刷新）**：
  - 全面修复 `CAOpenGLLayer` / `CVDisplayLink` / `libmpv` 渲染循环中的 6 处死锁与丢帧缺陷：为 `frameRequestInFlight` 增加超时看门狗防止 Core Animation 合并重绘后永久卡死、在视图尺寸为零或未挂载时避免误吞 `MPV_RENDER_UPDATE_FRAME` 标志、在非 VSync/Resize/Seek 重绘路径补齐 `mpv_render_context_update` 拉取最新解码帧、增强 `CVDisplayLinkStart` 与 `releaseCGLContext` 恢复机制、将视频视图重绘策略改为 `.onSetNeedsDisplay`，并把视频画面层移出 SwiftUI `.animation(...)` 动画作用域。
- **艺术字（ClearLogo）精准核对与防错配加固**：
  - 针对短片名（纯拉丁/数字少于 4 字符如 `DB`/`AI`/`Up` 或单字中文）禁用 Bing 兜底，无官方透明艺术字时干净退回原生排印标题。
  - Swift 与 Dart 双通道同步拉黑维基百科/图库/图标站等非影视域名及通用徽标关键词，强制仅在结果卡片标题/描述中做整词边界或精确中文核对并校验影视线索/年份，Bing 兜底收紧横向宽字标比例（`>= 1.45:1`）以拦截 1:1 圆形/方形网站徽标。
  - TMDB 与 B 站/Bangumi 均补齐严格片名与年份（`±2` 年）核对，不再盲取 `results[0]`，竞速策略升级为**官方 TMDB > B 站/Bangumi > 严格 Bing** 分级覆盖，并升级磁盘缓存命名空间（`marco_macos_clearlogos_v3` / `clearlogo_v2`）自动淘汰历史错配图标。

## 包信息与构建记录

- **macOS 桌面应用包**：`MarcoMovie-0.7.1-macos-desktop.zip`（`146484423` B，兼容别名 `MarcoMovie-0.7.1-macos.zip`），SHA-256：`bb75036743d8d41715d7fff669d30f1248060c384517c1c6ede004b80e8659d5`。
- **对应源码包**：`MarcoMovie-macos-v0.7.1-source.zip`（精确体积与 SHA-256 见对应 GitHub Release 发布页）。
- **构建提交与 CI 记录**：精确构建 `macos/` 提交 `7afc0022`。[Build macOS Desktop (Job 143382693123 · Run 46858278692)](https://github.com/Pilipala9919/MarcoMovie/actions/runs/46858278692/job/143382693123) / [Public Guardrails (Job 143380463756)](https://github.com/Pilipala9919/MarcoMovie/actions/runs/46858278692/job/143380463756)（`2978` 追踪文件公开合规守卫通过、全量 `1597` 项 Flutter 测试通过 / `15` 项非桌面跳过、`82/82` 项未修改 `.app` `Mpv.framework` 实测通过、`codesign --verify --deep --strict` 无 `get-task-allow`、Universal `arm64 + x86_64` 与 `Avcodec` `pgssub` 校验通过、`INTEL_LAUNCH_SMOKE=ALIVE_3S`、`CFBundleShortVersionString = 0.7.1` / `CFBundleVersion = 77`）。
- **公证与已知限制**：应用采用 ad-hoc 签名未做 Apple 公证，首次运行如遇系统拦截请右键点击应用选择“打开”或核对官方 `.sha256` 校验和。
