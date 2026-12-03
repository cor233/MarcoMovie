# Marco Movie for Apple TV (tvOS 16.0+)

Native SwiftUI + AVKit + QuickJS-NG living-room application for Apple TV (`tvOS 16.0+`), sharing the canonical CMS, Live TV, Backup (`marco-movie-backup`), WebDAV Cloud Sync v2, and LAN Peer Configuration contracts with Android, iOS, macOS, and Windows.

## Architecture Overview

- **`CQuickJS` (`Sources/CQuickJS/`)**: SwiftPM / Xcode C11 target compiling the shared QuickJS-NG `0.14.0` engine (`quickjs.c`, `libregexp.c`, `libunicode.c`, `dtoa.c`) synced by `prepare_tvos.py`.
- **`MarcoTVCore` (`Sources/MarcoTVCore/`)**: Cross-compiles cleanly on both **macOS 13+** (for `swift test` CI) and **tvOS 16.0+**:
  - `Parser/`: Full 20-case conformance decoder (`ConfigDecoder` + `CmsParser` + `LiveCatalogParser`) supporting UTF-8 BOM, UTF-16LE/BE, GZIP, JPEG/PNG `**` steganography, `2423...2324` even-byte-aligned AES-128-CBC hex configs, Base64, JSON comment/trailing-comma stripping, MacCMS JSON & XML, `vod_play_list`, header priority merging, and M3U/TXT live catalogues.
  - `Network/`: `CmsClient` (concurrent `withTaskGroup` multi-site search, multi-depot switching), `LocalHeaderProxyServer` (`NWListener` on `127.0.0.1` port `0` rewriting HLS `.m3u8` variant/segment/`#EXT-X-KEY` URLs), `NetdiskService` (native TV QR login for `我的夸父` Quark, `我的优汐` UC, `我的嘟嘟` Baidu, and `我的阿狸` AliyunDrive), `NetdiskShareResolver` (4K HDR / 1080P share link & variant resolution), and `NetdiskRangeProxyServer` (6-worker parallel sliding Range proxy bounded at `24 MiB` RAM with instant seek preemption and `NetdiskHeaderPolicy` cross-domain CDN credential stripping).
  - `JavaScript/`: `QuickJSBridge` (memory-capped, wall-clock interrupt-guarded QuickJS runtime + bridged HTTP `req()`) and `JsSourceHost` (CatVod / TVBox Type-3 JS spider runner).
  - `Storage/`: tvOS-compliant dual-layer self-healing persistence (`TvStorageManager` combining `Security` Keychain Netdisk/WebDAV secrets + DEFLATE-compressed Keychain Anchor with `Library/Caches/MarcoMovie/` working JSON files, never exporting Netdisk credentials in backups), `WebDavSyncService` (`jianguoyun.com` auto-path normalization, recursive `MKCOL`, `ETag` `If-Match`, 3-way timestamp + tombstone merge), and `LanConfigServer` (QR-driven mobile web push console + `/api/netdisk` credential push + peer sync).
- **`MarcoMovieTV` (`Sources/MarcoMovieTV/`)**: 10-foot Apple TV Focus Engine UI (`发现`, `直播`, `搜索`, `片库`, `设置`), `NetdiskAccountSheetView` (4-drive QR auto-polling authorization & quality/kernel picker), remote-friendly on-screen grid keyboard, 50-episode paged detail view with `4K 云盘` line badges, and `PlayerEngineProtocol` + `AVPlayerViewController` player with audio/subtitle track selection and active kernel/resolution HUD.

## Apple TV 片源与播放

在「设置 → 订阅与片源」导入自己的订阅。CMS JSON/XML、HTTP T4、M3U/TXT、QuickJS、DRPY、部分 Guard 和兼容 Skulpt 的 Python 片源在 Apple TV 上解析。全局搜索遍历所有已启用且允许搜索的公开站点，最多同时请求六个。Emby/Jellyfin 在同一设置页登录，填写服务器完整地址（包括反向代理的路径前缀）。账户令牌保存在本机钥匙串。

Android 手机或盒子可提供 JAR/DEX 和 JNI 插件运行环境。在 Android 版 Marco Movie 打开「局域网蜘蛛网关」，在 Apple TV 输入设备显示的服务地址和令牌，选择「验证并配对」。导入含 CSP 入口和插件声明的订阅后，即可从 Apple TV 搜索和选集。CatPaw 需要先在 Android 设备安装同一包，再导入其生成的站点。JNI 插件的 ABI 必须与 Android 应用进程匹配，视频地址也须能从 Apple TV 访问。

发现页从屏幕顶端展示同片的高清无字剧照，原色透明片名位于左下。播放键获得焦点时，左右切换推荐，下键进入片单，上键到达导航。换源在导航右侧。也可在设置中填写自己的 TMDB 凭据查找缺失图片。无合适艺术字时直接显示影片标题。在详情选择集数开始播放，两条线路时，播放器会直接显示「切换至」及目标线路名称。更多线路可从「切换线路」中选择。切换后保留匹配集数的播放位置。

## Build & Verification Commands

### 1. Prepare Vendor Sources, Layered Icons & Xcode Project

```bash
python3 tvos/prepare_tvos.py
python3 -m unittest discover -s tvos -p "test_*.py"
```

### 2. Run Core Conformance & Unit Tests (`swift test` on macOS)

```bash
cd tvos
swift test
```

### 3. Build Apple TV Application (`MarcoMovieTV.app`)

```bash
python3 tvos/prepare_tvos.py
xcodebuild \
  -project tvos/RunnerProject/MarcoMovieTV.xcodeproj \
  -scheme MarcoMovieTV \
  -sdk appletvos \
  -configuration Release \
  CODE_SIGNING_ALLOWED=NO
```

### 4. Normalize `tvOS 16.0` Deployment Target, Ad-Hoc Sign & Pack `.ipa`

```bash
python3 tvos/patch_tvos_ipa.py \
  path/to/MarcoMovieTV.app \
  --ipa MarcoMovieTV-tvOS16.ipa
```

### 5. Run the Apple TV simulator remote and screenshot tests on macOS

```bash
python3 tvos/run_tvos_simulator_verify.py --output-dir tvos/sim-evidence
```

With FFmpeg installed, `python3 tvos/record_discover_showcase.py --output-dir tvos/discover-evidence` captures a 1920×1080 PNG and a continuous Siri Remote recording on the simulator. The two licensed film fixtures and their [attribution](Tests/DiscoverShowcaseAssets/README.md) belong to the UI-test target.

The playback regression generates its two timed H.264 fixtures locally. The report and screenshots are under `tvos/sim-evidence/`. The hosted Apple TV workflow publishes them alongside the unsigned IPA.

[Apple TV 逐类片源验收、遥控器结果及首页与详情截图](../docs/appletv-acceptance-20261202/README.md)
