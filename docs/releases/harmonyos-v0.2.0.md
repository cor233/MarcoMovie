# Marco Movie HarmonyOS NEXT 0.2.0

构建号 `1000006`，兼容 HarmonyOS NEXT API 12 及以上。通用 HAP 适配手机、折叠屏、平板、二合一和智慧屏。

## 首页与导航

- 首页用全宽横版剧照搭配同一部作品的透明片名图。缺少片名图时显示影片名称。「播放」或「继续观看」随巨幕一起滚动，下一排保留「继续观看」入口。
- 手机和平板采用底部悬浮 Dock。折叠屏避开铰链，宽窗片库支持一侧浏览、一侧看详情。兼容设备使用 ArkUI 悬浮标签栏和系统材质。旧设备、开启高对比度或「减少动态效果」时使用实色控件。
- 智慧屏首页的剧照延伸至顶部导航背后。遥控焦点移动后再更新背景，从详情返回时回到原卡片。

## 播放与片源

- 手机从海报进入详情时沿用同一张图，侧滑返回可以中途取消。进入播放后保留封面，直到原生播放器报告首帧。
- 播放面板标出当前集和线路。切换音轨、字幕时显示等待状态，收到成功回执再移动勾选。系统返回先收起面板。
- 从历史记录续播保留站点、集数和断点。手机和智慧屏均可配置配对的 Android 蜘蛛网关。需要 JAR、DEX 或 Android JNI 的插件在配对的手机或盒子执行，鸿蒙端负责搜索、选集和播放。

## 安装与验证

下载 `MarcoMovie-0.2.0-harmonyos-universal.hap`。公开分发的是未签名 HAP，请用 DevEco Studio 或 `hap-sign-tool` 签名后安装。覆盖更新需沿用原安装包的签名身份。

首页布局和播放交互已通过 Flutter 自动化验证。鸿蒙真机上的 ArkUI 材质、触感、遥控体验和原生播放首帧仍待实测。Android 双 ABI 的 JNI 样本在模拟 ARM 环境完成了解析，产出的媒体地址由主机解出首帧。逐类证据见 [HarmonyOS NEXT 片源验证表](https://github.com/Pilipala9919/MarcoMovie/blob/da3fe6c7de7cfccbe4d083aafa6b3e286e07f595/docs/harmonyos-next-source-verification.md)。

## 发布记录

2026 年 12 月 3 日发布。构建提交 `da3fe6c7de7cfccbe4d083aafa6b3e286e07f595`。189 项 Flutter 回归通过，云端完成交互录制和 HAP 验包。[构建与测试记录](https://github.com/Pilipala9919/MarcoMovie/actions/runs/47019022147)

- `MarcoMovie-0.2.0-harmonyos-universal.hap`（55,285,312 字节），SHA-256 `50d233afed711f1adc7f39ee2c7714ecd0e3822f9e81e2ab887266865c6afd04`。
- `MarcoMovie-harmonyos-v0.2.0-source.zip`（40,596,706 字节），SHA-256 `b5f231de4c5836d03128e1075de68590f7106b530c1f494474956d10a65e2000`。
