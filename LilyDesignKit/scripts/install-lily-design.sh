#!/bin/bash
# Puts the design into a Lily checkout, reproducibly and idempotently, without deleting anything official.
#
#   ./install-lily-design.sh --host ../Lily-official --dry-run
#   ./install-lily-design.sh --host ../Lily-official
#
# The kit's overlay mirrors App/Sources. Each file is handled one of two ways, decided against the host as it is:
#
#   replace   the host has a file at that path, so ours takes its place: the type it declares is one we redesigned.
#   add       the host has nothing there, so ours is a new file and nothing official moves.
#
# No directory is ever removed, and no official file outside those two cases is touched. Both lists are written to
# .lilydesign/install-report.json, which names every replaced official file so its lost features can be reviewed —
# docs/feature-coverage.json is the record of what the design does about them.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
host=""
ref=""
dry=0
allow_missing=0

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [[ $# -gt 0 ]]; do
    case $1 in
        --host) host=$2; shift 2 ;;
        --ref) ref=$2; shift 2 ;;
        --dry-run) dry=1; shift ;;
        # For an official version older than a file the design expects: a missing host file is then only news.
        --allow-missing-host-files) allow_missing=1; shift ;;
        -h|--help) usage 0 ;;
        *) echo "install-lily-design: unknown argument $1" >&2; usage 1 ;;
    esac
done

[[ -n $host ]] || { echo "install-lily-design: --host is required (a Lily checkout)" >&2; exit 1; }
host=$(cd "$host" && pwd)
git -C "$host" rev-parse --git-dir > /dev/null 2>&1 \
    || { echo "install-lily-design: $host is not a git repository" >&2; exit 1; }

step() { printf '\n== %s\n' "$*"; }
die() { printf 'install-lily-design: %s\n' "$*" >&2; exit 1; }

step "The host checkout"
if [[ -n $(git -C "$host" status --porcelain) ]]; then
    git -C "$host" status --short >&2
    die "$host has changes of its own. Commit or stash them first: the kit will not install over work in progress."
fi
hostCommit=$(git -C "$host" rev-parse HEAD)
echo "clean, at ${hostCommit:0:7}"
if [[ -n $ref ]]; then
    wanted=$(git -C "$host" rev-parse --verify "$ref^{commit}" 2>/dev/null) || die "no commit at $ref in $host"
    [[ $wanted == "$hostCommit" ]] || die "$host is at ${hostCommit:0:7}, not $ref. Check out the version you mean to test."
fi

step "The kit's own files"
[[ -d $here/Overlay/App/Sources ]] || die "Overlay/ is missing: run scripts/extract-lily-design.sh first"
[[ -f $here/docs/extraction-manifest.json ]] || die "docs/extraction-manifest.json is missing: the kit has no provenance"
[[ -f $here/Integration/LilyHostAdapter/LilyDesignBridge.swift ]] || die "the host adapter is missing"

# The design's colours get their own name, so the official Theme keeps every member upstream gives it. Idempotent:
# a second run finds nothing to do.
if ! sh "$here/scripts/adapt-lily-design.sh" --check > /dev/null 2>&1; then
    [[ $dry -eq 1 ]] && echo "would adapt the overlay to DesignTheme" || sh "$here/scripts/adapt-lily-design.sh"
fi

# The host's target must compile App/ as a synchronized group, which is what lets new files be compiled without the
# project being edited. An upstream that changes this needs the composition step looked at by hand.
pbx="$host/Lily.xcodeproj/project.pbxproj"
[[ -f $pbx ]] || die "no Lily.xcodeproj at $host"
grep -q 'PBXFileSystemSynchronizedRootGroup' "$pbx" \
    || die "the host's project no longer uses a synchronized group over App/, so a new file is not compiled on its own. Add the overlay to the target by hand."
grep -q 'path = App;' "$pbx" || die "the synchronized group does not point at App/ any more"
echo "synchronized group over App/, as expected"

step "The composition anchors"
rootView="$host/App/Sources/Shell/RootView.swift"
[[ -f $rootView ]] || die "no App/Sources/Shell/RootView.swift in the host"
anchor='NowPlayingScreen()'
count=$(grep -cF "$anchor" "$rootView" || true)
[[ $count -eq 1 ]] || die "expected exactly one '$anchor' in RootView.swift, found $count. The host's presentation of Now Playing has changed: read docs/integration-points.md."

step "Sorting the overlay against the host"
report="$host/.lilydesign/install-report.json"
mkdir -p "$(dirname "$report")"
replaced=$(mktemp); added=$(mktemp); kept=$(mktemp)
trap 'rm -f "$replaced" "$added" "$kept"' EXIT
printf '[\n' > "$report"
first=1

