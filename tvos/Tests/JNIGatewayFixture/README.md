# Apple TV 与 Android 蜘蛛网关的 JNI 实播样本

样本生成五段各 45 秒的原创 H.264 运动图。每集颜色不同。搜索名称为 `Marco JNI`，两条线路均提供五集。详情给出不透明的分集 ID。网关播放调用加载 JAR 中与 Android 进程 ABI 匹配的 `libmarco_fixture.so`，JNI 根据集数、线路和编译目标返回文件路径。源代码和产物只用于测试。

## 在同一局域网复测

开发电脑需要 Python 3、JDK、Android SDK Platform 35、Build Tools 35.0.0、NDK r28c 和带 libx264 的 FFmpeg。将 `ANDROID_HOME` 和 `ANDROID_NDK_HOME` 指向 SDK 和 NDK。以下命令从本目录运行，`FIXTURE_HOST` 填开发电脑的局域网地址，`FIXTURE_ORIGIN` 填对应的 HTTP 地址（含端口 18459）。

```bash
fixture_dir=$(mktemp -d)
python build_fixture.py --base-url "$FIXTURE_ORIGIN" --output "$fixture_dir"
python serve_fixture.py --bind "$FIXTURE_HOST" --directory "$fixture_dir"
```

1. 保持服务器运行。打开 Android 端设置中的蜘蛛网关，开启网关并查看地址和令牌。在 Apple TV 的 Android 网关设置中输入并配对。两台设备均需能访问开发电脑的 18459 端口。
2. 在 Apple TV 导入 `$FIXTURE_ORIGIN/config.json`，搜索 `Marco JNI`，进入详情，播放第 5 集。观察彩色运动图，播放数秒后从 A 切到 B，并核对进度、返回后的集数和卡片焦点。
3. 在另一终端用下面的命令检查同一份配置。`GATEWAY_ORIGIN` 填 Android 设置显示的地址。选取 Android **进程**的 ABI，32 位盒子通常是 `armeabi-v7a`。脚本交互读取令牌，也可从 `MARCO_GATEWAY_TOKEN` 环境变量读取。

```bash
python verify_gateway.py --output-dir "$fixture_dir" --gateway "$GATEWAY_ORIGIN" \
    --abi arm64-v8a --evidence /tmp/marco-jni-evidence
```

验证器调用正式网关的 health、search、detail 和两次 play，检查第 5 集与 JNI 报告的 ABI，核对每条线路解码出的前 12 帧。它保存 PNG、逐帧校验结果和原始响应。Apple TV 显示结果与遥控器操作需在设备上单独记录。

## CI

`Apple TV Android JNI playback` 工作流编译仓库手机端、使用现有 x86_64 测试 APK 和独立 instrumentation 在一次性 Android 模拟器上开启网关。测试通过 adb 映射端口，实际调用其 SpiderGatewayServer、DexClassLoader 和 JNI。Android 制品包含 config.json、recording.json、result.json、frame.png 和第 5 集媒体。后续 tvOS 模拟器可重放这份记录并用 AVPlayer 验证解码。重放报告与两台设备同一局域网直连的验证分开记录。

tvOS 回放还会在第 5 集 A 线实际跳到第 12 秒，检查跳转后画面的像素摘要与起播帧不同，并保存 AVPlayer 的当前位置。用同一目录重新打开观看历史，由原片源重新解析第 5 集 A 线，再用新 AVPlayer 从读回的进度播放。每一步至少需要两个不同的解码画面和递增的显示时间戳。制品中的 `tvos-decoded.json` 记录跳转目标、落盘进度、读回进度及各帧时间；`episode-5-seek.png`、`episode-5-resume.png` 分别保留跳转和续播后的首帧。模拟器这里执行播放器 seek API，Siri Remote 触控拖动和两台真机同网直连仍需独立核验。
