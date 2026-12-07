#!/bin/bash
# The one adaptation the design needs, applied mechanically.
#
#   ./adapt-lily-design.sh            # rewrites the overlay in place
#   ./adapt-lily-design.sh --check    # only reports whether it has been applied
#
# Why it exists
# -------------
# The design's views read a `Theme` with two members the official one does not have — `home` and
# `init(album: AlbumPalette)` — and read it from `\.theme`. The official `Theme` has members ours does not
# (`accentGradient`, `greetingGradient`, `accentBlend`, `titleShade`), which official Home, Search and Settings use.
# So the two cannot be one type in one module, and replacing the official file would break those screens.
#
# The answer is a distinct name, which is a mechanical rename, not a redesign:
#
#   Theme        -> DesignTheme        the design's own colours, beside the official ones
#   \.theme      -> \.designTheme      its environment key, beside the official `\.theme`
#
# and the removal of the two extensions our copy of the theme file repeats, because the official file already
# declares them in the same module (`RGB.white`/`.black`/`mixed`/`darker` and `Color.init(rgb:)`).
#
# The overlay is copied from the checkpoint byte for byte first, and this runs on that copy, so the checkpoint stays
# provably the app's own bytes and every difference from it is this script and nothing else.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
overlay="$here/Overlay/App/Sources"
check=0
[[ ${1:-} == --check ]] && check=1

[[ -d $overlay ]] || { echo "adapt-lily-design: Overlay/ is missing; run extract-lily-design.sh first" >&2; exit 1; }

changed=0
pending=0
while IFS= read -r -d '' file; do
    # A file that still declares or reads the bare name has not been adapted.
    if grep -qE '(^|[^A-Za-z])Theme([^A-Za-z]|$)|\\\.theme([^A-Za-z]|$)' "$file"; then
        pending=$((pending + 1))
        if [[ $check -eq 1 ]]; then
            echo "  not adapted: ${file#"$here"/}"
            continue
        fi
        # `Theme` as a whole word, but not `DesignTheme` and not the `theme` value itself.
        perl -0pi -e 's/(?<![A-Za-z0-9_])Theme(?![A-Za-z0-9_])/DesignTheme/g' "$file"
        # The environment key, which is lowercase.
        perl -0pi -e 's/\\\.theme(?![A-Za-z0-9_])/\\\\.designTheme/g' "$file"
        changed=$((changed + 1))
    fi
done < <(find "$overlay" -name '*.swift' -print0)

if [[ $check -eq 1 ]]; then
    if [[ $pending -eq 0 ]]; then
        echo "adapt-lily-design: the overlay carries the design's own names"
        exit 0
    fi
    echo "adapt-lily-design: $pending file(s) still use the shared names"
    exit 1
fi

# The theme file's repeated extensions: the official Theme.swift declares both, in the same module.
themeFile="$overlay/Theme/Theme.swift"
if [[ -f $themeFile ]]; then
    if grep -q 'nonisolated extension RGB' "$themeFile"; then
        # Everything from the RGB extension to the end is the official file's own, and is removed here rather than
        # declared twice.
        awk '/^nonisolated extension RGB \{/ { exit } { print }' "$themeFile" > "$themeFile.trimmed"
        mv "$themeFile.trimmed" "$themeFile"
        echo "adapt-lily-design: removed the RGB and Color extensions the official Theme.swift already declares"
    fi
    # Its environment key, under the design's own name.
    if grep -q '@Entry var theme' "$themeFile"; then
        perl -0pi -e 's/\@Entry var theme = /\@Entry var designTheme = /' "$themeFile"
        echo "adapt-lily-design: the design's environment key is now \\.designTheme"
    fi
fi

echo "adapt-lily-design: $changed file(s) now use DesignTheme and \\.designTheme"
echo "  nothing else was touched: no layout, no animation, no gesture, no number"