while IFS= read -r -d '' file; do
    relative=${file#"$here/Overlay/App/Sources"/}
    # The design's colours live beside the official ones rather than over them: the official Theme has members ours
    # does not (`accentGradient`, `greetingGradient`, `accentBlend`, `titleShade`), which official Home, Search and
    # Settings use. The type is `DesignTheme`, and the file is its own.
    [[ $relative == Theme/Theme.swift ]] && relative=Theme/DesignTheme.swift
    destination="$host/App/Sources/$relative"
    kind=add
    if [[ -e $destination ]]; then
        kind=replace
        # The official file's own hash, so the report says exactly what was taken out.
        official=$(git -C "$host" show "HEAD:App/Sources/$relative" 2>/dev/null | shasum -a 256 | cut -d' ' -f1 || echo "untracked")
        printf '%s\t%s\n' "$relative" "$official" >> "$replaced"
    else
        printf '%s\n' "$relative" >> "$added"
    fi
    if [[ $dry -eq 0 ]]; then
        mkdir -p "$(dirname "$destination")"
        cp "$file" "$destination"
    fi
    if [[ $kind == replace ]]; then
        [[ $first -eq 1 ]] || printf ',\n' >> "$report"
        first=0
        printf '    {"path": "App/Sources/%s", "kind": "replace", "officialSha256": "%s"}' "$relative" "$official" >> "$report"
    fi
done < <(find "$here/Overlay/App/Sources" -name '*.swift' -print0)

# The adapter, in a directory of its own.
mkdir -p "$host/App/Sources/LilyDesign" 2>/dev/null || true
if [[ $dry -eq 0 ]]; then
    cp "$here/Integration/LilyHostAdapter/LilyDesignBridge.swift" "$host/App/Sources/LilyDesign/LilyDesignBridge.swift"
fi

replaceCount=$(wc -l < "$replaced" | tr -d ' ')
addCount=$(wc -l < "$added" | tr -d ' ')
printf '\n  ],\n  "designSource": ' >> "$report"
shasum -a 256 "$here/docs/extraction-manifest.json" | cut -d' ' -f1 | sed 's/.*/"&"/' >> "$report"
printf ',\n  "hostCommit": "%s",\n  "replacedCount": %s,\n  "addedCount": %s\n}\n' "$hostCommit" "$replaceCount" "$addCount" >> "$report"

# The array above is the replaced files; these say how many of each there were.
perl -0pi -e 's/^\[\n/{\n  "replacedFiles": [\n/' "$report"

echo "$replaceCount official files are replaced, $addCount are new"
if [[ $replaceCount -gt 0 ]]; then
    echo "  replaced (their official versions are named in .lilydesign/install-report.json):"
    cut -f1 "$replaced" | sed 's/^/    /'
fi
if [[ -n $(cut -f1 "$added") ]]; then
    echo "  added:"
    cut -f1 "$added" | head -20 | sed 's/^/    /'
    [[ $addCount -gt 20 ]] && echo "    … and $((addCount - 20)) more"
fi

step "The composition points"
# 1. RootView presents the design's player.
if grep -qF 'LilyDesignNowPlaying()' "$rootView"; then
    echo "already composed: RootView presents LilyDesignNowPlaying"
elif [[ $dry -eq 1 ]]; then
    echo "would replace '$anchor' with 'LilyDesignNowPlaying()' in RootView.swift"
else
    temp=$(mktemp)
    sed "s/$anchor/LilyDesignNowPlaying()/" "$rootView" > "$temp"
    mv "$temp" "$rootView"
    echo "RootView now presents LilyDesignNowPlaying"
fi

# 2. PageBody hands its model to the registry, so the page actions edit the page on screen.
pageScreen="$host/App/Sources/Pages/PageScreen.swift"
[[ -f $pageScreen ]] || die "no App/Sources/Pages/PageScreen.swift in the host: the page actions have nowhere to register"
if grep -qF 'LilyDesignPageRegistry.register' "$pageScreen"; then
    echo "already composed: PageBody registers its model"
elif [[ $dry -eq 1 ]]; then
    echo "would add LilyDesignPageRegistry.register(model, for: route) to PageBody"
else
    # Anchored on the last modifier of PageBody's body, which the patch file names. A missing anchor stops the
    # install rather than putting the line somewhere it does not belong.
    patchAnchor='.onChange(of: route.listsPlaylists ? app.playlistsAdded : 0) { model.adoptCached(in: app) }'
    count=$(grep -cF "$patchAnchor" "$pageScreen" || true)
    [[ $count -eq 1 ]] || die "expected exactly one PageBody anchor in PageScreen.swift, found $count. Read docs/integration-points.md before installing."
    temp=$(mktemp)
    awk -v anchor="$patchAnchor" '
        { print }
        index($0, anchor) && !done {
            print "        // The design\x27s page actions edit the model this screen is showing, not a second one."
            print "        .onAppear { LilyDesignPageRegistry.register(model, for: route) }"
            done = 1
        }
    ' "$pageScreen" > "$temp"
    grep -qF 'LilyDesignPageRegistry.register' "$temp" || die "the patch did not apply; nothing was changed"
    mv "$temp" "$pageScreen"
    echo "PageBody now registers its model"
fi

step "Checking the result"
if [[ $dry -eq 1 ]]; then
    echo "dry run: nothing was changed"
    exit 0
fi
if [[ -x $here/scripts/verify-lily-design.sh ]]; then
    "$here/scripts/verify-lily-design.sh" --host "$host"
else
    sh "$here/scripts/verify-lily-design.sh" --host "$host"
fi
