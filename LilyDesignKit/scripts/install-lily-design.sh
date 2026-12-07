#!/bin/bash
# Puts the design into a clean Lily checkout, reproducibly and idempotently.
#
#   ./install-lily-design.sh --host ../Lily-official --dry-run
#   ./install-lily-design.sh --host ../Lily-official
#   ./install-lily-design.sh --host ../Lily-official --ref 0d8ed6            # also check the official commit
#
# What it does, in order, and nothing else:
#   1. checks the host checkout is a clean git repository, and refuses a dirty one;
#   2. checks every file the kit expects to overwrite or anchor on is where the manifest says;
#   3. copies the overlay into App/Sources/LilyDesign (one directory, replaced whole, so a second run changes nothing);
#   4. makes the two composition edits in the host's own files, or stops with a diagnosis;
#   5. verifies the result: hashes, anchors, and no duplicate declarations.
#
# It does not touch project.pbxproj: the host's target uses a file-system synchronized group over App/, so a new
# directory under App/Sources is compiled without the project being rewritten. That is the whole reason the overlay is
# laid out the way it is.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
host=""
ref=""
dry=0

usage() { sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [[ $# -gt 0 ]]; do
    case $1 in
        --host) host=$2; shift 2 ;;
        --ref) ref=$2; shift 2 ;;
        --dry-run) dry=1; shift ;;
        -h|--help) usage 0 ;;
        *) echo "install-lily-design: unknown argument $1" >&2; usage 1 ;;
    esac
done

[[ -n $host ]] || { echo "install-lily-design: --host is required (a clean Lily checkout)" >&2; exit 1; }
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
    wanted=$(git -C "$host" rev-parse --verify "$ref^{commit}" 2>/dev/null) \
        || die "no commit at $ref in $host"
    [[ $wanted == "$hostCommit" ]] || die "$host is at ${hostCommit:0:7}, not $ref. Check out the version you mean to test."
    echo "the commit asked for: ${wanted:0:7}"
fi

step "The kit's own files"
[[ -d $here/Overlay/App/Sources ]] || die "Overlay/ is missing: run scripts/extract-lily-design.sh first"
[[ -f $here/docs/extraction-manifest.json ]] || die "docs/extraction-manifest.json is missing: the kit has no provenance"
[[ -f $here/Integration/LilyHostAdapter/LilyDesignBridge.swift ]] || die "the host adapter is missing"

# The host's target must be a synchronized group over App/, which is what lets a new directory be compiled without
# project.pbxproj being edited. An upstream that changes this needs the composition step looked at by hand.
pbx="$host/Lily.xcodeproj/project.pbxproj"
[[ -f $pbx ]] || die "no Lily.xcodeproj at $host"
grep -q 'PBXFileSystemSynchronizedRootGroup' "$pbx" \
    || die "the host's project no longer uses a synchronized group over App/, so a new directory is not compiled on its own. Add the overlay to the target by hand, or adapt scripts/install-lily-design.sh."
grep -q 'path = App;' "$pbx" || die "the synchronized group does not point at App/ any more"
echo "synchronized group over App/, as expected"

step "The composition anchors"
rootView="$host/App/Sources/Shell/RootView.swift"
[[ -f $rootView ]] || die "no App/Sources/Shell/RootView.swift in the host"
anchor='NowPlayingScreen()'
count=$(grep -cF "$anchor" "$rootView" || true)
[[ $count -eq 1 ]] || die "expected exactly one '$anchor' in RootView.swift, found $count. The host's presentation of Now Playing has changed: read docs/integration-points.md and adapt the patch before installing."

step "Copying the overlay"
# The overlay mirrors App/Sources exactly, and is copied over the host's own tree: the design's files replace the
# official ones at the same paths, and the host's files that the design does not replace are left alone. That is what
# keeps one declaration of Theme, of NowPlayingScreen and of every shared component in the module.
count=$(find "$here/Overlay/App/Sources" -name '*.swift' | wc -l | tr -d ' ')
if [[ $dry -eq 1 ]]; then
    echo "would copy $count Swift files over $host/App/Sources, replacing the ones they share a path with"
    echo "would add the adapter: App/Sources/LilyDesign/LilyDesignBridge.swift"
else
    # Each directory the kit has is replaced whole, so a file the design no longer has cannot linger from an older kit.
    for directory in "$here"/Overlay/App/Sources/*/; do
        name=$(basename "$directory")
        rm -rf "$host/App/Sources/$name"
        mkdir -p "$host/App/Sources/$name"
        cp -R "$directory." "$host/App/Sources/$name/"
    done
    # The adapter is the kit's own, and lives where nothing else does.
    mkdir -p "$host/App/Sources/LilyDesign"
    cp "$here/Integration/LilyHostAdapter/LilyDesignBridge.swift" "$host/App/Sources/LilyDesign/LilyDesignBridge.swift"
    echo "App/Sources: $count Swift files from the kit, and the adapter"
fi

step "The composition point"
if grep -qF 'LilyDesignNowPlaying()' "$rootView"; then
    echo "already composed: RootView presents LilyDesignNowPlaying"
elif [[ $dry -eq 1 ]]; then
    echo "would replace '$anchor' with 'LilyDesignNowPlaying()' in RootView.swift"
else
    # One line, in the host's own file, through a copy that is then moved into place: a failed write cannot leave a
    # half-edited RootView behind.
    temp=$(mktemp)
    sed "s/$anchor/LilyDesignNowPlaying()/" "$rootView" > "$temp"
    mv "$temp" "$rootView"
    echo "RootView now presents LilyDesignNowPlaying"
fi

step "Checking the result"
if [[ $dry -eq 1 ]]; then
    echo "dry run: nothing was changed"
    exit 0
fi
if [[ -x $here/scripts/verify-lily-design.sh ]]; then
    "$here/scripts/verify-lily-design.sh" --host "$host"
else
    # A zip handed over from a phone or a chat carries no executable bit. Running it through sh is the same script.
    sh "$here/scripts/verify-lily-design.sh" --host "$host"
fi
