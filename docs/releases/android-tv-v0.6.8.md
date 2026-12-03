# Marco Movie Android 电视 / 盒子 0.6.8

发布日期：2026-11-29。应用版本 `0.6.8`（版本代码 `105`）；最低 Android 6 / API 23（`armeabi-v7a`）。

## 本次更新

- **全界面统一弹簧平滑聚焦动效、聚焦音效与搜索引擎焦点/遮挡修复**：
  - 将 `TvFocusFrame` 与 `FocusMotion` 物理弹簧浮起/滑动焦点动效统一应用于首页、导航栏、设置页、历史记录及搜索键盘，消除移动生硬感并支持聚焦音效开关与调节（`TvFocusSound`）；
  - 取消搜索页输入按钮异常抖动，修复联想词展示区上方留白过大与收起再展开输入框后右侧线路名称卡片遮挡输入框的问题。
- **10 大网盘一级卡片配置中心、全源凭据同步与 1:1 正方形扫码弹窗**：
  - `AccountPanel` 统一并列展示夸克、UC、百度、阿里、115、光鸭（PikPak）、迅雷、天翼、移动、123 共 10 大网盘一级入口，下线并清理冗余「更多网盘」二级 picker 及旧版嵌套列表页；
  - 新增 `NetdiskCookieSync`，扫码登录后自动将网盘 Cookie/Token 同步写入当前全部有效订阅蜘蛛源并修复「光鸭」误识别；
  - 将 `NetdiskQrBubble` 与 `PluginDialogStyler` 扫码弹窗收紧为四边等距极简 1:1 正方形二维码卡片。
- **彻底消除浅色海报背景菱形纹与封面沉浸式海报平滑切换**：
  - `ImmersivePoster`（`decodeHeroPreviewBytes` / `decodeWideBytes` / `decodePortraitHdBytes`）全面改用 32 位 `Bitmap.Config.ARGB_8888` 并移除 `composeFeatheredHeroBitmap` 与 `HomeAmbient`（`320×180`）中的 `Paint.DITHER_FLAG`，在 `MainActivity.onCreate` 声明 `PixelFormat.RGBA_8888`；新增高调浅色海报亮度感知压暗（`estimateHeroHighKeyFactor`）与氛围光亮区收敛，消除高明度海报上的 Bayer/FRC 菱形网格伪影；
  - `HomeScreen` 新增 `HeroCoverImageView` 与 `HeroCrossfadeDrawable`（基于 `PorterDuff.Mode.ADD` 线性恒等式实现 280ms 零闪暗交叉过渡），同步移除竖版缓存直接填充宽框的逻辑并对左右邻卡预热 `HERO_FEATHERED_CACHE`。
- **首页「未完待续」双卡直达续播与全站专题/片库直达详情页**：
  - 在「近期热剧」左侧并排新增 **「未完待续」** 专题，展示最近最多 2 条观看记录与进度条，点击经由 `CatalogScreen.resumeHistoryPlaybackDirect` 直达对应集数与断点全屏续播（并保护 `miniMode` 与播放器返回栈回到首页原卡位）；
  - `MainActivity.openListing` 与 `TvDetailHost` 统一拦截 `msearch:` 及纯推荐源卡片，首页专题栏与片库剧集点击及第 3 阶段扩展跨源自动匹配均直接在 `TvV17DetailScreen` 内完成，不再跳入全局搜索页。

## 安装与校验

- **正式包名**：`com.pilipala.marcomovie`（TV edition，`minSdk 23` / `targetSdk 28`；同字节兼容别名 `MarcoMovie-0.6.8-preview.apk`）。
- **TV APK SHA-256**：`MarcoMovie-0.6.8-android-tv.apk`（`56968842` B）— `4c9bd7ab86fe8944211afa939560a3c347a092363da2a3d82a8bef5304b126dd`。
- **APK v4 签名文件**：`MarcoMovie-0.6.8-android-tv.apk.idsig`（`452006` B）— `600461d02cddd440f0f854ba91eff198f6941eb3b625cbcaa334acfc5cf9cf82`。
- **对应源码包 SHA-256**：`MarcoMovie-android-tv-v0.6.8-source.zip`（`23529230` B）— `e95d8574661f468d0d45b18c8ed2f4d201d30ae2e4399aaa67b54175d02ceaaf`。
- **官方签名证书 SHA-256**：`2549f01e89c41201ea171847048228c6df79a7c57fff2ec9a439195c757a80de`。
- **精确构建提交与校验**：APK 构建提交 `ea933fd9a7a635d7653cf49b2902e7fa2249a61a`（`git_dirty: false`，`armeabi-v7a` 与 CPython `3.11.17-0` `stamp=a7d52d5cf0ccc598`），源码归档基于测试夹具脱敏提交 `4733956c0683ffd2b1f35a888895de7823aad13b`，并已同步至镜像站 `Pilipala9919/mtv`（Run [46222211697](https://github.com/Pilipala9919/mtv/actions/runs/46222211697)）。已通过 `check_public_content.py`（`2910` 文件）、`format_java --check`（`654` 文件）、`sync_readme_versions --check`、`test_readme_sync.py`、`test_drpy_assets.py`、`update_drpy_assets.py --check`、`test_lite_conformance.py`（`20/20`）、`run_api23_callback_checks.py`（`967` 应用类）、`run_tv_apple_overhaul_checks.py`（`58` 项）、`run_tv_ux_optimization_checks.py`（`496` 项）、`run_tv_061_feedback_checks.py`、`run_tv_063_optimization_checks.py`、`run_tv_063_batch2_checks.py`、`run_tv_063_batch3_checks.py`、`run_hq_upgrade_checks.py`（`65` 项）、`run_local_proxy_checks.py`（`42` 项）、`run_cloud_sync_checks.py`、`run_decoder_checks.py`、`run_global_search_checks.py`（`35` 项）、`run_compat_checks.py`、`run_update_checks.py`、`run_review_fix_checks.py`（`59` 项）、`run_cast_search_picker_checks.py`（`44` 项）、`run_checks.py`、`run_conformance_checks.py`（`20/20`）与 `run_guard_checks.py`（`170` 项），并在实体小米电视 Android 9（`MiTV-ASTP0`）完成 `0.6.7 -> 0.6.8` 保留数据无损覆盖升级与冷启动零崩溃验证（`logcat` 零异常）；其余品牌电视与长片全流程交互抽检待后续扩展覆盖。
