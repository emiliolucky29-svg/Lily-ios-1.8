#!/usr/bin/env bash
# Writes the metadata of one build: what was built, from which source, and whether the .ipa it belongs to passed
# validation and reached another machine. Every field is read from the build itself, not repeated from a name
# someone typed.
#
#   scripts/generate-build-info.sh --app build/DerivedData/Build/Products/Release-iphoneos/Lily.app \
#     --ipa build/Lily.ipa --output artifacts/build-info.json
#
# Runs under bash and zsh alike.
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
root=$(cd -- "$script_dir/.." && pwd -P)

usage() {
  cat <<'EOF'
Writes build-info.json for a built app and its .ipa.

  --app PATH              the .app Xcode built
  --ipa PATH              the .ipa packaged from it
  --output PATH           where the JSON goes
  --scheme NAME           (default: the app's name)
  --configuration NAME    (default: Release)
  --source-root DIR       the source tree the app was built from (default: the repository)
  --platform NAME         (default: iPhoneOS)
  --validation STATUS     passed, failed or unrun
  --transfer STATUS       verified, unverified, failed or skipped
  --signing-status TEXT   unsigned, adhoc or signed
  --git-commit SHA        when the source tree isn't a git checkout, as on a remote build Mac
  --git-dirty BOOL        true, false or unknown, for the same reason
EOF
}

app=""
ipa=""
output=""
scheme=""
configuration=Release
source_root=$root
platform=iPhoneOS
validation=unrun
transfer=skipped
signing_status=unsigned
git_commit=""
git_dirty=unknown

while [ $# -gt 0 ]; do
  case "$1" in
    --app|--ipa|--output|--scheme|--configuration|--source-root|--platform|--validation|--transfer|--signing-status|--git-commit|--git-dirty)
      [ $# -ge 2 ] || { printf 'error: %s needs a value\n' "$1" >&2; exit 2; }
      option=$1
      value=$2
      shift 2
      case "$option" in
        --app) app=$value ;;
        --ipa) ipa=$value ;;
        --output) output=$value ;;
        --scheme) scheme=$value ;;
        --configuration) configuration=$value ;;
        --source-root) source_root=$value ;;
        --platform) platform=$value ;;
        --validation) validation=$value ;;
        --transfer) transfer=$value ;;
        --signing-status) signing_status=$value ;;
        --git-commit) git_commit=$value ;;
        --git-dirty) git_dirty=$value ;;
      esac
      ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'error: unexpected argument %s (try --help)\n' "$1" >&2; exit 2 ;;
  esac
done

[ -n "$app" ] || { printf 'error: --app is required\n' >&2; exit 2; }
[ -n "$ipa" ] || { printf 'error: --ipa is required\n' >&2; exit 2; }
[ -d "$app" ] || { printf 'error: no app bundle at %s\n' "$app" >&2; exit 3; }
[ -f "$ipa" ] || { printf 'error: no .ipa at %s\n' "$ipa" >&2; exit 3; }
output=${output:-$root/artifacts/build-info.json}

plist=$app/Info.plist
pb() { /usr/libexec/PlistBuddy -c "Print $1" "$plist" 2> /dev/null || true; }
app_name=$(basename "$app" .app)
scheme=${scheme:-$app_name}
bundle_id=$(pb CFBundleIdentifier)
version=$(pb CFBundleShortVersionString)
build_number=$(pb CFBundleVersion)
min_os=$(pb MinimumOSVersion)
executable=$(pb CFBundleExecutable)

archs=$(lipo -archs "$app/$executable" 2> /dev/null || true)
arch_json=$(printf '%s\n' "$archs" | tr ' ' '\n' | sed '/^$/d' | sed 's/.*/"&"/' | paste -sd, -)

sdk_version=$(xcrun --sdk iphoneos --show-sdk-version 2> /dev/null || true)
xcode_version=$(xcodebuild -version 2> /dev/null | head -1 || true)
swift_version=$(xcrun swift --version 2> /dev/null | head -1 || true)
build_date=$(date -u +%Y-%m-%dT%H:%M:%SZ)

size=$(stat -f%z "$ipa")
sha256=$(shasum -a 256 "$ipa" | cut -d' ' -f1)

