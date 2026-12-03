# Marco Movie Android Lite 0.5.12

发布日期：2026-12-03。应用版本 `0.5.12`（版本代码 `62`）；专为 Android 4.0+（API 14+）老旧电视、机顶盒与老手机打造的超轻量单 DEX 独立版本（包名 `com.pilipala.marcomovie.lite`，可与正式版共存）。

## 更新内容

- **多协议全类型片源兼容引擎重构（解决旧版多数社区源无法解析与播放）**：
  - 新增统一片源调度层 `LiteSourceEngine`，完整打通 **CSP（`type=3` / `csp_`）多形态蜘蛛源**（`LiteCspEngine` + 18 项 API 14 安全宿主兼容层与 `LiteLocalProxy` 本地回环代理）、**T4 远端 JSON 网关源**（`LiteT4Engine`）、**声明式规则源**（`LiteDeclarativeEngine`，原生支持 AppV2 / XBPQ / XYQ / AList / WebDAV 挂载目录）及 **网页嗅探兜底引擎**（`LiteWebSniffer`）；
  - 加固 `LiteCatalog` 与 `LiteMediaProxy`：支持 PNG 伪装切片 `0x47` TS 同步字节剥离、短路由表、HEAD 探测修复、无扩展名/多 URI/BOM/Gzip M3U8 清单解析与跨域凭证剥离，显著提升各类社区源首帧起播成功率。
- **正式版核心观影特性全面下放（保持 API 14 单 DEX 轻量体积）**：
  - **双样式播放 HUD 与拟物矢量规格徽章**：新增 `LiteSpecBadgeView`（4K / HDR / 杜比视界 / 杜比全景声 / 声道 / 音轨规格）与双风格播放控制栏切换；
  - **透明沉浸式直播快捷频道栏与 EPG 节目单**：新增 `LiteLiveDrawer`（无方框透明悬浮频道抽屉，遥控器菜单键一键呼出）、`LiteLiveEpg`（频道名称下方实时展示近期节目单与台标），以及退回频道列表时焦点自动驻留上次播放频道；
  - **观影辅助与片源管理下放**：新增多订阅源与 AList / WebDAV 挂载管理界面、一键源连通性检测（`LiteSourceHealth`）、自动/定时/上限/手动缓存清理（`LiteCacheManager`）、剧集片头片尾跳过（`LiteSkipStore`）、倍速播放、外挂字幕解析（`LiteSubtitleEngine`）、弹幕叠加渲染（`LiteDanmakuView`）、播放失败智能切源恢复，以及升级版手机端扫码配置管理后台（`ConfigServer`）。

## 包信息与构建记录

- **安装包**：`MarcoMovie-0.5.12-android-lite.apk`（`1811616` B；兼容别名 `MarcoMovie-0.5.12-lite.apk`），包名 `com.pilipala.marcomovie.lite`，`compile_api: 14` / `min_api: 14`，`armeabi-v7a` 单 DEX（`14334/65536`，占比 `21.9%`）。
- **APK SHA-256**：`b4ee02d6a6d4aaa9753672ed5d0b5cfa43f7814ae66de0d243a4030f791d4a56`。
- **官方签名证书 SHA-256**：`2549f01e89c41201ea171847048228c6df79a7c57fff2ec9a439195c757a80de`（`v1/v2/v3` 签名，支持保留数据直接覆盖升级既有 Lite 版本）。
- **验证范围**：已通过 API 14 `bootclasspath` 与 `D8 --min-api 14` 单 DEX 编译、`298/298` 项 Lite JVM 回归、`8/8` 项 TLS 能力校验、`20/20` 项三端片源一致性测试、`2981` 文件公开合规守卫与 README 版本对齐校验，并完成小米电视 Android 9（`MiTV-ASTP0`）实机冷启动、片源加载、详情、双 HUD 播放、直播透明频道栏与返回聚焦零崩溃抽检；物理 Android 4.x 老旧电视/机顶盒硬解仍建议按设备实测反馈。
