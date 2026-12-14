# Marco Movie iOS / iPadOS 0.8.12（构建号 119）

发布日期：2026-12-14。

## 主要优化与修复

- **播放拉起 HUD 零掉帧优化**：
  - 消除底栏玻璃容器（`bottomBarSurface`）内部 12+ 个工具栏按钮的嵌套 `UIGlassEffect` 叠层，改为轻量半透明胶囊，仅保留独立悬浮按钮的 Liquid Glass 效果。
  - 将 `isHudVisible` / `isScreenLocked` 从舞台布局签名中剥离，彻底消除拉起或隐藏 HUD 时约 40 个 Auto Layout 约束的反复拆装。
  - 关闭 `hudContainerView` 全屏离屏组透明度（`allowsGroupOpacity = false`），淡出结束后同步隐藏玻璃与悬浮控件暂停后台采样，改用 CoreGraphics 文字阴影并对进度条做可见性门控与差量刷新。
  - libmpv 渲染管线升级三缓冲 IOSurface 环（`kMpvRingSlots = 3`）与 `QOS_CLASS_USER_INTERACTIVE` 渲染队列，Metal 视图启用最新帧合并与周期性纹理缓存清理，并在 C++ 事件线程先限频/去重再派发主线程。
- **开启中文字幕卡顿根治**：
  - 默认设置 `sub-fonts-dir=""`、`osd-fonts-dir=""`、`sub-font-provider="none"`、`embeddedfonts="no"` 与 `sub-visibility="no"`，彻底消除 libass 扫描系统 `/System/Library/Fonts/LanguageSupport` 多语种 `.ttc` 字体与隐形 CJK 字形光栅化阻塞；按轨道类型自动切换，仅 PGS / DVD / DVB / VOBSUB 等图形位图字幕启用 `sub-visibility="yes"`，所有文本字幕继续通过 `sub-text` 由 UIKit 原生高速渲染。
  - 预编译 `SubtitleDocumentCodec.stripMarkup` 正则并加入纯文本快路径；移除 `ensureSubtitleOverlayVisible()` 内每 80ms 触发的根视图 `layoutIfNeeded()`，增加 cue 级去重缓存，且已解析外挂文本字幕不再重复喂给 libass。
- **二级分类支持（#279）**：
  - 增强 `CmsParser` 对 JSON `type_pid` / `pid` / 嵌套子类、XML `<ty id="..." pid="...">` 及多格式 `filters`/`filter` 的解析，新增 `CatalogCategoryHierarchy`。
  - 首页大分类下方新增内联二级分类 / 主子筛选条，支持 `大分类 · 二级分类` 标题联动与切换大分类时清理旧筛选条件；筛选弹窗新增「二级分类」维度标签。
- **iOS 手机端返回手势修复（#70）**：
  - 统一 `MarcoInteractivePopCoordinator` 并在 `didShow` 持续维护；将左缘优先区扩至 44pt 并修复触摸尚未绑定时 `shouldBeRequiredToFailBy` 导致的 `UIScrollView`/横向轮播抢手势问题。
  - 修复隐藏导航栏的详情页与半屏页在默认系统代理下的手势拦截以及左缘控件吞触摸问题。

## 下载

- iOS 15.0 及以上（含 iPhone Duo / iPad）选择 `MarcoMovie-0.8.12-ios-iphone-ipad-unsigned.ipa`。
- iOS 14 选择 `MarcoMovie-0.8.12-ios14-unsigned.ipa`。

## 验证范围

构建提交为 [d8edd796](https://github.com/Pilipala9919/MarcoMovie/commit/d8edd79632a7cd333d7be325dc705e37ef1304ad)。离线守卫与 37 项 Python 回归测试、全部 `MarcoIOSCore` Swift 单元测试、iPhone / iPad 竖屏 / iPad 横屏模拟器 QA、Xcode 27 Duo 姿态与旋转测试以及主包 / iOS 26 / iOS 14 兼容包 Mach-O 验包均已通过。[CI 记录](https://github.com/Pilipala9919/MarcoMovie/actions/runs/49238604445)

## 安装包 SHA-256

| 文件 | SHA-256 |
|---|---|
| `MarcoMovie-0.8.12-ios-iphone-ipad-unsigned.ipa` | `335c8e1488ae74db370dd885b7fe8f31b469fc22705f78d65c921c59625f528e` |
| `MarcoMovie-0.8.12-ios-unsigned.ipa` | `335c8e1488ae74db370dd885b7fe8f31b469fc22705f78d65c921c59625f528e` |
| `MarcoMovie-0.8.12-ios14-unsigned.ipa` | `7fed4e67a287766d8e55fa79433ba2517f2c3ddb7d413c826cdc1b835b795697` |
