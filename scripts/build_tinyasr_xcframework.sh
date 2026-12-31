#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CRATE_DIR="${ROOT_DIR}/Vendor/tinyasr"
OUT_DIR="${ROOT_DIR}/Vendor/TinyASR.xcframework"
HEADERS_DIR="${ROOT_DIR}/Vendor/.tinyasr-headers"
MODE="${1:-all}"

echo "[TinyASR] Rust version: $(rustc --version)"
echo "[TinyASR] Mode: ${MODE}"

mkdir -p "${HEADERS_DIR}"
cp "${CRATE_DIR}/include/tinyasr.h" "${HEADERS_DIR}/"
cp "${CRATE_DIR}/include/tinylid.h" "${HEADERS_DIR}/"
cat > "${HEADERS_DIR}/module.modulemap" <<'EOF'
module CTinyASR {
    header "tinyasr.h"
    header "tinylid.h"
    export *
}
EOF

build_target() {
  local target="$1"
  echo "[TinyASR] Adding target ${target}..."
  rustup target add "${target}"
  echo "[TinyASR] Building ${target} (release, c-api)..."
  (
    cd "${CRATE_DIR}"
    IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --features c-api --target "${target}"
  )
}

rm -rf "${OUT_DIR}"

case "${MODE}" in
  all)
    build_target aarch64-apple-ios
    build_target aarch64-apple-ios-sim
    xcodebuild -create-xcframework \
      -library "${CRATE_DIR}/target/aarch64-apple-ios/release/libtinyasr.a" -headers "${HEADERS_DIR}" \
      -library "${CRATE_DIR}/target/aarch64-apple-ios-sim/release/libtinyasr.a" -headers "${HEADERS_DIR}" \
      -output "${OUT_DIR}"
    ;;
  ios)
    build_target aarch64-apple-ios
    xcodebuild -create-xcframework \
      -library "${CRATE_DIR}/target/aarch64-apple-ios/release/libtinyasr.a" -headers "${HEADERS_DIR}" \
      -output "${OUT_DIR}"
    ;;
  sim)
    build_target aarch64-apple-ios-sim
    xcodebuild -create-xcframework \
      -library "${CRATE_DIR}/target/aarch64-apple-ios-sim/release/libtinyasr.a" -headers "${HEADERS_DIR}" \
      -output "${OUT_DIR}"
    ;;
  *)
    echo "Usage: $0 [all|ios|sim]" >&2
    exit 1
    ;;
esac

echo "[TinyASR] Created ${OUT_DIR}"
ls -la "${OUT_DIR}"
