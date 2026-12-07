#!/bin/bash
# Every one of the design's files, from the checkpoint to where it ends up, with the reason for any that
# is not installed and what stands in for it.
#
#   ./inventory-files.sh --host ../Lily-official
#   ./inventory-files.sh --host ../Lily-official --out docs/file-inventory.json
#
# Needs an installed host, because the installed files' hashes come from the install's own report.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
host=""
out="$here/docs/file-inventory.json"
while [[ $# -gt 0 ]]; do
    case $1 in
        --host) host=$2; shift 2 ;;
        --out) out=$2; shift 2 ;;
        -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "inventory-files: unknown argument $1" >&2; exit 1 ;;
    esac
done
[[ -n $host ]] || { echo "inventory-files: --host is required" >&2; exit 1; }
host=$(cd "$host" && pwd)
[[ -f $host/.lilydesign/install-report.json ]] \
    || { echo "inventory-files: nothing is installed in $host" >&2; exit 1; }

exec python3 "$here/scripts/lib/inventory_files.py" "$here" "$host" "$out"
