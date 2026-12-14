# Android TV 独立工程 (`android-tv/`)

原生 Java 实现，最低 API 23，仅面向 Android TV / 电视盒子（`armeabi-v7a`），与 `android-mobile/` 完全分离、独立演进、互不同步。

- 构建命令：`python -X utf8 scripts/build_android_tv.py`
- 版本清单：`android-tv/edition-versions.json`
- 更新通道：`android-tv`（应用包名保持 `com.pilipala.marcomovie`，通过 `EDITION=tv` 与手机端隔离）
- 详细构建与测试命令见 [docs/BUILD.md](../docs/BUILD.md)。

电视端的 ExoPlayer、HLS、DASH、RTSP 和 OkHttp 数据源固定为 AndroidX Media3 1.10.0，Maven 文件和 SHA-256 见 [media-dependencies.json](media-dependencies.json)。FFmpeg 6.1.6 音频扩展保留 TrueHD 声道和拖动修补。VP9 和 AV1 分别使用原有的 32 位 libvpx 1.15.2 和 libgav1 0.19.0。TV 构建从固定源码编译两个 JNI 适配库，按 Media3 1.10 的 64 位字段读写帧缓冲句柄。解码引擎的来源和哈希见 [provenance.json](src/main/assets/decoder-licenses/provenance.json)，接口改动见 [构建脚本](build_media3_video_jni.py)。

应用没有默认配置地址或内置内容列表。`src/main/assets` 包含运行库、拼音词典及对应许可，不含影视资源或第三方内容插件载荷。
