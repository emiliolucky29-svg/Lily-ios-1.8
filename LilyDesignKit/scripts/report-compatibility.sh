#!/bin/bash
# The compatibility report: what was tested, against which commits, and what the result was.
#
#   ./report-compatibility.sh --host ../Lily-official --out report.json \
#       --design 0d9bbf8 --upstream <sha> --kit <sha> --tests passed --build passed
#
# Written from what the caller actually observed. Every field it is given is recorded as given; nothing is assumed to
# have passed. `docs/compatibility.json` in the kit is the checked-in record, and this is what a run produces.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
host=""; out=""; design=""; upstream=""; kit=""; tests="not run"; build="not run"; ipa=""; note=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --host) host=$2; shift 2 ;;
        --out) out=$2; shift 2 ;;
        --design) design=$2; shift 2 ;;
        --upstream) upstream=$2; shift 2 ;;
        --kit) kit=$2; shift 2 ;;
        --tests) tests=$2; shift 2 ;;
        --build) build=$2; shift 2 ;;
        --ipa) ipa=$2; shift 2 ;;
        --note) note=$2; shift 2 ;;
        -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "report-compatibility: unknown argument $1" >&2; exit 1 ;;
    esac
done
[[ -n $out ]] || { echo "report-compatibility: --out is required" >&2; exit 1; }

installed='{}'
if [[ -n $host && -f $host/.lilydesign/install-report.json ]]; then
    installed=$(cat "$host/.lilydesign/install-report.json")
fi

extracted='{}'
if [[ -f $here/docs/extraction-manifest.json ]]; then
    extracted=$(jq '{designSource: .designSource, files: (.files | length)}' "$here/docs/extraction-manifest.json")
fi

jq -n \
    --arg kitVersion "$(sed -n 's/.*"kitVersion": "\([^"]*\)".*/\1/p' "$here/docs/compatibility.json" | head -1)" \
    --arg design "$design" \
    --arg upstream "$upstream" \
    --arg kit "$kit" \
    --arg tests "$tests" \
    --arg build "$build" \
    --arg ipa "$ipa" \
    --arg note "$note" \
    --arg date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson extracted "$extracted" \
    --argjson installed "$installed" \
    '{
        kit: "LilyDesign", kitVersion: $kitVersion, reportedAt: $date,
        designSourceCommit: $design,
        upstreamCommit: $upstream,
        kitCommit: $kit,
        extraction: $extracted,
        installation: {
            hostCommit: ($installed.hostCommit // null),
            replacedOfficialFiles: ($installed.replacedCount // 0),
            addedFiles: ($installed.addedCount // 0),
            replaced: ($installed.replacedFiles // [])
        },
        results: { tests: $tests, build: $build, ipa: (if $ipa == "" then null else $ipa end) },
        note: $note,
        legend: {
            "replaced": "an official file at the same path was overwritten by the design's; its official SHA-256 is recorded so what it contained can be recovered",
            "added": "a file the official version does not have"
        }
    }' > "$out"

echo "report-compatibility: wrote $out"
