#!/bin/bash
# Puts the design into a Lily checkout, in one transaction, and writes down exactly what it did.
#
#   ./install-lily-design.sh --host ../Lily-official --dry-run
#   ./install-lily-design.sh --host ../Lily-official --dry-run --plan-out /tmp/lilydesign-plan.json
#   ./install-lily-design.sh --host ../Lily-official
#   ./install-lily-design.sh --host ../Lily-official --verify
#   ./install-lily-design.sh --host ../Lily-official --uninstall
#
# What it does, as opposed to what 0.2.0 did
# ------------------------------------------
# 0.2.0 replaced an official file wherever the overlay had one at the same path: 46 official
# files were taken out of the build and the design's older version of them put in their place.
# That is gone. The design's files are added under App/Sources/LilyDesign, each with the design's
# own type names (`DesignTheme`, `DesignNowPlayingScreen`, `DesignPageScreen`…), and the only
# official files written are the ones Integration/composition.json names, each through an anchor that
# must be present exactly as often as it says.
#
# The work itself is in scripts/lib/install_plan.py, which is where the rules are: nothing is
# written until every check has passed, every file is staged and hashed first, a failure while
# writing puts back what was already written, a dry run writes nothing, and a second run recognises
# its own install and changes nothing.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
host=""
dry=0
plan_out=""
command="plan"

while [[ $# -gt 0 ]]; do
    case $1 in
        --host) host=$2; shift 2 ;;
        --dry-run) dry=1; shift ;;
        --plan-out) plan_out=$2; shift 2 ;;
        --verify)
            [[ $command == plan ]] || { echo "install-lily-design: --verify and --uninstall together make no sense" >&2; exit 1; }
            command=verify; shift ;;
        --uninstall) command=uninstall; shift ;;
        -h|--help) sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "install-lily-design: unknown argument $1" >&2; exit 1 ;;
    esac
done

[[ -n $host ]] || { echo "install-lily-design: --host is required (a Lily checkout)" >&2; exit 1; }
command -v python3 > /dev/null || { echo "install-lily-design: python3 is required; Xcode's tools provide it" >&2; exit 1; }

arguments=("$command" --host "$host")
[[ -n $plan_out ]] && arguments+=(--plan-out "$plan_out")
if [[ $command == plan && $dry -eq 0 ]]; then
    arguments+=(apply)
fi

echo "install-lily-design: the kit is $(shasum -a 256 "$here/docs/extraction-manifest.json" 2>/dev/null | cut -c1-12)…"
exec python3 "$here/scripts/lib/install_plan.py" "${arguments[@]}"
