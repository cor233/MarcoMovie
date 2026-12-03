# HarmonyOS NEXT 片源验证表

本次在 Linux Flutter 测试宿主执行了下表的测试。JS、内嵌 DRPY 和 Python 兼容层使用仓库 QuickJS-NG 的 Linux 构建。测试里的「播放地址」是从选定剧集解析出的结果。所有行的鸿蒙真机首帧均待验证。

| 片源 | 执行位置 | 本次证据 | 尚待实播的部分 |
| --- | --- | --- | --- |
| CMS JSON | 鸿蒙 Dart CMS | `cms_parser_test` 解析站点、分页、详情、线路及多集，`source_playback_test` 验证播放变体与请求头 | 授权 JSON 源及媒体解码 |
| CMS XML | 鸿蒙 Dart CMS | `cms_parser_test` 对 type 0 XML 解析分类、列表、线路并校验直链 | 授权 XML 源及媒体解码 |
| HTTP T4 | 鸿蒙 Dart HTTP 客户端 | `http_t4_test` 覆盖搜索、详情、不透明集 ID、播放、鉴权和大参数 POST | 真实上游响应和首帧 |
| 直播 | 鸿蒙解析 M3U、TXT、JSON，受支持的脚本直播在本机执行 | `live_catalog_test` 验证目录、重定向、请求头、播放 URL 和脚本代理。`harmony_gateway_source_test` 使用本机 JS 扩展执行 liveContent 并从其代理读回数据 | 真实直播流、换台首帧。Android 网关 v1 没有独立的 liveContent 调用 |
| Emby | 鸿蒙 Emby 客户端 | `emby_test` 通过回环 HTTP 测试服务执行登录、媒体库、系列、选集和鉴权取流 | 私有库账号和可解码剧集 |
| Jellyfin | 鸿蒙 Jellyfin 客户端 | `ios_077_connectors_and_netdisk_test` 的 Jellyfin 用例走共享客户端，重启后重开媒体库，从测试服务读回预期流内容 | 私有库、真实转码或直播放流 |
| 网盘 | 鸿蒙已实现的夸克、UC、百度、阿里网盘客户端 | `cloud_share_test`、`ali_share_test`、`quark_drive_test` 和四网盘测试覆盖目录、文件选择、解析、质量选项、会话过期及账号隔离 | 各提供商授权账号或分享、可播文件及临时 URL |
| JS | 鸿蒙 QuickJS | `js_full_spider_test`、`remote_script_endpoint_test` 执行脚本，覆盖接口分发及无后缀入口 | HAP 内 QuickJS 加载、具体订阅和媒体首帧 |
| DRPY | 鸿蒙内嵌 DRPY2 / QuickJS | `drpy_source_test` 验证声明式规则、搜索、详情、播放。`catpaw_embedded_engine_test` 在 OHOS 运行时分支执行规则、代理、跨模块引用与加解密 | HAP 内规则与目标站点实播 |
| CatPaw | 内嵌 DRPY 留在鸿蒙。完整 Node 服务使用已配对 Android 上**已启用**的同一包，或用户显式匹配的本地扩展 | `harmony_gateway_source_test` 用网关协议样本搜索、选第二集、保留原 flag/id 并取得直链，覆盖缺包提示和不可达地址过滤。`catpaw_embedded_engine_test` 检查内嵌路由与服务包导入提示 | 完整服务包须先在 Android 安装，鸿蒙需导入解析后含同一 `catpaw://<包哈希>/api/…` 的站点配置。v1 无远程安装、枚举服务包和通用 Node 私有代理转发接口，只有 Android 可达的 loopback 播放 URL 仍受限 |
| Guard | 已登记的 Guard 适配器在鸿蒙提取、校验并执行。其余符合条件的 CSP 入口可使用扩展或 Android 网关 | `guard_source_test` 覆盖入口、摘要、缓存归属及失败处理。`catpaw_embedded_engine_test` 将合成的无效 DEX 送入鸿蒙分支的提取器，验证其明确拒绝 | 授权且版本匹配的真实插件、原线路和首帧 |
| Python | 鸿蒙使用现有 QuickJS Python 兼容运行时 | `python_host_compat_test` 用本地 HTTP 服务覆盖二进制与 URL 编解码、播放及异常。`remote_script_endpoint_test` 覆盖无后缀 Python | 具体脚本依赖与首帧。仅能在完整 CPython 或第三方原生模块运行的包另需适配 |
| JAR / DEX | 本地适配器优先，其次用户安装的扩展。其余有 `csp_` 入口的插件交由用户 Android 网关 | `spider_extensions_test` 覆盖扩展优先级及搜索、详情、选集、play。`harmony_gateway_source_test` 验证所选入口、继承的 JAR、结构化及相对扩展参数，拒绝将裸二进制 URL 当脚本读取 | Android 真实 DexClassLoader 加载、对应影片和首帧。仅给二进制链接时须补充实际入口类 |
| Android .so / JNI | 相应 ABI 的 Android 进程加载插件，鸿蒙选择剧集并播放结果 | 网关协议测试通过。QEMU 中的 ARMv7 OpenJDK 17 与 AArch64 OpenJDK 21 实际加载样本 JAR 中原始 JNI 库，分别返回对应 ABI，完成搜索、两集详情及播放解析。主机 FFmpeg 从 4 个 HTTP 地址解出首帧，同集哈希一致、异集不同。此次使用 ARM glibc 的 Bionic 析构符号兼容层。[主机记录](../scripts/fixtures/harmony_gateway_jni/host-verification.json) | 32 位盒子或 64 位手机实际 JNI 返回值、网关请求与鸿蒙原生解码首帧须对应同一集。[双 ABI 样本](../scripts/fixtures/harmony_gateway_jni/README.md) |

## 复测

Flutter 3.38.9 宿主在 `flutter/` 下运行以下 19 个测试文件，共 190 项通过。测试数据使用回环服务、仓库样本和 HTTP 协议替身。Linux 需把从 `packages/quickjs_engine/native` 构建的 `libquickjs_c_bridge_plugin.so` 的目录加入 `LD_LIBRARY_PATH`。部分用例会运行本机 Node。

```sh
flutter test --no-pub -j 3 \
  test/harmony_gateway_source_test.dart test/cms_parser_test.dart \
  test/http_t4_test.dart test/live_catalog_test.dart test/emby_test.dart \
  test/cloud_share_test.dart test/ali_share_test.dart test/quark_drive_test.dart \
  test/js_full_spider_test.dart test/drpy_source_test.dart \
  test/catpaw_embedded_engine_test.dart test/guard_source_test.dart \
  test/python_host_compat_test.dart test/spider_extensions_test.dart \
  test/ios_077_connectors_and_netdisk_test.dart test/remote_script_endpoint_test.dart \
  test/source_integrity_test.dart test/source_playback_test.dart test/plugin_reference_test.dart
```

在仓库根目录运行 `python -X utf8 -m unittest discover -s gateway -p 'test_*.py'`，参考网关的 Bearer 鉴权和 HTTP T4 转发 2 项通过。
