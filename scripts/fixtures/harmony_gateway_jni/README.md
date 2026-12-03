# 在配对设备上验收 Harmony JNI

此样本由仓库中的 Java 和 C 源码构建。搜索结果的片名、详情 ID 和最终播放地址均使用 JNI 返回的 ABI。两集分别显示彩条与红屏，时长 12 秒，均带两路音调不同的 AAC 音轨和一路内嵌字幕。无需私有插件或影视账号。

## 生成和导入

在 Linux 上准备 JDK、Android SDK Build Tools、Android NDK 和带 libx264 的 FFmpeg。将下列 `BASE_URL` 设为两台设备都能访问的自有 HTTPS 目录地址。构建只写本地目录。

```bash
python scripts/fixtures/harmony_gateway_jni/build.py \
  --android-jar "$ANDROID_HOME/platforms/android-36/android.jar" \
  --d8-jar "$ANDROID_HOME/build-tools/36.0.0/lib/d8.jar" \
  --ndk "$ANDROID_NDK_HOME" --out dist/harmony-jni --base-url "$BASE_URL"
```

如使用交付的预编译样本包，在 `subscription.json` 中将两处 `https://fixture.invalid/marco` 替换为自己的目录地址。把输出目录下四个文件放到该地址。在 Android 手机或盒子的网关设置开启服务；在鸿蒙设置的「蜘蛛扩展与网关」中填写该设备地址和令牌、测试并启用。将 `$BASE_URL/subscription.json` 导入鸿蒙。输出的 JAR 内含 `classes.dex`、`lib/arm64-v8a/libharmony_probe.so` 与 `lib/armeabi-v7a/libharmony_probe.so`，订阅中的 MD5 绑定本次生成的 JAR。

## 实机记录

1. 在鸿蒙搜索「Harmony JNI」。结果应包含执行插件的 Android **进程 ABI**。仓库的电视 APK 应返回 `armeabi-v7a`，64 位手机进程应返回 `arm64-v8a`。
2. 打开详情，先选 **Test pattern**，再选 **Red frame**。在鸿蒙设备上记录彩条和红屏的实际首帧、播放时间增长及设备型号。自有媒体服务器的请求路径应分别为 `bars.mp4?abi=…` 与 `red.mp4?abi=…`。
3. 切换音轨，记录勾选和实际音调变化；若设备解复用器列出了字幕，检查开启和关闭。在红屏一集的中间暂停，使用触屏或遥控返回后从历史续播；再检查旋转、分屏和切后台。记录站点、影片、集数和恢复时间。
4. 仅有健康探测或媒体请求时，记录为「已连接」或「已解析」。标记「鸿蒙真机首帧」需要第 2 步该设备上可见的对应画面。
