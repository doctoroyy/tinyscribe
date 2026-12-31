# 声记 TinyScribe (iOS)

基于 Telegram 开源端侧语音识别引擎 [TinyASR](https://github.com/dkaraush/tinyasr) (Apache 2.0) 打造的原生 iOS SwiftUI 离线语音转录应用。

## 核心特性
- **真实 TinyASR 端侧推理**：将纯 Rust `tinyasr` 引擎交叉编译为 `TinyASR.xcframework`（`aarch64-apple-ios` + Simulator），全程本地离线运行，不上传任何音频。
- **实时流式语音转录**：基于 `AVAudioEngine` 采集 16 kHz 单声道 PCM，支持实时波形、流式词级提交、自动标点、智能分段（`TinyPar`）与同步录音保存。
- **音视频文件导入**：支持 M4A / MP3 / WAV / MP4 / MOV 等格式离线批量转录，有界内存流式解码，支持 `TinyLID` 75 语种自动检测。
- **时间戳联动回放**：点击任意转录段落即可跳转至对应录音时间点播放，支持 0.75x–2.0x 倍速。
- **多格式导出与管理**：本地持久化、全文搜索、置顶、在线编辑，支持一键复制或通过系统分享导出 TXT / Markdown / SRT 字幕 / JSON。
- **多语种模型管理**：内置 Hugging Face `TelegramMessenger/TinyASR` 全部 38 个语言包（覆盖 75 种语言，中文约 35.5 MB），按需下载与管理。

## 构建与 TestFlight 发布
```bash
# 1. 编译 TinyASR XCFramework
./scripts/build_tinyasr_xcframework.sh all

# 2. 生成 Xcode 工程
xcodegen generate

# 3. 运行 iOS 测试或通过 GitHub Actions 触发 TestFlight Release
```

## 开源协议
Apache-2.0（与上游 `dkaraush/tinyasr` 一致）。
