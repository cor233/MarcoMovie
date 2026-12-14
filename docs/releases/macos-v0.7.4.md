# Marco Movie macOS 0.7.4

发布日期：2026-12-12。应用版本 `0.7.4`（构建号 `80`）；Apple Silicon（`arm64`）与 Intel（`x86_64`）通用纯原生桌面应用（`.app` ZIP，最低系统要求 macOS 14.0 Sonoma）。

## 本次更新

- **修复 MDK 播放关闭 / 错误页退出空指针闪退（#201 / #223 / #265 / #285）**：
  - 将 `MarcoMdkPlayerHandle.setRenderAPI` 改为非可选指针入参，彻底杜绝关闭播放器时向 `mdk.framework` 传递空指针触发 `EXC_BAD_ACCESS / SIGSEGV (0x0)`。
  - 将 `MarcoMdkEngine.shutdown()` 改为 `controlQueue` 异步有序销毁（先注销回调、停止播放、清理 `activeDrawable` 与 Surface 尺寸再调用 `mdkPlayerAPI_delete`），销毁期间通过 `MarcoMdkCallbackBox` 保活 Metal 与 `CALayer` 对象并在主线程安全回收，同时在 `load(...)` 增加过期句柄防护。
- **修复全屏切换 / 空间切换主线程 `CVDisplayLink` 死锁假死（#203 / #168）**：
  - 在 `MarcoLibmpvBridge.swift` 与 `TextureHW` 补丁模板中引入独立串行 `displayLinkQueue` 与弱引用托管盒，将所有 `CVDisplayLinkStart` / `CVDisplayLinkStop` / `CVDisplayLinkSetOutputCallback(nil)` 及显示切换调用移出主线程与 `CVDisplayLink` 回调线程。
  - 增加同屏切换去重、防停帧漏唤醒校验，以及异步显示器变化通知（`marcoNotifyDisplayChanged`），避免全屏与双屏过渡期间界面卡死。
- **修复 Emby 4.10.1.0 登录返回 HTTP 400（#233）**：
  - `EmbyLibrary` 显式写入 `Content-Length`（避免 JSON POST 走分块传输）、规范 `Client="MarcoMovie"` 并附带 `X-Emby-*` 元数据请求头；遇 HTTP 400 时自动识别 HTTP→HTTPS 端口误配，并支持省略 `Authorization` 改走 `X-Emby-*` 查询参数重试与返回脱敏错误详情。
  - 修复 macOS 原生 Emby 连接弹窗默认勾选 HTTPS 却预填 `8096` HTTP 端口的问题，端口默认留空并按协议显示 `443` / `8096` 占位提示。
- **修复同订阅在安卓可导、macOS 报 HTTP 404（#225）**：
  - `CmsClient.fetchRawConfig` 对齐安卓端 4 组 UA 回退、遇 403/404/406/HTML 时自动去掉 `Accept: application/json` 重试、放宽重定向次数至 8 并修剪 `Location` 空白，在非回环域名失败时兜底 DoH-only 直连（`CmsDohResolver.connectViaDohOnly`）。
  - `CmsParser.extractAndNormalizeUrl` 与 `splitBatchSubscriptionUrls` 加固零宽字符、尾部中英文标点、百分号编码 IDN 域名及含 `|` / 逗号的单条 URL 解析。
- **修复网盘扫码与网页登录误报「登录成功」（#213）**：
  - `NetdiskService.resetDriveSession` 在重拉二维码与清除凭证时清理残留会话；`macos_headless_core` 严格校验非空凭证且落地已登录态才确认成功。
  - `MarcoNetdiskCenterSheet` 增加 `qrGeneration` 防过期轮询回写并移除空凭证误判成功分支；UC 网盘网页登录 `evaluateUcCookies` 对齐夸克策略，要求同时具备 `__pus` 与 `__puus` 才判定登录完成。
- **新增订阅编辑（名称与在线地址）与多选批量删除（#270 / #198）**：
  - 新增 `StorageService.updateSubscriptionEntry` 与 `deleteSubscriptions`（同步处理 WebDAV 墓碑与缓存清理），并在订阅管理与偏好设置片源页新增编辑弹窗（在线地址拉取失败保留原配置不破坏）以及多选/全选/确认批量删除。
- **明确最低系统要求说明（#281）**：
  - 在 `README.md` 明确标注 macOS 原生桌面端最低支持 macOS 14.0（Sonoma），不支持 macOS 13 及更早系统。

## 包信息与构建记录

- **macOS 桌面应用包**：`MarcoMovie-0.7.4-macos-desktop.zip`（`147007538` B，兼容别名 `MarcoMovie-0.7.4-macos.zip`），SHA-256：`afc58cc70682c69e94160c391ba32b79ec4e5425a2fd05217dd8ace7ffbb4f1c`。
- **对应源码包**：`MarcoMovie-macos-v0.7.4-source.zip`（精确体积与 SHA-256 见对应 GitHub Release 发布页）。
- **构建提交与 CI 记录**：精确构建 `macos/` 提交 `a877a055`（对应 `macos/` 代码提交 `3b1bb9c9`，合并后 `macos/` 零差异）。[Build macOS Desktop (Job 150614165951 · Run 48968514030)](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48968514030/job/150614165951) / [Public Guardrails (Job 150613726974)](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48968514030/job/150613726974)（`3501` 追踪文件公开合规守卫通过、`14/14` macOS Runner 回归检查通过、全量 `1607` 项 Flutter 测试通过 / `15` 项非桌面跳过、`82/82` 项未修改 `.app` `Mpv.framework` 实测通过、`UNMODIFIED_MPV_SUBTITLE_LIFT=PASS`、`UNMODIFIED_MPV_CONTAINER_TAG_S02E10=PASS`、`LEGACY_RUNNER_DOUBLE_UPGRADE_SWIFTC=PASS`、`UNMODIFIED_APP_INTEGRITY=PASS`、`codesign --verify --deep --strict` 无 `get-task-allow`、Universal `arm64 + x86_64` 覆盖主程序 / `FlutterMacOS` / `App` / `Mpv.framework` / `node` 且内嵌 `mdk.framework`（`0.40.1`） / `fvp.framework` / `Avcodec.framework` 签名校验通过、`INTEL_LAUNCH_SMOKE=ALIVE_3S`、`CFBundleShortVersionString = 0.7.4` / `CFBundleVersion = 80`）。
- **公证与已知限制**：应用采用 ad-hoc 签名未做 Apple 公证，首次运行如遇系统拦截请右键点击应用选择“打开”或核对官方 `.sha256` 校验和。
