#!/usr/bin/env bash
# Hands a built .ipa back from the Mac it was built on, which keeps nothing: it uploads the file over HTTPS to a
# temporary host, then downloads what the link serves and proves it is byte for byte the file it uploaded. The
# permanent copy is the one the next machine downloads into artifacts/; the link only bridges the two.
#
#   scripts/transfer-ipa.sh --file build/Lily.ipa
#   scripts/transfer-ipa.sh --file build/Lily.ipa --provider litterbox --expect-sha256 <hash>
#
# The .ipa is a compiled app, not source: it holds no key, certificate, provisioning profile or token. Still,
# every host here publishes what it is given to anyone with the link, so run this only when the file should travel.
# Runs under bash and zsh alike.
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
root=$(cd -- "$script_dir/.." && pwd -P)

usage() {
  cat <<'EOF'
Uploads an .ipa to a temporary host and verifies what the link serves.

  --file PATH            the .ipa to send (required)
  --expect-sha256 HASH   refuse to upload unless the file's SHA-256 is this
  --provider NAME        tmpfiles, the one host that takes an upload from the build Mac (1 hour, 100 MB)
  --json PATH            also write the result as JSON
  --no-verify            skip downloading the link and comparing its bytes (not advised)
EOF
}

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

file=""
expect_sha256=""
provider=tmpfiles
json_path=""
verify=1
while [ $# -gt 0 ]; do
  case "$1" in
    --file|--expect-sha256|--provider|--json)
      [ $# -ge 2 ] || die "$1 needs a value"
      option=$1
      value=$2
      shift 2
      case "$option" in
        --file) file=$value ;;
        --expect-sha256) expect_sha256=$value ;;
        --provider) provider=$value ;;
        --json) json_path=$value ;;
      esac
      ;;
    --no-verify) verify=0; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option $1 (try --help)" ;;
    *) die "unexpected argument '$1' (try --help)" ;;
  esac
done

[ -n "$file" ] || die "--file is required."
[ -f "$file" ] || die "no file at $file."
[ -s "$file" ] || die "$file is empty."
case "$file" in
  *.ipa) : ;;
  *) die "$file doesn't end in .ipa: this script sends a packaging result, not something else." ;;
esac
if [ "$(head -c 2 "$file")" != "PK" ]; then
  die "$file isn't a zip: its first bytes aren't PK."
fi

sha256=$(shasum -a 256 "$file" | cut -d' ' -f1)
size=$(stat -f%z "$file")
if [ -n "$expect_sha256" ] && [ "$expect_sha256" != "$sha256" ]; then
  die "$file has changed since it was built: its SHA-256 is $sha256, not the built $expect_sha256."
fi

case "$provider" in
  tmpfiles) limit_mb=100; keeps='about 1 hour' ;;
  # Not offered: 0x0.st has closed uploads ("almost nothing but AI botnet spam") and litterbox answers this build
  # Mac's plain upload with "Invalid uploader". A host is worth adding here only once it has served a file.
  *) die "unknown provider '$provider': tmpfiles is the only one this pipeline sends to." ;;
esac
[ "$size" -le $((limit_mb * 1024 * 1024)) ] || die "$file is $size bytes, over $provider's ${limit_mb} MB limit."

# A browser's name, because the host checks it: curl's own is answered with a page instead of a file.
browser_agent='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15'

