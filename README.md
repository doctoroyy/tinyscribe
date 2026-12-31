# 声记 TinyScribe

[中文](README.md) | [English](README.en.md)

跨平台离线语音转录应用，基于 Telegram 开源端侧语音识别引擎 [TinyASR](https://github.com/dkaraush/tinyasr)（Apache 2.0）。iOS 是第一个平台，后续将扩展到 Android、macOS，以及其他桌面平台和 Web。所有平台共享同一个 Rust 识别引擎。

## 平台路线图

| 平台 | 状态 | 目录 / 方案 |
| --- | --- | --- |
| iOS / iPadOS 17+ | 已实现，版本 1.3.0 (7) | [apps/ios](apps/ios/README.md)：原生 SwiftUI |
| macOS | 规划中 | [apps/macos](apps/macos/README.md)：原生 SwiftUI，复用 Apple 平台 XCFramework |
| Android | 规划中 | [apps/android](apps/android/README.md)：Kotlin + Jetpack Compose，经 JNI/NDK 调用 C API |
| Windows / Linux 桌面 | 后续评估 | Rust、Tauri 或其他桌面框架 |
| Web | 后续评估 | 评估 WebAssembly 移植 |

## 现有功能（iOS）
- **真实 TinyASR 端侧推理**：纯 Rust `tinyasr` 引擎编译为 `TinyASR.xcframework`（`aarch64-apple-ios` + Simulator）。下载模型后可全程本地离线运行，不上传任何音频。
- **实时流式语音转录**：16 kHz 单声道 PCM 采集，支持实时波形、流式词级提交、自动标点、智能分段（`TinyPar`）与同步录音保存。
- **音视频文件导入**：支持 M4A / MP3 / WAV / MP4 / MOV 等格式离线批量转录，有界内存流式解码，支持 `TinyLID` 75 语种自动检测。
- **时间戳联动回放**：点击任意转录段落即可跳转至对应录音时间点播放，支持 0.75x–2.0x 倍速。
- **多格式导出与管理**：本地持久化、全文搜索、置顶、编辑，文件夹与标签归档、单条及批量归档，支持复制或通过系统分享导出 TXT / Markdown / SRT 字幕 / JSON / PDF / DOCX。
- **本地 AI 与会议整理**：本地纠错、AI 摘要与待办、自定义词库和提示词，以及基于声学特征的离线说话人区分；可将同一说话人在整篇记录中统一重命名。
- **实时活动**：支持暂停和继续录音，锁屏与灵动岛显示录音时长和状态，点击可返回应用。
- **多语种模型管理**：内置 Hugging Face `TelegramMessenger/TinyASR` 全部 38 个语言包的目录（覆盖 75 种语言，中文约 35.5 MB），按需下载与管理。

## 仓库结构

```text
tinyscribe/
├── apps/
│   ├── ios/          # iOS / iPadOS 应用（XcodeGen + SwiftUI）
│   ├── android/      # Android 规划说明（尚未实现）
│   └── macos/        # macOS 规划说明（尚未实现）
├── core/
│   ├── tinyasr/      # 共享 TinyASR Rust 引擎及 C API
│   └── scripts/      # 共享引擎构建脚本
├── .github/workflows/
│   ├── ios-ci.yml
│   └── testflight-release.yml
└── LICENSE
```

## 中文纠错质量评测

- 基准数据：[core/benchmarks/zh_correction_benchmark.json](core/benchmarks/zh_correction_benchmark.json)，包含 14 条人工编写的样本，覆盖同音字、数字、专有名词、人名、否定和口语。每条样本包含原文 `source`、参考文本 `reference`，以及仅用于自检的 `exampleCorrection`。
- `CERCalculator` 计算字错率：CER =（替换 + 删除 + 插入）/ 参考文本字符数。默认进行 Unicode 兼容归一化并转为小写，忽略标点、符号和空白；整体 CER 按所有样本的参考字符数加权。
- `CorrectionGuard` 已接入 `TranscriptCorrectionService`：若修正改变数字、缺少专有名称或自定义词条、改变否定含义或改写过度，该分段会恢复为原文，并在详情页显示原因。自定义摘要类提示词允许提炼和省略，但不能新增数字或过度扩写。

运行自检（只验证评测工具，不代表模型准确率）：

```bash
python3 core/benchmarks/evaluate.py --self-check
```

评测实际模型时，将每条样本的 `source` 输入模型，保存为以样本 ID 为键、修正文本为值的 JSON 文件，必须包含全部样本：

```bash
python3 core/benchmarks/evaluate.py --hypotheses hypotheses.json --json
```

iOS 中可加载同一数据集，并调用 `CorrectionBenchmarkEvaluator.evaluate(_:hypotheses:applyGuard:)` 比较修正前后及经过护栏处理的结果。运行 `V130FeatureTests` 可验证 CER、护栏和其他 1.3.0 功能。

## 构建
在 macOS 上，从仓库根目录运行：

```bash
# 1. 编译 TinyASR XCFramework（输出到 core/TinyASR.xcframework）
./core/scripts/build_tinyasr_xcframework.sh all

# 2. 生成 iOS Xcode 工程
(cd apps/ios && xcodegen generate)

# 3. 打开工程，运行 iOS App 或测试
open apps/ios/TinyScribe.xcodeproj
```

构建当前主机上的共享静态库：

```bash
./core/scripts/build_tinyasr.sh
```

iOS 持续集成见 [.github/workflows/ios-ci.yml](.github/workflows/ios-ci.yml)。TestFlight 发布需手动触发 [.github/workflows/testflight-release.yml](.github/workflows/testflight-release.yml)，并预先配置 App Store Connect 凭据。

## 开源协议
Apache-2.0（与上游 `dkaraush/tinyasr` 一致）。
