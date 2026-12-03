# Apple TV 片源与播放验收 · 2026-12-02

下表记录了每类片源实际运行到哪一步。所有 Apple 播放画面和 UI 截图均来自 Apple TV 4K（第 3 代）模拟器。Apple TV 真机实播为 **0 类**。

| 片源 | 执行位置与方式 | 已取得的证据 | 待验证 |
| --- | --- | --- | --- |
| CMS JSON | tvOS 本机解析 MacCMS | 自建 HTTP 站点提供影片目录、分集、两条 H.264 线路和海报，模拟器从首页打开详情、选择第 5 集并解码视频 | 第三方授权站与其媒体格式 |
| CMS XML | tvOS 本机 XML 解析 | 离线 XML 样本解析分类、影片与分集 | 线上 XML 站选集实播 |
| HTTP T4 | tvOS 直接调用站点 API | 本机 HTTP 服务验证 GET 和长参数 POST。协议夹具验证搜索、第 5 集、原始线路标识、剧集 ID 与播放请求头 | 外部 T4 服务器与它返回的媒体 |
| 直播 | tvOS 解析 M3U、TXT 及脚本直播目录 | M3U/TXT 分组与地址、脚本 `liveContent` 通过测试。模拟器验证直播目录切源，模拟播放引擎验证同频道第一条线路失败后换线 | 真实频道持续播放 |
| Emby | tvOS Swift 客户端登录并用 PlaybackInfo 选择播放资源 | 对真实 Emby 4.9.3.0 容器完成登录、搜索、选 S1E5、HTTP 200。Linux 上解码 48 帧，视频 SHA-256 与原片一致。[运行记录](emby.json) | Apple TV 直连服务及其他编码的转码 |
| Jellyfin | tvOS Swift 客户端登录并用 PlaybackInfo 选择播放资源 | 对真实 Jellyfin 10.11.8 容器完成同一流程，Linux 上解码 48 帧，视频 SHA-256 与原片一致。[运行记录](jellyfin.json) | Apple TV 直连服务及其他编码的转码 |
| 网盘 | tvOS 处理夸克、UC、百度、阿里的授权数据、分享及本机 Range/HLS 代理 | 四家的扫码状态机有测试，夸克有分享夹具，阿里有令牌与 HLS 请求头隔离测试。本机 HTTP 代理已验证 206/416、拖动和取消请求 | 各平台实际授权分享与实时登录播放 |
| JS / CatVod | tvOS QuickJS-NG | 自建 JS spider 和随包 CryptoJS 实际执行，覆盖搜索、详情与 player 回调 | 依赖第三方接口的具体脚本及媒体 |
| DRPY | tvOS QuickJS 与仓库 DRPY 运行时 | 核心测试用自建规则从目录、详情解析到播放地址。Apple 模拟器加载随包运行时并执行规则的首页分类 | 外部规则依赖及返回的媒体 |
| CatPaw | Apple TV 使用已配对 Android 上安装的同一 `catpaw://` 站点 | 模拟网关响应覆盖已安装站点的匹配与缺少匹配时的错误提示 | 用户授权的完整包、Node 服务启动与播放 |
| Guard | 已移植的提取器在 tvOS 执行，需要 Android 的 CSP 插件交给配对网关 | 共享路由用自建 DM84 样本验证，Swift 测试覆盖插件引用、能力识别和提取器边界 | 其他封装与实际播放地址 |
| Python | tvOS 在 QuickJS 上用随包 Skulpt 运行兼容脚本。支持回退的站点可转配对 Android | 打包 Python 样本的搜索、详情、第 5 集、player 和 `liveContent` 测试 | 具体 CPython 扩展、Android 环境和真实站点 |
| JAR / DEX | Android 蜘蛛网关执行 CSP 入口，Apple TV 使用搜索、详情与播放结果 | Android API 30 模拟器由生产网关实际加载自编 DEX/JAR，返回第 5 集 A、B 两条地址，核对两路媒体 | 手机或盒子原进程 ABI、同网配对联播 |
| Android `.so` / JNI | DEX 插件装载匹配 Android 进程 ABI 的库并调用 JNI | `x86_64` 网关真实执行原生方法，验证主机在每条线路解码 12 个不同视频帧。tvOS AVPlayer 重放该网关的动作响应和原片，两线各输出 3 个不同视频帧 | `armeabi-v7a`、`arm64-v8a` 样本已编译，两种 ARM 真机和 Apple TV 同网联播待验 |

## 构建与遥控器结果

Release IPA 为 0.1.4（5），最低支持 tvOS 16。66 项 Swift 核心测试、9 项工程测试通过。tvOS 26.2 模拟器运行 76 项测试，75 项通过，常规作业跳过的 JNI 录制项已在专用作业通过。遥控器实际发出方向、确认和返回按键，第 5 集主线播放失败后原地重试，切到备用线后的画面时钟保留进度，连续返回后焦点依次落在备用线第 5 集和原首页卡片。另有重复确认只打开一次的模拟器回归。[构建、远程按键与截图记录](https://github.com/Pilipala9919/MarcoMovie/actions/runs/46883326797)

## 截图与复核

[首页 · 推荐、继续观看与分类片墙](home.png) · [详情 · 第 5 集获得焦点](detail.png)

两张 1920 × 1080 截图都来自模拟器测试，使用同一部自制测试片《星际漫游记》。首页与详情复用该片的无字横版剧照和透明片名。应用自己的深浅色横标及透明金属 M 来自仓库品牌包。图片缓存和片名回退另有快速切换影片的回归测试。[截图原始构建](https://github.com/Pilipala9919/MarcoMovie/actions/runs/46883326797) · [图片复用测试](../../tvos/Tests/MarcoMovieTVSimulatorTests/MovieArtworkImageTests.swift)

全局搜索的回归样本包含 37 个站点，其中 35 个可搜索。默认搜索返回全部 35 个站点，包括末站。遥控器测试用两个颜色可区分且带画面时钟的 H.264 文件，逐次核对第 5 集请求、换线后的画面时间，以及返回详情和首页时的焦点。[搜索与片源测试](../../tvos/Tests/MarcoTVCoreTests/PlaybackAndMediaEntryTests.swift) · [遥控器端到端测试](../../tvos/Tests/MarcoMovieTVRemoteTests/RemotePlaybackTests.swift)

JNI 验证分两段执行。Android 网关运行在 Linux 作业的 Android 模拟器上。后续 macOS 作业核对媒体哈希，在 tvOS 模拟器中用生产 Swift 客户端重放同一份网关响应，并从 `AVPlayerItemVideoOutput` 读取像素与视频时间。两段在不同运行器上完成。[Android 网关与解码记录](https://github.com/Pilipala9919/MarcoMovie/actions/runs/46880536696/job/143458072538) · [tvOS AVPlayer 出画记录](https://github.com/Pilipala9919/MarcoMovie/actions/runs/46880536696/job/143461095420) · [复跑说明](../../tvos/Tests/JNIGatewayFixture/README.md)
