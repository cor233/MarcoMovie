# Marco Movie iOS / iPadOS 0.8.7 (build 114)

> 仅包含 `iOS / iPadOS` 独立原生版本变更；Android 手机、Android 电视、Android Lite、Windows、macOS、Apple TV 与 HarmonyOS NEXT 保持各自独立发布节奏。

发布日期：2026-12-07。应用版本 `0.8.7`（构建号 `114`），保持原包名 `com.pilipala.marcoMovie` 不变（支持老版本覆盖升级并完整保留本地配置与收藏），同时产出 **Xcode 26 主包（iOS 15.0+ / iOS 26 Liquid Glass SDK）** 与 **Xcode 16 兼容包（iOS 14.0+）**，并原生支持在 **Apple Silicon（M 系列）Mac** 上直接安装与窗口化运行。

## 本版更新内容

1. **iPhone Duo 全姿态与空间视觉深度打磨（合盖外屏 / 展开内屏 / 折叠横竖屏全覆盖）**
   - 彻底分离侧栏纵向遮挡与顶栏水平避让，消除设置 / 直播 / 片库 / 搜索等二级页顶部大块空洞，顶栏右侧紧贴摄像头动态环绕避让状态栏与灵动岛；直播页无频道时自动隐藏空分组栏。
   - 优化折叠态竖屏与展开态横屏的首页与详情页 Hero 下移排版，首屏次级专题自然收口以突出大海报与透明艺术字可读性；修复精选专题全画幅居中与 3D 舞台防裁切，补齐详情页折叠横置左轨避让与左小窗+右选集双栏布局。
   - 重塑搜索页折叠态横置（摄像头右上角时搜索框靠左对齐、剧集卡片双列展示）与折叠竖屏 / 展开横屏的对称边距（线路来源与剧集卡片左右边距对齐），并修复直板 iPhone 中等弹窗误触发折叠态会话锁死的问题。
   - 统一折叠态竖屏与展开态横屏全屏播放器 HUD 排布，收齐折叠态横屏底部工具栏左右对称边距与角落按钮对齐（支持右下角/左上角摄像头姿态自适应避让与对称合并）。
2. **全系 iPhone / iPad 播放页透明剧名艺术字叠层与杜比视界 / HDR10 升级**
   - 播放页新增透明剧名艺术字（ClearLogo）叠层：支持左上角 / 左下角 / 右下角三档位置、常显 / 渐隐 / 不显三档模式、无极大小滑轨与手动位置微调，固定锚点不随 HUD 跳动且触控完全穿透，播放器菜单与「播放设置」双向实时联动。
   - 升级杜比视界 RPU EDR 与 HDR10 动态色调映射渲染、完整字幕渲染与多轨切换，修复本地回环代理 `ECONNRESET`、后台切网自愈及 VPN 切换偶发崩溃。
3. **官方高清海报纯净度、卡片出图回流与直板 iPhone / Duo 拉图一致化**
   - 打通高清关键图缓存向首页 / 搜索 / 片库卡片的同步镜像与自动回流刷新，扩充多级官方竖版海报补全链并加入并发节流与官方封面优先机制；升级剧名净洗与百科影视义项校验，拦截非影视词条、路透图及企业商标干扰。
   - 修复部分老版本覆盖升级后的旧版空结果缓存与刷新门禁：升级自动迁移旧版磁盘/内存缓存，首页与详情页下拉刷新可强制突破负缓存重新拉取，确保直板 iPhone 与折叠设备同网络下拉图速率与命中率一致。
   - 首页关闭冗余滚动条与双重内缩，过滤非目录条目的脏备注标签，优化精选专题与片库浏览流畅度。
4. **AI 观影实验室双子页架构与三大实战工具（本地自配密钥 / 隐私熔断保护）**
   - 将 AI 观影实验室拆分为门户与「AI 模型与账号配置」「AI 智能功能中心」两大独立子页，并在播放器 AI 悬浮菜单提供快捷入口；保留口令门槛、用户自配 API / OAuth 凭证与隐私空间熔断机制。
   - 新增 **AI 智能寻弹幕**（剧名与集数归一、多源检索挂载）、**AI 智能寻字幕与双语精译**（公开字幕拉取、自动解包转码与直挂）及 **AI 多格式片源工坊**（支持 `.zip`/`.py`/`.js`/`.json`/`.txt`/`.m3u`/`.md` 上传提炼、6 路并发测速优选并一键合成导入自有配置）。
