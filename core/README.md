# 共享引擎 / Shared engine

构建共享引擎请使用最新稳定版 Rust（CI 使用 `dtolnay/rust-toolchain@stable`）。/ Use the latest stable Rust to build the shared engine.


`tinyasr/` 是来自 [dkaraush/tinyasr](https://github.com/dkaraush/tinyasr) 的 Rust 语音识别引擎（Apache-2.0）。C API 位于 `tinyasr/include/tinyasr.h` 和 `tinyasr/include/tinylid.h`，启用 `c-api` feature 后可用。当前 crate 生成 `rlib` 和 `staticlib`。

## 构建 / Build

从任意目录运行均可；以下命令以仓库根目录为例。

```bash
# 当前主机的静态库 -> core/tinyasr/target/release/
./core/scripts/build_tinyasr.sh

# 指定 Rust target -> core/tinyasr/target/<rust-target>/release/
# 需自行安装对应 target 和链接工具链，例如 rustup target add <rust-target>
./core/scripts/build_tinyasr.sh <rust-target>

# macOS：构建 iOS XCFramework -> core/TinyASR.xcframework
# 模式：all（真机 + 模拟器）、ios、sim
./core/scripts/build_tinyasr_xcframework.sh all
```

`build_tinyasr.sh` builds the C API static library for the host or the specified Rust target. Installing cross-compilation targets and linkers is the caller's responsibility. `build_tinyasr_xcframework.sh` currently packages the iOS device and simulator libraries for the iOS app.

After audio is converted to 16 kHz mono Float32 PCM, every platform can use the same C API and models.
