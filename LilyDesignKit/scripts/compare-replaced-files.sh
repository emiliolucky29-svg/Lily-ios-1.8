#!/bin/bash
# What each replaced official file had that our version does not.
#
#   ./compare-replaced-files.sh --host ../Lily-official --out docs/replaced-files.json
#
# The installer replaces an official file at the same path when the design has one there. That is only safe if nothing
# official is lost, and this is the check: for every replaced file it reads the official version from the host's HEAD
# and the design's from the overlay, extracts the declarations each one makes, and reports the official ones our
# version does not declare.
#
# A declaration-level comparison, not a semantic one. It cannot see that a body changed, so it is a filter for a
# human review, not a replacement for it: every entry it prints is a place where the design may have dropped something
# the official app still needs.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
host=""
out=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --host) host=$2; shift 2 ;;
        --out) out=$2; shift 2 ;;
        -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "compare-replaced-files: unknown argument $1" >&2; exit 1 ;;
    esac
done
[[ -n $host ]] || { echo "compare-replaced-files: --host is required" >&2; exit 1; }
host=$(cd "$host" && pwd)
[[ -n $out ]] || out="$here/docs/replaced-files.json"
report="$host/.lilydesign/install-report.json"
[[ -f $report ]] || { echo "compare-replaced-files: no install report at $report: install first" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Every declaration a Swift file makes, as "kind name", with `private` ones marked so they can be told apart.
declarations() {
    perl -ne '
        s{//.*$}{};
        if (/^\s*(?:@[A-Za-z_]+(?:\([^)]*\))?\s+)*
             (?:(public|internal|private|fileprivate|open|package)\s+)?
             (?:(?:static|final|nonisolated|override|mutating|convenience|required|lazy|weak|unowned|@objc)\s+)*
             (func|var|let|case|struct|class|enum|protocol|typealias|init|subscript)\b
             \s*([A-Za-z_][A-Za-z0-9_]*)?/x) {
            my ($access, $kind, $name) = ($1 // "internal", $2, $3 // "");
            $name = "init" if $kind eq "init";
            print lc($kind) . " " . $name . ($access eq "private" || $access eq "fileprivate" ? " private" : "") . "\n"
              if length $name;
        }
    ' "$1" | sort -u
}

echo '{"replaced": [' > "$out"
first=1
totalMissing=0
while IFS=$'\t' read -r path officialHash; do
    [[ -z $path ]] && continue
    # The overlay's copy: the host's App/Sources/… maps back to the kit's Overlay/App/Sources/…
    overlayFile="$here/Overlay/$path"
    # The design's colours land beside the official theme, under their own name.
    [[ $path == App/Sources/Theme/DesignTheme.swift ]] && overlayFile="$here/Overlay/App/Sources/Theme/Theme.swift"
    [[ -f $overlayFile ]] || continue
    officialFile="$work/official.swift"
    git -C "$host" show "HEAD:$path" > "$officialFile" 2>/dev/null || continue

    declarations "$officialFile" > "$work/official.txt"
    declarations "$overlayFile" > "$work/ours.txt"
    # Names the official file declares and ours does not, ignoring the access marker for the match.
    missing=$(comm -23 <(sed 's/ private$//' "$work/official.txt" | sort -u) \
                       <(sed 's/ private$//' "$work/ours.txt" | sort -u) || true)
    count=$(printf '%s\n' "$missing" | grep -c . || true)
    totalMissing=$((totalMissing + count))

    officialLines=$(wc -l < "$officialFile" | tr -d ' ')
    ourLines=$(wc -l < "$overlayFile" | tr -d ' ')
    [[ $first -eq 1 ]] || printf ',\n' >> "$out"
    first=0
    printf '  {"path": "%s", "officialSha256": "%s", "officialLines": %s, "designLines": %s, "missingCount": %s, "missing": [' \
        "$path" "$officialHash" "$officialLines" "$ourLines" "$count" >> "$out"
    printf '%s\n' "$missing" | grep . | jq -Rsc 'split("\n") | map(select(length > 0))' >> "$out"
    printf ']}' >> "$out"

    if [[ $count -gt 0 ]]; then
        printf '\n%s: %s declaration(s) the official file has and ours does not\n' "$path" "$count"
        printf '%s\n' "$missing" | grep . | sed 's/^/    /'
    fi
done < <(jq -r '.replacedFiles[] | [.path, .officialSha256] | @tsv' "$report")

printf '\n],\n"totalMissing": %s,\n"hostCommit": "%s",\n' "$totalMissing" "$(git -C "$host" rev-parse HEAD)" >> "$out"
printf '"note": "A declaration-level comparison of each replaced official file against the design'"'"'s version. It cannot see a changed body: every entry is a place to review by hand."\n}\n' >> "$out"

echo
echo "compare-replaced-files: $totalMissing declaration(s) across the replaced files, in $out"