# The commit the source was at. On a build Mac the project arrives without .git, so the caller passes it; the
# difference between the commit and the files on disk is what gitDirty records.
if [ -z "$git_commit" ] && [ -d "$source_root/.git" ]; then
  git_commit=$(git -C "$source_root" rev-parse HEAD 2> /dev/null || true)
  if [ "$git_dirty" = unknown ]; then
    if [ -n "$(git -C "$source_root" status --porcelain 2> /dev/null || true)" ]; then
      git_dirty=true
    else
      git_dirty=false
    fi
  fi
fi

# One hash over every file that could change the app, so an .ipa can be told apart from one built from other
# sources even with no commit to point at. Build output, artifacts and the Last.fm key are left out: they are
# either derived from these files or a secret.
fingerprint() {
  (
    cd -- "$1" || exit 1
    find . \
      \( -name .git -o -name .build -o -name build -o -name artifacts -o -name DerivedData -o -name xcuserdata -o -name .swiftpm \) -prune -o \
      \( -name '.DS_Store' -o -name '*.ipa' -o -name '*.ipa.sha256' -o -name 'Secrets.xcconfig' \) -prune -o \
      -type f -print |
      LC_ALL=C sort |
      while IFS= read -r file; do
        printf '%s  %s\n' "$file" "$(shasum -a 256 "$file" | cut -d' ' -f1)"
      done |
      shasum -a 256 |
      cut -d' ' -f1
  )
}
source_fingerprint=$(fingerprint "$source_root" || true)

json_escape() {
  printf '%s' "$1" | tr '\n' ' ' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\r//g'
}
json_string() { printf '"%s"' "$(json_escape "$1")"; }
json_optional_string() {
  if [ -z "$1" ]; then
    printf 'null'
  else
    json_string "$1"
  fi
}
json_bool() {
  case "$1" in
    true|yes|passed|verified) printf 'true' ;;
    false|no|failed|unverified) printf 'false' ;;
    *) printf 'null' ;;
  esac
}

mkdir -p "$(dirname -- "$output")"
temporary=$output.tmp.$$
{
  printf '{\n'
  printf '  "appName": %s,\n' "$(json_string "$app_name")"
  printf '  "bundleIdentifier": %s,\n' "$(json_string "$bundle_id")"
  printf '  "version": %s,\n' "$(json_string "$version")"
  printf '  "buildNumber": %s,\n' "$(json_string "$build_number")"
  printf '  "configuration": %s,\n' "$(json_string "$configuration")"
  printf '  "platform": %s,\n' "$(json_string "$platform")"
  printf '  "architectures": [%s],\n' "$arch_json"
  printf '  "minimumOSVersion": %s,\n' "$(json_string "$min_os")"
  printf '  "sdkVersion": %s,\n' "$(json_string "$sdk_version")"
  printf '  "xcodeVersion": %s,\n' "$(json_string "$xcode_version")"
  printf '  "swiftVersion": %s,\n' "$(json_string "$swift_version")"
  printf '  "scheme": %s,\n' "$(json_string "$scheme")"
  printf '  "signingStatus": %s,\n' "$(json_string "$signing_status")"
  printf '  "gitCommit": %s,\n' "$(json_optional_string "$git_commit")"
  printf '  "gitDirty": %s,\n' "$(json_bool "$git_dirty")"
  printf '  "sourceFingerprint": %s,\n' "$(json_string "$source_fingerprint")"
  printf '  "buildDateUTC": %s,\n' "$(json_string "$build_date")"
  printf '  "ipaFilename": %s,\n' "$(json_string "$(basename "$ipa")")"
  printf '  "sizeBytes": %s,\n' "$size"
  printf '  "sha256": %s,\n' "$(json_string "$sha256")"
  printf '  "validationStatus": %s,\n' "$(json_string "$validation")"
  printf '  "validationPassed": %s,\n' "$(json_bool "$validation")"
  printf '  "transferStatus": %s,\n' "$(json_string "$transfer")"
  printf '  "transferVerified": %s\n' "$(json_bool "$transfer")"
  printf '}\n'
} > "$temporary"
mv -f "$temporary" "$output"

printf '%s: %s %s (%s), %s bytes, sha256 %s\n' "$output" "$app_name" "$version" "$build_number" "$size" "$sha256"
