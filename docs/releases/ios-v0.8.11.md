# Marco Movie iOS / iPadOS 0.8.11（构建号 118）

发布日期：2026-12-10。

## iPhone Duo 兼容性

- 主包使用 Xcode 27.2 和 iOS 27.2 SDK 构建，修复 0.8.10 安装后可能以直板 iPhone 兼容窗口显示的问题。
- 构建和发布时校验主程序 Mach-O 实际链接的 SDK。主包最低支持 iOS 15.0，iOS 14 设备可使用单独的兼容包。

## 下载

- iOS 15.0 及以上选择 `MarcoMovie-0.8.11-ios-iphone-ipad-unsigned.ipa`。
- iOS 14 选择 `MarcoMovie-0.8.11-ios14-unsigned.ipa`。

## 验证范围

构建提交为 [a062fc08](https://github.com/Pilipala9919/MarcoMovie/commit/a062fc087f0a570e96c5c70c62b7b7b8ebae1007)。主包通过 26 项 Duo 姿态与旋转测试，主包和兼容包均通过 Mach-O 验包。Duo 的外屏、展开内屏和横屏显示仍待物理设备复测。[CI 记录](https://github.com/Pilipala9919/MarcoMovie/actions/runs/48443419550)

## 安装包 SHA-256

| 文件 | SHA-256 |
|---|---|
| `MarcoMovie-0.8.11-ios-iphone-ipad-unsigned.ipa` | `523cb027950d89cf90178ee0287439f6635dc24377ed528fd8a3db46b9fb5c2e` |
| `MarcoMovie-0.8.11-ios-unsigned.ipa` | `523cb027950d89cf90178ee0287439f6635dc24377ed528fd8a3db46b9fb5c2e` |
| `MarcoMovie-0.8.11-ios14-unsigned.ipa` | `27ac035c8301a3ed63794528d390ec2bdcfc3d800fc69a177dd8a9b34ccbe4b6` |