# tmpfiles answers an upload with a page, not the file: the file sits behind a link on that page,
# /dl/<token>/<id>/<name>. The plainer /dl/<id>/<name> that used to work now redirects back to the page, which is
# why the token is read from the page's own HTML rather than built from the upload's id.
upload_tmpfiles() {
  response=$(curl -sS --max-time 600 -A "$browser_agent" -F "file=@$file" https://tmpfiles.org/api/v1/upload) || return 1
  page=$(printf '%s' "$response" | sed -n 's/.*"url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
  case "$page" in
    https://tmpfiles.org/*) : ;;
    *)
      printf 'error: tmpfiles answered: %s\n' "$response" >&2
      return 1
      ;;
  esac
  html=$(curl -sS --max-time 120 -A "$browser_agent" "$page") || return 1
  direct=$(printf '%s' "$html" | grep -oE 'https://tmpfiles\.org/dl/[^"]+' | head -1)
  if [ -z "$direct" ]; then
    printf 'error: the page for %s holds no download link.\n' "$page" >&2
    return 1
  fi
  printf '%s\n' "$direct"
}

mkdir -p "$root/build/tmp"
work=$(mktemp -d "${LILY_IPA_TMP:-$root/build/tmp}/transfer.XXXXXX")
cleanup() { rm -rf "$work" 2> /dev/null || true; }
trap cleanup EXIT

# An upload that failed because the network dropped is worth another try; one that failed because the host refused
# the file is not, and three attempts is where this stops either way.
uploader=$(printf 'upload_%s' "$provider")
attempt=1
url=""
while [ "$attempt" -le 3 ]; do
  if url=$("$uploader"); then
    break
  fi
  url=""
  if [ "$attempt" -eq 3 ]; then
    die "the upload to $provider failed three times; $file is untouched and nothing was sent."
  fi
  printf 'the upload to %s failed; trying again in %d seconds\n' "$provider" "$((attempt * 10))" >&2
  sleep "$((attempt * 10))"
  attempt=$((attempt + 1))
done
[ -n "$url" ] || die "$provider returned no download link."

verified=no
served_sha256=""
served_size=""
if [ "$verify" -eq 1 ]; then
  served=$work/served.ipa
  http_code=$(curl -sSL --max-time 1800 -o "$served" -w '%{http_code}' "$url" || true)
  [ "$http_code" = 200 ] || die "$url answered HTTP ${http_code:-nothing}, so the upload can't be confirmed."
  [ -s "$served" ] || die "$url served an empty file."
  if [ "$(head -c 2 "$served")" != "PK" ]; then
    die "$url served something that isn't the .ipa, most likely an HTML page."
  fi
  served_size=$(stat -f%z "$served")
  [ "$served_size" = "$size" ] || die "$url serves $served_size bytes, not the uploaded $size."
  served_sha256=$(shasum -a 256 "$served" | cut -d' ' -f1)
  [ "$served_sha256" = "$sha256" ] || die "$url serves a file whose SHA-256 is $served_sha256, not the uploaded $sha256."
  verified=yes
fi

printf 'TRANSFER_PROVIDER=%s\n' "$provider"
printf 'TRANSFER_URL=%s\n' "$url"
printf 'TRANSFER_SHA256=%s\n' "$sha256"
printf 'TRANSFER_BYTES=%s\n' "$size"
printf 'TRANSFER_VERIFIED=%s\n' "$verified"
printf 'TRANSFER_KEPT=%s\n' "$keeps"
if [ -n "$served_sha256" ]; then
  printf 'TRANSFER_SERVED_SHA256=%s\n' "$served_sha256"
fi

if [ -n "$json_path" ]; then
  mkdir -p "$(dirname -- "$json_path")"
  temporary=$json_path.tmp.$$
  {
    printf '{\n'
    printf '  "provider": "%s",\n' "$provider"
    printf '  "url": "%s",\n' "$url"
    printf '  "sha256": "%s",\n' "$sha256"
    printf '  "bytes": %s,\n' "$size"
    printf '  "servedSha256": "%s",\n' "${served_sha256:-}"
    printf '  "verified": %s,\n' "$( [ "$verified" = yes ] && printf true || printf false )"
    printf '  "kept": "%s",\n' "$keeps"
    printf '  "uploadedAtUTC": "%s"\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '}\n'
  } > "$temporary"
  mv -f "$temporary" "$json_path"
  printf 'TRANSFER_JSON=%s\n' "$json_path"
fi
