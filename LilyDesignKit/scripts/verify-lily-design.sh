#!/bin/bash
# Checks that an installed kit is the kit, and that the host still says what it said.
#
#   ./verify-lily-design.sh --host ../Lily-official
#
# Every check runs, and every failure is printed: one run says everything that is wrong
# rather than only the first thing. It compares the host with the final output the install
# recorded in .lilydesign/install-report.json — not the overlay's untransformed input, and
# not a direct file comparison across two different transformations.
#
# It checks: every added file is the one the plan wrote; no official file changed outside
# the composition points; every composition point holds the design's view exactly once where
# the design says, with the host's own call gone; and no path outside the plan changed at
# all, read from git status --porcelain=v1 -z with the NUL-separated form, so a path with a
# space and a rename both survive.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
host=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --host) host=$2; shift 2 ;;
        -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "verify-lily-design: unknown argument $1" >&2; exit 1 ;;
    esac
done
[[ -n $host ]] || { echo "verify-lily-design: --host is required" >&2; exit 1; }
command -v python3 > /dev/null || { echo "verify-lily-design: python3 is required" >&2; exit 1; }

exec python3 "$here/scripts/lib/install_plan.py" verify --host "$host"
