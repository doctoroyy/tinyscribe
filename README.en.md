# TinyScribe (声记)

[中文](README.md) | [English](README.en.md)

A cross-platform offline voice transcription app built on Telegram's open-source on-device speech recognition engine [TinyASR](https://github.com/dkaraush/tinyasr) (Apache 2.0). iOS is the first platform; Android and macOS are planned next, followed by possible other desktop platforms and the web. All platforms share the same Rust recognition engine.

## Platform roadmap

| Platform | Status | Directory / approach |
| --- | --- | --- |
| iOS / iPadOS 17+ | Implemented, version 1.0.0 (1) | [apps/ios](apps/ios/README.md): native SwiftUI |
| macOS | Planned | [apps/macos](apps/macos/README.md): native SwiftUI using an Apple XCFramework |
| Android | Planned | [apps/android](apps/android/README.md): Kotlin + Jetpack Compose, calling the C API through JNI/NDK |
| Windows / Linux desktop | Under consideration | Rust, Tauri, or another desktop framework |
| Web | Under consideration | Evaluate a WebAssembly port |

## Current features (iOS)
- **Real on-device TinyASR inference**: The pure Rust `tinyasr` engine builds into `TinyASR.xcframework` (`aarch64-apple-ios` + Simulator). After downloading a model, transcription runs entirely offline and no audio is uploaded.
- **Live streaming transcription**: Captures 16 kHz mono PCM, with a live waveform, streaming word output, automatic punctuation, smart segmentation (`TinyPar`), and simultaneous audio recording.
- **Audio and video import**: Offline transcription of M4A / MP3 / WAV / MP4 / MOV files, bounded-memory streaming decoding, and automatic language detection for 75 languages with `TinyLID`.
- **Timestamp-linked playback**: Jump to the audio at any transcript segment and play at 0.75x–2.0x speed.
- **Export and library management**: Local persistence, full-text search, pinning, and editing. Copy or share as TXT / Markdown / SRT subtitles / JSON.
- **Multilingual model management**: An included catalog of all 38 language packs from Hugging Face `TelegramMessenger/TinyASR` (75 languages; Chinese is about 35.5 MB), downloaded and managed on demand.

## Repository layout

```text
tinyscribe/
├── apps/
│   ├── ios/          # iOS / iPadOS app (XcodeGen + SwiftUI)
│   ├── android/      # Android plan (not implemented)
│   └── macos/        # macOS plan (not implemented)
├── core/
│   ├── tinyasr/      # Shared TinyASR Rust engine and C API
│   └── scripts/      # Shared engine build scripts
├── .github/workflows/
│   ├── ios-ci.yml
│   └── testflight-release.yml
└── LICENSE
```

## Chinese correction evaluation

The 14-sample benchmark is in [core/benchmarks/zh_correction_benchmark.json](core/benchmarks/zh_correction_benchmark.json). CER = (substitutions + deletions + insertions) / reference characters, after Unicode normalization and removal of punctuation and whitespace. Run `python3 core/benchmarks/evaluate.py --self-check` to verify the evaluator with handwritten examples, or `python3 core/benchmarks/evaluate.py --hypotheses hypotheses.json` with a JSON object mapping sample IDs to model outputs. Swift equivalent: `CorrectionBenchmarkEvaluator`. `CorrectionGuard` rejects changes to numbers and entities, reversed negations, and excessive rewrites.

## Building
On macOS, from the repository root:

```bash
# 1. Build the TinyASR XCFramework (output: core/TinyASR.xcframework)
./core/scripts/build_tinyasr_xcframework.sh all

# 2. Generate the iOS Xcode project
(cd apps/ios && xcodegen generate)

# 3. Open the project and run the iOS app or tests
open apps/ios/TinyScribe.xcodeproj
```

Build the shared static library for the current host:

```bash
./core/scripts/build_tinyasr.sh
```

See [.github/workflows/ios-ci.yml](.github/workflows/ios-ci.yml) for iOS CI. TestFlight releases are started manually through [.github/workflows/testflight-release.yml](.github/workflows/testflight-release.yml) and require App Store Connect credentials.

## License
Apache-2.0 (same as upstream `dkaraush/tinyasr`).
