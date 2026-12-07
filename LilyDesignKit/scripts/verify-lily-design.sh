#!/bin/bash
# Checks that an installed kit is the kit, and that the host still says what it said.
#
#   ./verify-lily-design.sh --host ../Lily-official
#
# Every check fails loudly and stops nothing else: the script reports all of them, then exits non-zero if any failed,
# so one run says everything that is wrong rather than only the first thing.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
host=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --host) host=$2; shift 2 ;;
        -h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "verify-lily-design: unknown argument $1" >&2; exit 1 ;;
    esac
done
[[ -n $host ]] || { echo "verify-lily-design: --host is required" >&2; exit 1; }
host=$(cd "$host" && pwd)

failures=0
pass() { printf '  ok    %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; failures=$((failures + 1)); }

destination="$host/App/Sources/LilyDesign"

echo "== The overlay is the kit's"
missing=0
differing=0
count=0
while IFS= read -r -d '' file; do
    relative=${file#"$here/Overlay/App/Sources"/}
    count=$((count + 1))
    if [[ ! -f $host/App/Sources/$relative ]]; then
        fail "$relative is missing from the host"
        missing=$((missing + 1))
        continue
    fi
    if ! cmp -s "$file" "$host/App/Sources/$relative"; then
        fail "$relative differs from the kit"
        differing=$((differing + 1))
    fi
done < <(find "$here/Overlay/App/Sources" -name '*.swift' -print0)
[[ $missing -eq 0 && $differing -eq 0 ]] && pass "$count Swift files, each the kit's byte for byte"

adapter="$host/App/Sources/LilyDesign/LilyDesignBridge.swift"
if [[ -f $adapter ]] && cmp -s "$adapter" "$here/Integration/LilyHostAdapter/LilyDesignBridge.swift"; then
    pass "the host adapter is installed and unedited"
else
    fail "the host adapter is missing or edited"
fi

echo "== The provenance record"
manifest="$here/docs/extraction-manifest.json"
if [[ -f $manifest ]]; then
    files=$(grep -c '"source"' "$manifest" || true)
    pass "docs/extraction-manifest.json names $files source files"
else
    fail "docs/extraction-manifest.json is missing"
fi

echo "== The composition points"
rootView="$host/App/Sources/Shell/RootView.swift"
if grep -qF 'LilyDesignNowPlaying()' "$rootView"; then
    pass "RootView presents LilyDesignNowPlaying"
else
    fail "RootView does not present LilyDesignNowPlaying: the composition point is gone"
fi
if [[ $(grep -cF 'NowPlayingScreen()' "$rootView" || true) -eq 0 ]]; then
    pass "the host's own NowPlayingScreen is no longer presented twice"
else
    fail "both NowPlayingScreen() and LilyDesignNowPlaying() are presented"
fi
if [[ -f $destination/LilyDesign/LilyDesignBridge.swift ]] || [[ -f $adapter ]]; then
    pass "the composition point's adapter is in place"
else
    fail "the host adapter is missing"
fi

echo "== No declaration is made twice"
# Two types of one name in one module is a compile error, and it is what a half-finished overlay looks like. Read from
# the host's whole App tree, which is the module the overlay joins.
duplicates=$(find "$host/App/Sources" -name '*.swift' -print0 \
    | xargs -0 grep -hoE '^(public |internal |private |fileprivate )?(final |nonisolated )?(struct|class|enum|protocol|actor|extension) [A-Za-z_][A-Za-z0-9_]*' \
    | sed -E 's/.*(struct|class|enum|protocol|actor|extension) //' \
    | sort | uniq -d || true)
if [[ -z $duplicates ]]; then
    pass "no type is declared twice in the app target"
else
    # An extension is meant to repeat its type's name, so only a doubled declaration is a failure.
    echo "$duplicates" | sed 's/^/        /' >&2
    fail "these names are declared more than once, which may be an extension or may be a duplicate: $(echo "$duplicates" | tr '\n' ' ')"
fi

echo "== The host's own files are otherwise untouched"
# Only the directories the kit replaces, and RootView's one composition line, may differ from HEAD.
changed=$(git -C "$host" status --porcelain \
    | grep -vE '(App/Sources/(Theme|Components|NowPlaying|Pages|Library|LilyDesign)/|App/Sources/Shell/RootView\.swift)' || true)
if [[ -z $changed ]]; then
    pass "only the design's own directories and RootView's composition point changed"
else
    printf '%s\n' "$changed" >&2
    fail "the install changed files it should not have"
fi

echo
if [[ $failures -eq 0 ]]; then
    echo "verify-lily-design: all checks passed"
else
    echo "verify-lily-design: $failures check(s) failed"
    exit 1
fi
