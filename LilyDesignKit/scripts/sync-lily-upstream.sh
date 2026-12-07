#!/bin/bash
# What changed in the official app between the commit the kit was tested against and the one you are moving to.
#
#   ./sync-lily-upstream.sh --host ../Lily-official --from 0d8ed6 --to origin/main
#
# It changes nothing. It prints, for the files the design actually reads, what moved, so the review in
# docs/update-guide.md step 7 has somewhere to start. A file it cannot find at either end is reported, not skipped:
# a rename is exactly the change that breaks a composition point.
set -euo pipefail

host=""
from=""
to="HEAD"
while [[ $# -gt 0 ]]; do
    case $1 in
        --host) host=$2; shift 2 ;;
        --from) from=$2; shift 2 ;;
        --to) to=$2; shift 2 ;;
        -h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "sync-lily-upstream: unknown argument $1" >&2; exit 1 ;;
    esac
done
[[ -n $host && -n $from ]] || { echo "sync-lily-upstream: --host and --from are required" >&2; exit 1; }
host=$(cd "$host" && pwd)

fromCommit=$(git -C "$host" rev-parse --verify "$from^{commit}") || { echo "sync-lily-upstream: no commit at $from" >&2; exit 1; }
toCommit=$(git -C "$host" rev-parse --verify "$to^{commit}") || { echo "sync-lily-upstream: no commit at $to" >&2; exit 1; }

echo "From ${fromCommit:0:12} to ${toCommit:0:12}"
echo

# The host's files the design's views and the composition point depend on. A change to any of them is a change the
# design has to be looked at for, whether or not it still compiles.
watched=(
    "App/Sources/Shell/RootView.swift"
    "App/Sources/AppModel.swift"
    "App/Sources/AppModel+Actions.swift"
    "App/Sources/AppModel+Pages.swift"
    "App/Sources/AppModel+Library.swift"
    "App/Sources/AppModel+PlaylistEdits.swift"
    "App/Sources/Pages/PageScreen.swift"
    "App/Sources/Pages/PageModel.swift"
    "App/Sources/Pages/PageHeaderView.swift"
    "App/Sources/Pages/PageContent.swift"
    "Packages/YTMKit/Sources/YTMPlayback/Player/PlayerController.swift"
    "Packages/YTMKit/Sources/YTMPlayback/Player/PlayerController+Transport.swift"
    "Packages/YTMKit/Sources/YTMPlayback/Player/PlayerController+QueueEdits.swift"
    "Packages/YTMKit/Sources/YTMPlayback/Player/PlayerController+Settings.swift"
    "Packages/YTMKit/Sources/YTMPlayback/Player/PlayerController+SleepTimer.swift"
    "Packages/YTMKit/Sources/YTMPlayback/Player/LyricsState.swift"
    "Packages/YTMKit/Sources/YTMPlayback/Queue/Queue.swift"
    "Packages/YTMKit/Sources/YTMCore/Models/Models.swift"
    "Packages/YTMKit/Sources/YTMCore/Models/Page.swift"
    "Packages/YTMKit/Sources/YTMCore/Persistence/Settings.swift"
    "Packages/YTMKit/Sources/YTMCore/Images/ArtworkPalette.swift"
    "Packages/YTMKit/Sources/YTMCore/Images/ImagePipeline.swift"
    "Lily.xcodeproj/project.pbxproj"
)

changed=0
for path in "${watched[@]}"; do
    if ! git -C "$host" cat-file -e "$fromCommit:$path" 2>/dev/null; then
        echo "GONE    $path  (not at ${fromCommit:0:7})"
        changed=$((changed + 1))
        continue
    fi
    if ! git -C "$host" cat-file -e "$toCommit:$path" 2>/dev/null; then
        echo "GONE    $path  (not at ${toCommit:0:7}: renamed or removed)"
        changed=$((changed + 1))
        continue
    fi
    if ! git -C "$host" diff --quiet "$fromCommit" "$toCommit" -- "$path"; then
        stat=$(git -C "$host" diff --stat "$fromCommit" "$toCommit" -- "$path" | tail -1 | sed 's/^ *//')
        echo "CHANGED $path  ($stat)"
        changed=$((changed + 1))
    fi
done

echo
if [[ $changed -eq 0 ]]; then
    echo "Nothing the design reads changed. The kit still applies."
else
    echo "$changed file(s) the design reads changed. Review each against docs/feature-coverage.json before approving"
    echo "the update: a new capability compiles and stays invisible, so the compiler is not the check."
fi

# Everything else that moved, for context, without pretending to judge it.
echo
echo "All changed files:"
git -C "$host" diff --stat "$fromCommit" "$toCommit" | tail -1
