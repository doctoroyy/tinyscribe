# TinyScribe for iOS / iPadOS

原生 SwiftUI 应用，支持 iOS / iPadOS 17 及以上版本。/ Native SwiftUI app for iOS / iPadOS 17 and later.

- Bundle ID: `com.doctoroyy.tinyscribe`
- Team: `JM3HNWA799`
- Version: `1.0.0 (1)`

从仓库根目录构建 / Build from the repository root:

```bash
./core/scripts/build_tinyasr_xcframework.sh all
(cd apps/ios && xcodegen generate)
open apps/ios/TinyScribe.xcodeproj
```

`project.yml` 是 XcodeGen 配置；生成的 Xcode 工程不提交到仓库。`scripts/ci_app_store.sh` 用于归档、合规检查和签名导出。
The Xcode project is generated from `project.yml` and is not committed. `scripts/ci_app_store.sh` handles archiving, compliance checks, and signed export.
