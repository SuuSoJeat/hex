#!/bin/bash
# Explicit local opt-in. No model files are bundled with the app.
set -euo pipefail
cd "$(dirname "$0")/../TinyASR"
export IPHONEOS_DEPLOYMENT_TARGET=18.0
export CARGO_TARGET_DIR="$PWD/target"
for pair in iphoneos:aarch64-apple-ios iphonesimulator:aarch64-apple-ios-sim; do
    sdk=${pair%:*}
    triple=${pair#*:}
    cargo build --locked --release --target "$triple"
    mkdir -p "target/$sdk"
    cp "target/$triple/release/libhex_tinyasr.a" HexTinyASR.h module.modulemap "target/$sdk/"
done
