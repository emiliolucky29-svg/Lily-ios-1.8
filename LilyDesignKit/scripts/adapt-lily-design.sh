#!/bin/bash
# The mechanical adaptation of the design's source, written to a tree of its own.
#
#   ./adapt-lily-design.sh            # writes Adapted/ from Overlay/, and reports what it changed
#   ./adapt-lily-design.sh --check    # only reports whether Adapted/ is what Overlay/ adapts to
#
# Why it exists
# -------------
# Overlay/ is the design's own bytes, straight out of the checkpoint, and it is never edited. The design's files were
# written as a replacement for the whole app: their types carry the names the official files carry (`Theme`,
# `NowPlayingScreen`, `PlayerBar`, `PageScreen`, `LibraryScreen`, `TrackRow`, `Metrics`, `Icons`…). Compiled beside
# the official sources — which is what an install into a current Lily has to do — those names collide, and replacing
# the official files to make room for them is how the 0.2.0 kit silently took official code out of the build.
#
# So each type the design declares at the top level of a file is given the design's own prefix, mechanically:
#
#   struct Theme            ->  struct DesignTheme
#   struct NowPlayingScreen ->  struct DesignNowPlayingScreen
#   \.theme                 ->  \.designTheme
#
# Nothing else changes: no layout, no animation, no gesture, no colour, no number, no member. A name is a name.
#
# The work is done by scripts/lib/adapt_overlay.py, on Swift tokens rather than on text, so a name inside a string or
# a comment is left alone; and the report it writes (docs/design-diff.md's machine half) names every file, every name
# it replaced and every symbol it removed, so the difference between Overlay/ and Adapted/ is auditable.
#
# Overlay/ and Adapted/ are two trees, never one: the immutable extraction stays the checkpoint's bytes.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
overlay="$here/Overlay"
adapted="$here/Adapted"
report="$here/docs/adaptation-report.json"
check=0
[[ ${1:-} == --check ]] && check=1

[[ -d $overlay/App/Sources ]] \
    || { echo "adapt-lily-design: Overlay/App/Sources is missing; run extract-lily-design.sh first" >&2; exit 1; }
command -v python3 > /dev/null || { echo "adapt-lily-design: python3 is required" >&2; exit 1; }

if [[ $check -eq 1 ]]; then
    [[ -d $adapted/App/Sources ]] \
        || { echo "adapt-lily-design: Adapted/ is missing: run adapt-lily-design.sh" >&2; exit 1; }
    scratch=$(mktemp -d)
    trap 'rm -rf "$scratch"' EXIT
    python3 "$here/scripts/lib/adapt_overlay.py" "$overlay/App/Sources" "$scratch/App/Sources" "$scratch/report.json" > /dev/null
    if diff -r -q "$scratch/App/Sources" "$adapted/App/Sources" > /dev/null 2>&1; then
        echo "adapt-lily-design: Adapted/ is exactly what Overlay/ adapts to"
        exit 0
    fi
    diff -r -u "$scratch/App/Sources" "$adapted/App/Sources" | head -60 >&2 || true
    echo "adapt-lily-design: Adapted/ is not what Overlay/ adapts to; run adapt-lily-design.sh" >&2
    exit 1
fi

# Written into a directory of its own and moved into place, so a failed run never leaves half an adaptation behind.
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
python3 "$here/scripts/lib/adapt_overlay.py" "$overlay/App/Sources" "$staging/App/Sources" "$staging/report.json"
mkdir -p "$here/docs"
cp "$staging/report.json" "$report"
rm -rf "$adapted"
mkdir -p "$adapted/App"
mv "$staging/App/Sources" "$adapted/App/Sources"

echo "adapt-lily-design: Overlay/ is untouched; Adapted/ holds the design's names"
echo "  every name it replaced, and every symbol it removed, is in docs/adaptation-report.json"
