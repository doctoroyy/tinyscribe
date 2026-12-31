#!/usr/bin/env bash
# Build the shared TinyASR C API static library for the host or a given Rust target.
set -euo pipefail

CORE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CRATE_DIR="${CORE_DIR}/tinyasr"

if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [rust-target]" >&2
  exit 1
fi

args=(build --release --features c-api)
if [[ $# -eq 1 && -n "${1}" ]]; then
  args+=(--target "$1")
fi

cd "${CRATE_DIR}"
exec cargo "${args[@]}"
