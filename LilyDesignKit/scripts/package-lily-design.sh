#!/bin/bash
# Packs the kit into a zip that can be handed over, and prints its SHA-256.
#
#   ./package-lily-design.sh
#   ./package-lily-design.sh --output /tmp/LilyDesignKit-source.zip
#
# What goes in: the source, the overlay, the adapter, the manifest, the scripts and the docs, plus Lily's licence.
# What stays out: .git, .build, DerivedData, any .swiftpm state, and anything else a build or a machine left behind.
# Absolute paths are not written into the archive: every entry is relative to the kit's own folder.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
output=${here%/}/dist/LilyDesignKit-source.zip
while [[ $# -gt 0 ]]; do
    case $1 in
        --output) output=$2; shift 2 ;;
        -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "package-lily-design: unknown argument $1" >&2; exit 1 ;;
    esac
done

[[ -f $here/docs/extraction-manifest.json ]] \
    || { echo "package-lily-design: docs/extraction-manifest.json is missing; run scripts/extract-lily-design.sh first" >&2; exit 1; }
[[ -f $here/docs/adaptation-report.json ]] \
    || { echo "package-lily-design: docs/adaptation-report.json is missing; run scripts/adapt-lily-design.sh first" >&2; exit 1; }
[[ -d $here/Adapted/App/Sources ]] \
    || { echo "package-lily-design: Adapted/ is missing; run scripts/adapt-lily-design.sh first" >&2; exit 1; }
[[ -f $here/Integration/composition.json ]] \
    || { echo "package-lily-design: Integration/composition.json is missing" >&2; exit 1; }
[[ -f $here/Integration/LilyHostAdapter/LilyDesignBridge.swift ]] \
    || { echo "package-lily-design: the host adapter is missing" >&2; exit 1; }

mkdir -p "$(dirname "$output")"
rm -f "$output"

cd "$(dirname "$here")"
zip -q -r -X "$output" "$(basename "$here")" \
    -x '*/dist/*' \
    -x '*/.git/*' \
    -x '*/.build/*' \
    -x '*/.swiftpm/*' \
    -x '*/DerivedData/*' \
    -x '*/xcuserdata/*' \
    -x '*.xcuserstate' \
    -x '*/.DS_Store' \
    -x '*/build/*'

# Extracted once into a directory of its own, so the archive is known to unpack and to hold what it should.
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
unzip -q "$output" -d "$scratch"
for required in Package.swift README.md docs/extraction-manifest.json Overlay/App/Sources/NowPlaying/NowPlayingScreen.swift Integration/LilyHostAdapter/LilyDesignBridge.swift; do
    [[ -e $scratch/$(basename "$here")/$required ]] \
        || { echo "package-lily-design: the archive has no $required" >&2; exit 1; }
done

sha=$(shasum -a 256 "$output" | cut -d' ' -f1)
bytes=$(wc -c < "$output" | tr -d ' ')
printf '%s\n' "$sha  $(basename "$output")" > "$output.sha256"

echo "LilyDesignKit: $(basename "$output")"
echo "  $bytes bytes"
echo "  sha256 $sha"
echo "  unpacked and checked in $scratch (removed)"
