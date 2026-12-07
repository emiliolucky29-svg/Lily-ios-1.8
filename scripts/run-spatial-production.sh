#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
out=${1:-build/spatial-production}
mkdir -p "$out"
xcrun swiftc -O -swift-version 6 -warnings-as-errors \
  Packages/YTMKit/Sources/YTMAudio/Sound/*.swift \
  Packages/YTMKit/Sources/YTMAudio/Spatial/Portable/*.swift \
  Packages/YTMKit/Sources/YTMAudio/Spatial/SpatialProductionProbe.swift \
  scripts/spatial/production-harness.swift -o "$out/harness"
"$out/harness" "$out"
xcodebuild -version > "$out/toolchain.txt"
xcrun --sdk iphoneos --show-sdk-version >> "$out/toolchain.txt"
shasum -a 256 "$out"/*.wav > "$out/wav.sha256"
