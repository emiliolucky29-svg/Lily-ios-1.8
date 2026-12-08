#!/bin/bash
# Records one run's result on a branch of this repository, without replacing what other runs recorded there.
#
#   RECORD_GIT_REMOTE=https://x-access-token:…@github.com/owner/repo.git \
#     ./record-on-branch.sh --file provisional.json --branch lilydesign-delivery --message "Provisional kit for …"
#
# raw.githubusercontent.com serves that branch to anyone, with no account, so a run's result can be read even when
# the run's page cannot. The branch is fetched and added to, never force-pushed: a push rejected because another
# run got there first is retried on the newer branch, and a file an earlier run wrote stays where it is. (Both the
# kit and the delivery used to force-push a branch holding one file, so each run took the last run's record away.)
set -uo pipefail

file=""
branch=""
message=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --file) file=$2; shift 2 ;;
        --branch) branch=$2; shift 2 ;;
        --message) message=$2; shift 2 ;;
        -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "record-on-branch: unknown argument $1" >&2; exit 1 ;;
    esac
done

if [[ ! -s $file || -z $branch || -z ${RECORD_GIT_REMOTE:-} ]]; then
    echo "record-on-branch: a file, a branch and RECORD_GIT_REMOTE are required" >&2
    exit 1
fi

name=$(basename "$file")
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cd "$scratch" || exit 1
git init --quiet
git config user.name "Lily design kit"
git config user.email "noreply@github.com"
git remote add origin "$RECORD_GIT_REMOTE"

for attempt in 1 2 3 4 5; do
    (
        if git fetch --quiet --depth 1 origin "refs/heads/$branch" 2>/dev/null; then
            git checkout --quiet -B "$branch" FETCH_HEAD
        else
            git checkout --quiet "$branch" 2>/dev/null || git checkout --quiet --orphan "$branch"
        fi
        cp "$file" "$name"
        git add -A
        git commit --quiet --allow-empty -m "$message"
        git push --quiet origin "HEAD:refs/heads/$branch"
    ) && { echo "recorded $name on $branch"; exit 0; }
    sleep 4
done

echo "record-on-branch: $branch could not be written" >&2
exit 1
