# TinyScribe for Android

状态：规划中，尚未开始实现。/ Status: planned, not implemented yet.

## 规划方案
- 使用 Kotlin 和 Jetpack Compose 开发原生 Android 应用。
- 使用 Android NDK 将 [共享 Rust 引擎](../../core/README.md) 交叉编译到 `aarch64-linux-android` 等目标，通过 JNI 封装 `c-api`（C ABI v10）。当前引擎只生成 `rlib` 和 `staticlib`，需要在实现时通过 NDK 链接为 `.so`，或增加 `cdylib`。
- 实现麦克风录音（`AudioRecord`）、音视频文件解码（`MediaCodec`），统一转换为 16 kHz 单声道 Float32 PCM。
- 使用与 iOS 相同的 Hugging Face `TelegramMessenger/TinyASR` 模型目录，实现本地存储、搜索和时间戳回放，以及 TXT / Markdown / SRT / JSON 导出。
- 完成后添加 Android CI。

## Planned approach
Build a native Kotlin and Jetpack Compose app. Cross-compile the shared Rust engine with the Android NDK and expose its C API through JNI. The app will reuse the same models and provide feature parity with iOS.
