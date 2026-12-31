# TinyScribe for macOS

状态：规划中，尚未开始实现。/ Status: planned, not implemented yet.

## 规划方案
- 使用原生 SwiftUI 开发 macOS 应用，适配桌面窗口、菜单栏、拖放导入和键盘快捷键。
- 将 [共享 Rust 引擎](../../core/README.md) 编译到 `aarch64-apple-darwin` 和 `x86_64-apple-darwin`，扩展 `core/scripts/build_tinyasr_xcframework.sh` 以生成包含 macOS 的 XCFramework。当前该脚本只构建 iOS 真机和模拟器。
- 评估提取 `apps/ios` 中与 UIKit 无关的 Swift 代码（引擎封装、模型管理、转录存储、导出），作为 Apple 平台共享 Swift Package。
- 使用 `AVAudioEngine` 录音，并评估通过 ScreenCaptureKit 录制系统音频。
- 完成后添加 macOS CI、签名、公证和分发流程。

## Planned approach
Build a native SwiftUI macOS app. Extend the shared XCFramework build script with Apple silicon and Intel macOS targets, and extract platform-independent Swift code from the iOS app into a shared Swift package where practical.
