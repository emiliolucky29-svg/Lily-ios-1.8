#!/bin/bash
# Offline checkpoint runner. No upload, no signing, no changes to existing IPA files.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1
OUT="${1:-build/spatial-r7.1-final-validation/$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT" || exit 1
OUT="$(cd "$OUT" && pwd)"
printf 'check,exit_code\n' > "$OUT/status.csv"
failed=0
run() {
    local name="$1"
    shift
    printf '%q ' "$@" >> "$OUT/commands.log"
    printf '\n' >> "$OUT/commands.log"
    "$@" > "$OUT/$name.log" 2>&1
    local status=$?
    printf '%s,%s\n' "$name" "$status" >> "$OUT/status.csv"
    if [ "$status" -ne 0 ]; then failed=1; fi
}
run xcode-version xcodebuild -version
run swift-version swift --version
run sdk-version xcrun --sdk iphoneos --show-sdk-version
shasum -a 256 Packages/YTMKit/Sources/YTMAudio/Spatial/Portable/*.swift \
    Packages/YTMKit/Sources/YTMAudio/Spatial/Portable/Resources/* \
    Packages/YTMKit/Tests/YTMAudioTests/Spatial/*.swift > "$OUT/source-resource-sha256.txt"
tar -czf "$OUT/dsp-test-source.tar.gz" Packages/YTMKit/Sources/YTMAudio/Spatial/Portable \
    Packages/YTMKit/Tests/YTMAudioTests/Spatial Packages/YTMKit/Sources/YTMAudio/Sound/SoundUnit.swift
run spatial-tests swift test --package-path Packages/YTMKit -c release -Xswiftc -warnings-as-errors \
    --jobs 2 --no-parallel --filter 'Spatial|PlaybackClockTests'
mkdir -p "$OUT/audit"
run acoustic-audit env AUDIT_DIR="$OUT/audit" swift test --package-path Packages/YTMKit -c release \
    -Xswiftc -warnings-as-errors --jobs 2 --no-parallel --filter SpatialAuditTests
run lint zsh scripts/lint.sh
find "$OUT" -type f ! -name artifact-sha256.txt -exec shasum -a 256 {} \; > "$OUT/artifact-sha256.txt"
cat "$OUT/status.csv"
printf 'RESULTS=%s\n' "$OUT"
exit "$failed"
