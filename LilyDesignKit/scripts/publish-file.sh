#!/bin/bash
# Hands a file to an anonymous host, then fetches it back and compares it, and prints the link only if it matches.
#
#   ./publish-file.sh --file LilyDesignKit-source.zip --label KIT
#
# Prints, for a script to read:
#
#   DOWNLOAD_<LABEL>_STATUS=verified | upload-failed | served-differs | absent
#   DOWNLOAD_<LABEL>_URL=…
#   DOWNLOAD_<LABEL>_SHA256=…
#   DOWNLOAD_<LABEL>_BYTES=…
#   DOWNLOAD_<LABEL>_HOST=catbox | litterbox | tmpfiles | 0x0
#
# The hosts are tried in turn, because one refusing a runner's address says nothing about the others. A link
# nobody has fetched is not a delivery, so each candidate is downloaded again and its SHA-256 compared before
# the next line is printed. Nothing is uploaded that is not a file this kit made: no credentials, no cookies,
# no key, no personal data — only the kit's own source, the IPA built from it, and the reports about them.
set -uo pipefail

file=""
label="FILE"
while [[ $# -gt 0 ]]; do
    case $1 in
        --file) file=$2; shift 2 ;;
        --label) label=$2; shift 2 ;;
        -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "publish-file: unknown argument $1" >&2; exit 1 ;;
    esac
done

if [[ -z $file || ! -s $file ]]; then
    echo "DOWNLOAD_${label}_STATUS=absent"
    exit 0
fi

sha=$(shasum -a 256 "$file" | cut -d' ' -f1)
size=$(wc -c < "$file" | tr -d ' ')
served=$(mktemp)
trap 'rm -f "$served"' EXIT

try() { # <host name> <url printed, or empty>
    local host=$1 url=$2
    [[ $url == https://* ]] || return 1
    # tmpfiles answers with a page address; its own direct link is under /dl/.
    case $url in
        https://tmpfiles.org/*) url=${url/tmpfiles.org\//tmpfiles.org\/dl\/} ;;
    esac
    # A browser's user agent, as some of these serve an HTML page to a bare curl.
    if curl -sSL --max-time 1800 -A "Mozilla/5.0 (iPhone; CPU iPhone OS 27_0 like Mac OS X)" \
         -o "$served" "$url" 2>/dev/null \
       && [[ $(wc -c < "$served" | tr -d ' ') == "$size" ]] \
       && [[ $(shasum -a 256 "$served" | cut -d' ' -f1) == "$sha" ]]; then
        echo "DOWNLOAD_${label}_STATUS=verified"
        echo "DOWNLOAD_${label}_HOST=$host"
        echo "DOWNLOAD_${label}_URL=$url"
        echo "DOWNLOAD_${label}_SHA256=$sha"
        echo "DOWNLOAD_${label}_BYTES=$size"
        return 0
    fi
    # Named, so a run says which host offered a file that was not the one uploaded, rather than only that none did.
    echo "publish-file: $host offered $url, and what came back was not the file" >&2
    return 1
}

# catbox keeps a file indefinitely and needs no account.
for attempt in 1 2; do
    url=$(curl -sS --max-time 1200 -F "reqtype=fileupload" -F "fileToUpload=@$file" \
        https://catbox.moe/user/api.php 2>/dev/null || true)
    [[ $url == https://* ]] && try catbox "$url" && exit 0
    sleep 5
done

# litterbox is catbox's 72-hour shelf.
url=$(curl -sS --max-time 1200 -F "reqtype=fileupload" -F "time=72h" -F "fileToUpload=@$file" \
    https://litterbox.catbox.moe/resources/internals/api.php 2>/dev/null || true)
[[ $url == https://* ]] && try litterbox "$url" && exit 0

# 0x0.st, which answers with the address itself and keeps a file for weeks.
url=$(curl -sS --max-time 1200 -A "Mozilla/5.0 (iPhone; CPU iPhone OS 27_0 like Mac OS X)" \
    -F "file=@$file" https://0x0.st 2>/dev/null || true)
[[ $url == https://* ]] && try 0x0 "$url" && exit 0

# tmpfiles takes the file as `file` and answers JSON with a page address.
answer=$(curl -sS --max-time 1200 -F "file=@$file" https://tmpfiles.org/api/v1/upload 2>/dev/null || true)
url=$(printf '%s' "$answer" | python3 -c 'import json,sys
try:
    print(json.load(sys.stdin)["data"]["url"])
except Exception:
    pass' 2>/dev/null || true)
[[ -n $url ]] && try tmpfiles "$url" && exit 0

# The repository itself, as the last resort: a branch of its own, whose file raw.githubusercontent.com serves to
# anyone, with no account and no sign-in. Only the kit's own files go there — never a credential, a cookie or
# anything about an account — and the branch is force-pushed, so it holds one delivery at a time.
if [[ -n ${PUBLISH_GIT_REMOTE:-} && -n ${PUBLISH_GIT_RAW:-} && -n ${PUBLISH_GIT_BRANCH:-} ]]; then
    scratch=$(mktemp -d)
    name=$(basename "$file")
    mkdir -p "$scratch/$(dirname "${PUBLISH_GIT_PATH:-$name}")"
    cp "$file" "$scratch/${PUBLISH_GIT_PATH:-$name}"
    if ( cd "$scratch" \
         && git init --quiet \
         && git config user.name "Lily design kit" \
         && git config user.email "noreply@github.com" \
         && git add -A \
         && git commit --quiet -m "The kit, for $label" \
         && git push --quiet --force "$PUBLISH_GIT_REMOTE" "HEAD:refs/heads/$PUBLISH_GIT_BRANCH" ); then
        url="$PUBLISH_GIT_RAW/$PUBLISH_GIT_BRANCH/${PUBLISH_GIT_PATH:-$name}"
        rm -rf "$scratch"
        try git "$url" && exit 0
    fi
    rm -rf "$scratch"
    echo "publish-file: the repository branch could not take it" >&2
fi

echo "DOWNLOAD_${label}_STATUS=upload-failed"
echo "DOWNLOAD_${label}_SHA256=$sha"
echo "DOWNLOAD_${label}_BYTES=$size"
