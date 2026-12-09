#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
output=${1:-"$root/build/spatial"}
mkdir -p "$output"
xcrun swiftc -O -swift-version 6 \
  "$root/Packages/YTMKit/Sources/YTMAudio/Spatial/FixedSpatialKernel.swift" \
  "$root/Packages/YTMKit/Sources/YTMAudio/Spatial/AppleSpatialCandidate.swift" \
  "$root/scripts/spatial-harness.swift" -o "$output/spatial-harness"
"$output/spatial-harness" "$output"
xcodebuild -version > "$output/toolchain.txt"
xcrun swift --version >> "$output/toolchain.txt"
shasum -a 256 "$output"/*.wav > "$output/wav.sha256"
