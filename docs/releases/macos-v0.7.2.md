# Marco Movie macOS 0.7.2

发布日期：2026-12-02。应用版本 `0.7.2`（构建号 `78`）；Apple Silicon（`arm64`）与 Intel（`x86_64`）通用纯原生桌面应用（`.app` ZIP）。

## 本次更新

- **修复杜比视界（Dolby Vision）播放色彩偏绿/偏紫 — 新增原生 `MDK · Metal (杜比视界)` 渲染内核**：
  - 集成随包分发的 Universal（`arm64 + x86_64`）`mdk.framework`（`0.40.1`），新增原生 Swift 桥接 `MarcoMdkBridge.swift`（`CAMetalLayer` 直出渲染管线、`OSAllocatedUnfairLock` 尺寸安全缓存与生命周期防护）并在无头 Dart 入口注册 `fvp.registerWith(...)`。
  - 自动探测杜比视界片源（支持片源/轨道标识首帧直通以及运行期监听 `libmpv` `video-params/colormatrix` 自动无缝接力至 `MDK · Metal`），彻底解决杜比视界 Profile 5 等片源在 OpenGL 管线下色彩发绿/发紫的问题。
  - 支持 `MDK → libmpv` 异常自动回退保护，并在播放器顶部 `...` 更多菜单新增手动切换「播放内核（`libmpv` / `MDK · Metal (杜比视界)`）」入口，兼顾常规 HDR/超分与杜比视界观影体验。
- **修复非网盘片源（直链 / HLS / 嗅探解析源）拉流失败提示“无法播放当前视频”**：
  - **`libmpv` / `MDK` HLS 与网络解封装修复**：补齐 `demuxer-lavf-o` / `avformat` 关键参数 `allowed_extensions=ALL`、`strict=experimental`、`seg_max_retry=5`、`protocol_whitelist=[udp,rtp,tcp,tls,data,file,http,https,crypto]` 与 `tls_verify=0`，放行 AES-128 `.key` 密钥及无扩展名/伪装后缀 HLS 分片；移除破坏 HTTP/1.1 短连接与本地代理复用链路的 `multiple_requests=1` 及无效的 `demuxer-lavf-probesize=0`，提升点播/直播/RTSP 网络超时并修正多请求头 `http-header-fields` `OPT_STRINGLIST` 逗号分隔符（`,` 替代 `:`）。
  - **本地媒体代理（`LocalMediaLease`）DoH 抗污染与 TLS 容错**：为非网盘点播代理接入 `CmsDohResolver.shared.connect`（避免运营商 DNS 污染直链 CDN）并新增 HTTPS 握手异常自愈容错客户端（自动兼容自签名/证书异常边缘节点），不再误报 `502 Bad Gateway`。
  - **磁盘块缓存（`DiskBlockCache`）防超时流式直传**：将非 Range 全量缓冲上限由 `64 MiB` 降至 `2 MiB`、对块 0 Range 探测遭遇 `400`/`403`/`405`/`500`/`501` 拒绝时自动降级无 `Range` 重试，并对无 `Content-Length` 的分块 `200 OK` 流立即直传首字节，消除播放器起播等待超时。
  - **无头网页嗅探器（`HeadlessMediaWebSniffer`）兼容升级**：放行静音自动播放以触发懒加载网页播放器请求媒体地址，补齐 `rules`/`ads`/`clickScript` 规则与点击脚本执行及自签名 HTTPS 解析页证书信任。
  - **两阶段首帧前自动兜底恢复**：当非网盘本地代理流在首帧渲染前异常时，自动回退携带完整 `directPlayUrl` / `directHeaders` 的直连模式重试（网盘与离线缓存保持凭证隔离不直连泄露）；若 `libmpv` 仍首帧失败则自动切换至 `MDK · Metal` 引擎二次尝试（带双向防死循环护栏）。

## 包信息与构建记录

- **macOS 桌面应用包**：`MarcoMovie-0.7.2-macos-desktop.zip`（`146693241` B，兼容别名 `MarcoMovie-0.7.2-macos.zip`），SHA-256：`a9d0ff245c286e3a102a948d445da425fee5a8c195721723c2107722e4617fb9`。
- **对应源码包**：`MarcoMovie-macos-v0.7.2-source.zip`（精确体积与 SHA-256 见对应 GitHub Release 发布页）。
- **构建提交与 CI 记录**：精确构建 `macos/` 提交 `a292d5db`。[Build macOS Desktop (Job 143471808586 · Run 46883626275)](https://github.com/Pilipala9919/MarcoMovie/actions/runs/46883626275/job/143471808586) / [Public Guardrails (Job 143469117077)](https://github.com/Pilipala9919/MarcoMovie/actions/runs/46883626275/job/143469117077)（`2980` 追踪文件公开合规守卫通过、`10/10` macOS Runner 回归检查通过、全量 `1599` 项 Flutter 测试通过 / `15` 项非桌面跳过、`82/82` 项未修改 `.app` `Mpv.framework` 实测通过、`codesign --verify --deep --strict` 无 `get-task-allow`、Universal `arm64 + x86_64` 覆盖主程序 / `Mpv.framework` / `mdk.framework`（`0.40.1`） / `fvp.framework` 与 `Avcodec` `pgssub` 校验通过、`INTEL_LAUNCH_SMOKE=ALIVE_3S`、`CFBundleShortVersionString = 0.7.2` / `CFBundleVersion = 78`）。
- **公证与已知限制**：应用采用 ad-hoc 签名未做 Apple 公证，首次运行如遇系统拦截请右键点击应用选择“打开”或核对官方 `.sha256` 校验和。