5. **网盘、片源与脚本运行时兼容性持续加固**
   - 补齐 UC 双端扫码与夸克 / 百度网盘鉴权同步、CatPaw `.js.md5` / `index.config.js` 全链路解析、`catpaw://` 协议保留及已挂载媒体库快捷切换开关。

## 云端双包构建与自动化验证

- GitHub Actions `iOS & iPadOS Native Verify, Simulator QA & Dual-Toolchain IPA`（[`47824415315`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47824415315) · 精确 `ios/` 构建提交 [`333ecb37`](https://github.com/Pilipala9919/MarcoMovie/commit/333ecb37d0dc9c6d7e10b8b933dd434451fd6aaf)，`main` 合并后 `ios/` 目录与该提交字节一致）：
  - **Offline Guardrails, README Sync & iOS Python Tests**（[`146646893281`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47824415315/job/146646893281)）：公开合规守卫、README 版本同步校验及全部 iOS Python 工程与契约测试通过。
  - **iOS & iPadOS Simulator QA**（[`146646892895`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47824415315/job/146646892895)）：`MarcoIOSCore` 全量 `swift test`（含 V26 / V26.1 / V26.2 专项单测）与多形态模拟器（iPhone / iPad 横竖屏与 iPhone Duo）全场景回归及高清截图验收全部通过。
  - **Build iOS & iPadOS Native IPA（Xcode 26 / iOS 15.0+ & Liquid Glass SDK）**（[`146646893476`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47824415315/job/146646893476)）：通过 `swift test`、Mach-O / `Info.plist` / Mac 兼容验收与 `codesign --verify --deep --strict`。
  - **Build iOS 14.0+ Native Compat IPA（Xcode 16 / iOS 14.0+ Universal）**（[`146646893500`](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47824415315/job/146646893500)）：通过 Mach-O / `Info.plist` / Mac 兼容验收与 `codesign --verify --deep --strict`。
- **已知边界**：安装包为未签名/临时签名 `.ipa`，需通过巨魔（TrollStore）、AltStore、Sideloadly、LiveContainer、PlayCover 或自签工具安装；真机物理 iPhone / iPad、折叠形态真机及多型号 Apple Silicon Mac 的长时播放与第三方在线服务联调以实机反馈为准。

## Apple Silicon Mac 安装指引

在配备 M1/M2/M3/M4 芯片的 Mac 上可直接安装本版 `.ipa`：
1. **Sideloadly**（推荐，免费 Apple ID 即可）：选择目标设备为本机 Mac，拖入 `MarcoMovie-0.8.7-ios-iphone-ipad-unsigned.ipa` 即可签名安装。
2. **PlayCover**：直接拖入未签名 `.ipa` 即可运行（已内置钥匙串本地加密保险库降级）。

## 资产校验清单（SHA-256）

| 文件 | 大小 (Bytes) | SHA-256 |
|---|---:|---|
| `MarcoMovie-0.8.7-ios-iphone-ipad-unsigned.ipa` | 62440587 | `0c74dcf81f52cc56908c97ff2d3e62aef0f09f717c70e27f3a28787b5d05069c` |
| `MarcoMovie-0.8.7-ios-iphone-ipad-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.7-ios-iphone-ipad-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.7-ios-unsigned.ipa` | 62440587 | `0c74dcf81f52cc56908c97ff2d3e62aef0f09f717c70e27f3a28787b5d05069c` |
| `MarcoMovie-0.8.7-ios-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.7-ios-unsigned.ipa` 校验摘要 |
| `MarcoMovie-0.8.7-ios14-unsigned.ipa` | 64858880 | `cd78f9ef90a9fb345e256033cfad2dc1df307e65d546c2a0dbb51ba4ca8cab37` |
| `MarcoMovie-0.8.7-ios14-unsigned.ipa.sha256` | — | `MarcoMovie-0.8.7-ios14-unsigned.ipa` 校验摘要 |
| `MarcoMovie-ios-v0.8.7-source.zip` | 见 Release 页 | 对应主线提交完整源码包（精确字节与 SHA-256 见对应 GitHub Release 发布页） |
| `MarcoMovie-ios-v0.8.7-source.zip.sha256` | — | `MarcoMovie-ios-v0.8.7-source.zip` 校验摘要 |
