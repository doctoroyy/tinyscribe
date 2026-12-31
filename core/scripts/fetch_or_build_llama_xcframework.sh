#!/usr/bin/env bash
set -euo pipefail

# Fetches or builds llama.xcframework (ggml-org/llama.cpp b13852).
# Usage:
#   bash core/scripts/fetch_or_build_llama_xcframework.sh ios   # Fast: downloads official prebuilt ios-arm64 xcframework (~3s)
#   bash core/scripts/fetch_or_build_llama_xcframework.sh all   # Builds ios-sim + ios-device xcframework from source (for CI tests + archive)

MODE="${1:-all}"
LLAMA_TAG="${LLAMA_TAG:-b13852}"
ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
OUT_DIR="${ROOT_DIR}/core/llama.xcframework"
WORK_DIR="${RUNNER_TEMP:-/tmp}/llama-xcframework-${LLAMA_TAG}"

if [[ "${MODE}" == "ios" ]]; then
  echo "[llama] Downloading official prebuilt llama-${LLAMA_TAG}-xcframework.zip (ios-arm64 + macos)..."
  rm -rf "${WORK_DIR}" "${OUT_DIR}"
  mkdir -p "${WORK_DIR}"
  ZIP_PATH="${WORK_DIR}/llama-${LLAMA_TAG}-xcframework.zip"
  curl -fsSL -o "${ZIP_PATH}"     "https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA_TAG}/llama-${LLAMA_TAG}-xcframework.zip"
  unzip -q "${ZIP_PATH}" -d "${WORK_DIR}/unpacked"
  cp -R "${WORK_DIR}/unpacked/build-apple/llama.xcframework" "${OUT_DIR}"
  rm -rf "${WORK_DIR}"
  echo "[llama] Installed prebuilt XCFramework to ${OUT_DIR}"
  exit 0
fi

if [[ "${MODE}" == "all" ]]; then
  echo "[llama] Building llama.xcframework (ios-sim + ios-device) from ggml-org/llama.cpp@${LLAMA_TAG}..."
  rm -rf "${WORK_DIR}" "${OUT_DIR}"
  mkdir -p "${WORK_DIR}"
  git clone --depth 1 --branch "${LLAMA_TAG}" https://github.com/ggml-org/llama.cpp.git "${WORK_DIR}/llama.cpp"
  cd "${WORK_DIR}/llama.cpp"
  # Disable multimodal (mtmd) to keep binary lean and speed up CI build
  sed -i '' 's/^LLAMA_BUILD_MTMD=ON/LLAMA_BUILD_MTMD=OFF/' build-xcframework.sh
  # Build both iOS Simulator (arm64/x86_64) and iOS Device (arm64) with Metal embedded
  bash build-xcframework.sh ios-sim ios-device
  cp -R build-apple/llama.xcframework "${OUT_DIR}"
  rm -rf "${WORK_DIR}"
  echo "[llama] Built XCFramework at ${OUT_DIR}"
  exit 0
fi

echo "Usage: $0 [ios|all]" >&2
exit 1
