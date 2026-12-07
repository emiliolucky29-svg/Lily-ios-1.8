#!/bin/bash
# Materialises the design's own source out of the custom Lily's commit, byte for byte, and writes down where every
# file came from.
#
# The custom app is never written to: every read is `git show` against a commit, so the working tree is untouched and
# the result is the same on any machine with the same commit.
#
#   ./extract-lily-design.sh --repo ../.. --ref 0d9bbf8
#   ./extract-lily-design.sh --repo ../.. --ref 0d9bbf8 --check     # verify only, change nothing
#
# Exits non-zero, with a diagnosis, on a missing path, a changed file, or a manifest that no longer matches.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
repo=""
ref="HEAD"
check=0

usage() {
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --repo) repo=$2; shift 2 ;;
        --ref) ref=$2; shift 2 ;;
        --check) check=1; shift ;;
        -h|--help) usage 0 ;;
        *) echo "extract-lily-design: unknown argument $1" >&2; usage 1 ;;
    esac
done

[[ -n $repo ]] || { echo "extract-lily-design: --repo is required (the custom Lily checkout)" >&2; exit 1; }
repo=$(cd "$repo" && pwd)
git -C "$repo" rev-parse --git-dir > /dev/null 2>&1 \
    || { echo "extract-lily-design: $repo is not a git repository" >&2; exit 1; }

commit=$(git -C "$repo" rev-parse --verify "$ref^{commit}") \
    || { echo "extract-lily-design: no commit at $ref in $repo" >&2; exit 1; }
subject=$(git -C "$repo" log -1 --format=%s "$commit")
date=$(git -C "$repo" log -1 --format=%cI "$commit")

overlay="$here/Overlay"
records=$(mktemp)
trap 'rm -f "$records"' EXIT

fail=0
note() { printf '%s\n' "$*" >&2; }

# One file, read out of the commit itself.
copy_file() { # <source path> <destination>
    local source=$1 destination=$2 blob mode size sha
    if ! blob=$(git -C "$repo" rev-parse "$commit:$source" 2>/dev/null); then
        note "  missing: $source is not in $commit"
        fail=1
        return 1
    fi
    mode=$(git -C "$repo" ls-tree "$commit" -- "$source" | awk '{print $1}')
    [[ $mode == 120000 ]] && { note "  symlink refused: $source"; fail=1; return 1; }
    if [[ $check -eq 1 ]]; then
        if [[ ! -f $destination ]]; then
            note "  missing locally: ${destination#"$here"/}"
            fail=1
            return 1
        fi
        # A straight byte comparison against the commit, so a hand edit to the overlay is caught.
        if ! git -C "$repo" show "$commit:$source" | cmp -s - "$destination"; then
            note "  differs: ${destination#"$here"/}"
            fail=1
            return 1
        fi
    else
        mkdir -p "$(dirname "$destination")"
        git -C "$repo" show "$commit:$source" > "$destination"
    fi
    size=$(wc -c < "$destination" | tr -d ' ')
    sha=$(shasum -a 256 "$destination" | cut -d' ' -f1)
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$source" "${destination#"$here"/}" "$blob" "$mode" "$size" "$sha" >> "$records"
}

# A directory, expanded from the commit: every blob under it, at any depth.
copy_dir() { # <source dir> <destination dir>
    local source=$1 destination=$2 path
    local listing
    listing=$(git -C "$repo" ls-tree -r --full-tree "$commit" -- "$source" | awk '$1 != "160000" {print $4}')
    [[ -n $listing ]] || { note "  missing: no files under $source in $commit"; fail=1; return 1; }
    while IFS= read -r path; do
        copy_file "$path" "$destination/${path#"$source"/}"
    done <<< "$listing"
}

# The design's views compile inside the host target and do not import the contracts, so nothing is copied between the
# package and the overlay. The two are held to each other by their own manifests instead.

printf 'LilyDesignKit: extracting from %s (%s, %s)\n' "${commit:0:7}" "$date" "$subject"
[[ $check -eq 1 ]] && echo "mode: check only, nothing is written"

# Every file the design has now, so one it no longer has can be reported rather than left behind.
previous=$(mktemp)
trap 'rm -f "$records" "$previous"' EXIT
if [[ -f $here/docs/extraction-manifest.json ]]; then
    jq -r '.files[].destination' "$here/docs/extraction-manifest.json" 2>/dev/null > "$previous" || true
fi

while IFS=$'\t' read -r class path; do
    [[ -z ${class:-} || $class == \#* ]] && continue
    case $class in
        ui)
            if [[ $(git -C "$repo" cat-file -t "$commit:$path" 2>/dev/null) == tree ]]; then
                copy_dir "$path" "$overlay/$path"
            else
                copy_file "$path" "$overlay/$path"
            fi
            ;;
        host)
            # Named, never copied: the adapter is written against these, and the host keeps them.
            ;;
        *)
            note "unknown class '$class' for $path"
            fail=1
            ;;
    esac
done < "$here/manifest/files.tsv"

if [[ $fail -ne 0 ]]; then
    note "LilyDesignKit: the extraction did not match $commit. Nothing was approved."
    exit 1
fi

if [[ $check -eq 0 ]]; then
    count=$(wc -l < "$records" | tr -d ' ')
    # A file the last extraction put here and this one no longer takes is named, not silently kept: the install would
    # otherwise carry it into the host for ever.
    if [[ -s $previous ]]; then
        find "$here/Overlay" -name '*.swift' | sed "s|^$here/||" | sort > "$records.paths"
        sort "$previous" > "$previous.sorted"
        stale=$(comm -13 <(sort "$records.paths") "$previous.sorted" || true)
        if [[ -n $stale ]]; then
            note "these are in the overlay but no longer in the manifest:"
            printf '%s\n' "$stale" | sed 's/^/  /' >&2
        fi
        rm -f "$records.paths" "$previous.sorted"
    fi
    # The provenance record: source path, where it landed, the blob it came from, its mode, size and digest.
    {
        printf '{\n'
        printf '  "designSource": {\n'
        printf '    "commit": "%s",\n' "$commit"
        printf '    "date": "%s",\n' "$date"
        printf '    "subject": "%s",\n' "${subject//\"/\\\"}"
        printf '    "files": %s\n' "$count"
        printf '  },\n'
        printf '  "note": "Each destination is relative to the kit. The overlay mirrors App/Sources and is copied over the host tree.",\n'
        printf '  "files": [\n'
        awk -F'\t' '{
            printf "    {\"source\": \"%s\", \"destination\": \"%s\", \"blob\": \"%s\", \"mode\": \"%s\", \"bytes\": %s, \"sha256\": \"%s\"}%s\n",
                $1, $2, $3, $4, $5, $6, (NR == '"$count"' ? "" : ",")
        }' "$records"
        printf '  ]\n'
        printf '}\n'
    } > "$here/docs/extraction-manifest.json"
    echo "LilyDesignKit: $count files copied from ${commit:0:7}, recorded in docs/extraction-manifest.json"
else
    echo "LilyDesignKit: the overlay matches ${commit:0:7}"
fi
