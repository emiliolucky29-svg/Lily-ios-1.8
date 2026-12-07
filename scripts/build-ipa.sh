#!/usr/bin/env bash
# Builds Lily's unsigned Release .ipa for a physical iPhone: resolve, compile, package, validate, publish to
# artifacts/ and, with --upload, hand the file back from a remote Mac with a verified download link.
#
#   scripts/build-ipa.sh                    → build/Lily.ipa, artifacts/Lily.ipa, artifacts/build-info.json
#   scripts/build-ipa.sh --upload           → the same, then a temporary link whose bytes are checked
#   scripts/build-ipa.sh --help             → every option
#
# Releases are built by .github/workflows/release.yml with no arguments, so the defaults are the release's.
#
# It runs under both bash and zsh: CI calls it as `zsh scripts/build-ipa.sh`, and a Mac's /bin/bash is 3.2, so
# nothing here uses arrays, `local -a`, or a glob that fails when it matches nothing.
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
root=$(cd -- "$script_dir/.." && pwd -P)

say() { printf '%s\n' "$*"; }
step() { printf '\n== %s ==\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
  printf 'error: %s\n' "$*" >&2
  # A failed build leaves the last good .ipa where it was, which is right, but nothing should mistake it for this
  # build's.
  if [ -n "${artifacts_dir:-}" ] && [ -f "$artifacts_dir/build-info.json" ]; then
    previous=$(sed -n 's/.*"buildDateUTC": "\([^"]*\)".*/\1/p' "$artifacts_dir/build-info.json" 2> /dev/null | head -1)
    if [ -n "$previous" ]; then
      printf 'note: %s still holds the build of %s, not this one.\n' "$artifacts_dir" "$previous" >&2
    fi
  fi
  exit 1
}

usage() {
  cat <<'EOF'
Builds an unsigned Release .ipa for a physical iPhone.

  --project PATH        an .xcodeproj (default: the only one in the repository)
  --workspace PATH      an .xcworkspace, instead of --project
  --scheme NAME         (default: the only scheme, or the one named after the project)
  --configuration NAME  (default: Release)
  --output-dir DIR      where the .ipa is written (default: build)
  --ipa-name NAME       (default: <product>.ipa)
  --derived-data DIR    (default: <output-dir>/DerivedData)
  --logs-dir DIR        (default: <output-dir>/logs)
  --artifacts-dir DIR   where the published copies and build-info.json go (default: artifacts)
  --git-commit SHA      the commit this source is, when the source tree isn't a git checkout
  --git-dirty BOOL      true, false or unknown, for the same reason
  --upload              transfer the .ipa and print a verified download link, for a remote build
  --provider NAME       tmpfiles (default), the one temporary host this pipeline sends to
  --no-publish          skip artifacts/; build/<ipa-name> is still written
  -h, --help            this
EOF
}

project=""
workspace=""
scheme=""
configuration=Release
output_dir=""
ipa_name=""
derived_data=""
logs_dir=""
artifacts_dir=""
git_commit=""
git_dirty=unknown
upload=0
provider=tmpfiles
publish=1

while [ $# -gt 0 ]; do
  case "$1" in
    --project|--workspace|--scheme|--configuration|--output-dir|--ipa-name|--derived-data|--logs-dir|--artifacts-dir|--git-commit|--git-dirty|--provider)
      [ $# -ge 2 ] || die "$1 needs a value"
      option=$1
      value=$2
      shift 2
      case "$option" in
        --project) project=$value ;;
        --workspace) workspace=$value ;;
        --scheme) scheme=$value ;;
        --configuration) configuration=$value ;;
        --output-dir) output_dir=$value ;;
        --ipa-name) ipa_name=$value ;;
        --derived-data) derived_data=$value ;;
        --logs-dir) logs_dir=$value ;;
        --artifacts-dir) artifacts_dir=$value ;;
        --git-commit) git_commit=$value ;;
        --git-dirty) git_dirty=$value ;;
        --provider) provider=$value ;;
      esac
      ;;
    --upload) upload=1; shift ;;
    --no-publish) publish=0; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option $1 (try --help)" ;;
    *) die "unexpected argument '$1' (try --help)" ;;
  esac
done

# A path given on the command line is relative to the directory the command was run from, not to the repository:
# the script has to work from anywhere.
absolute() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *) printf '%s\n' "$PWD/$1" ;;
  esac
}
for name in project workspace output_dir derived_data logs_dir artifacts_dir; do
  eval "value=\$$name"
  if [ -n "$value" ]; then
    case "$value" in
      /*) : ;;
      *) eval "$name=\$PWD/\$value" ;;
    esac
  fi
done

output_dir=${output_dir:-$root/build}
logs_dir=${logs_dir:-$output_dir/logs}
derived_data=${derived_data:-$output_dir/DerivedData}
artifacts_dir=${artifacts_dir:-$root/artifacts}

case "$git_dirty" in true|false|unknown) : ;; *) die "--git-dirty takes true, false or unknown, not '$git_dirty'." ;; esac

step "toolchain"
command -v xcodebuild > /dev/null 2>&1 || die "xcodebuild isn't on PATH: install Xcode, or point xcode-select at it."
xcodebuild -version 2> /dev/null || die "xcodebuild failed to report its version."
sdk_dir=$(xcrun --sdk iphoneos --show-sdk-path 2> /dev/null || true)
[ -n "$sdk_dir" ] && [ -d "$sdk_dir" ] || die "the iPhoneOS SDK isn't available (xcrun --sdk iphoneos --show-sdk-path says '${sdk_dir:-nothing}'): xcodebuild -showsdks lists what this Mac has."
sdk_version=$(xcrun --sdk iphoneos --show-sdk-version 2> /dev/null || true)
say "SDK iPhoneOS ${sdk_version:-unknown} at $sdk_dir"

mkdir -p "$output_dir" "$logs_dir" "$derived_data" "$artifacts_dir" "$output_dir/tmp"
work=$output_dir/tmp/build.$$
rm -rf "$work"
mkdir -p "$work"
keep_work=0
cleanup() { [ "$keep_work" -eq 1 ] || rm -rf "$work" 2> /dev/null || true; }
trap cleanup EXIT
trap 'cleanup; exit 130' HUP INT TERM

step "project"
if [ -n "$project" ] && [ -n "$workspace" ]; then
  die "give --project or --workspace, not both."
elif [ -n "$project" ]; then
  [ -f "$project/project.pbxproj" ] || die "$project isn't an Xcode project: it holds no project.pbxproj."
elif [ -n "$workspace" ]; then
  [ -f "$workspace/contents.xcworkspacedata" ] || die "$workspace isn't an Xcode workspace: it holds no contents.xcworkspacedata."
else
  workspaces=$(find "$root" -maxdepth 1 -name '*.xcworkspace' -type d | LC_ALL=C sort)
  projects=$(find "$root" -maxdepth 1 -name '*.xcodeproj' -type d | LC_ALL=C sort)
  if [ -n "$workspaces" ]; then
    if [ "$(printf '%s\n' "$workspaces" | wc -l | tr -d ' ')" -gt 1 ]; then
      die "more than one Xcode workspace in $root: choose one with --workspace:"$'\n'"$workspaces"
    fi
    workspace=$workspaces
  elif [ -n "$projects" ]; then
    if [ "$(printf '%s\n' "$projects" | wc -l | tr -d ' ')" -gt 1 ]; then
      die "more than one Xcode project in $root: choose one with --project:"$'\n'"$projects"
    fi
    project=$projects
  else
    die "no .xcodeproj or .xcworkspace in $root: run this from the repository, or pass --project or --workspace."
  fi
fi

# -project or -workspace, whichever the project came as, so every xcodebuild call below can just take its own
# arguments.
run_xcodebuild() {
  if [ -n "$workspace" ]; then
    xcodebuild -workspace "$workspace" "$@"
  else
    xcodebuild -project "$project" "$@"
  fi
}
container=${workspace:-$project}
say "container: $container"

if [ -z "$scheme" ]; then
  schemes=$(run_xcodebuild -list 2> /dev/null | sed -n '/^ *Schemes:/,$p' | sed '1d' | sed 's/^[[:space:]]*//' | sed '/^$/d' | sed '/:$/d' | LC_ALL=C sort || true)
  [ -n "$schemes" ] || die "$(basename "$container") lists no schemes: open it in Xcode once, or pass --scheme."
  if [ "$(printf '%s\n' "$schemes" | wc -l | tr -d ' ')" -eq 1 ]; then
    scheme=$schemes
  else
    # A project's own name is the app's scheme in practice; the package's libraries sit beside it.
    base=$(basename "$container")
    base=${base%.xcworkspace}
    base=${base%.xcodeproj}
    if printf '%s\n' "$schemes" | grep -qx "$base"; then
      scheme=$base
      say "schemes: $(printf '%s' "$schemes" | tr '\n' ' ')—building $scheme"
    else
      die "more than one scheme and none is named after the project: pass --scheme:"$'\n'"$schemes"
    fi
  fi
fi
say "scheme: $scheme, configuration: $configuration"

# Packages. Only a remote dependency can't be resolved without a network, and only a resolved one can be built;
# a project whose packages are all local has nothing to fetch.
remote_packages=$(find "$root" -name project.pbxproj -not -path "$derived_data/*" -not -path "$root/build/*" -exec grep -l 'XCRemoteSwiftPackageReference' {} + 2> /dev/null | head -1 || true)
resolved_files=$(find "$root" -name Package.resolved -not -path "$root/build/*" -not -path '*/.build/*' | LC_ALL=C sort || true)
if [ -n "$resolved_files" ]; then
  say "Package.resolved:"$'\n'"$resolved_files"
fi
if [ -n "$remote_packages" ]; then
  step "packages"
  resolve_log=$logs_dir/resolve-$(date -u +%Y%m%dT%H%M%SZ).log
  say "resolving the packages this project depends on (their resolved versions are not changed)"
  if ! run_xcodebuild -resolvePackageDependencies -scheme "$scheme" -configuration "$configuration" 2>&1 | tee "$resolve_log"; then
    die "the Swift packages couldn't be resolved: read $resolve_log. A dependency that is only in the cache of another Mac needs a network here."
  fi
else
  say "no remote Swift packages: nothing to resolve"
fi

step "settings"
settings_file=$logs_dir/settings-$configuration-iphoneos.txt
if ! run_xcodebuild -scheme "$scheme" -configuration "$configuration" -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$derived_data" -showBuildSettings > "$settings_file" 2> "$settings_file.err"; then
  keep_work=1
  printf '%s\n' "$(tail -20 "$settings_file.err")" >&2
  die "xcodebuild -showBuildSettings failed for scheme $scheme: read $settings_file.err"
fi

# The one section of the settings that describes an application: xcodebuild prints a section per target in the
# scheme, and only that one names the .app to package.
app_settings=$(awk '
  /^Build settings for action / { section++; next }
  {
    line = $0
    sub(/^[ \t]+/, "", line)
    if (line ~ /^[A-Za-z_][A-Za-z0-9_]* = /) {
      key = line; sub(/ = .*$/, "", key)
      value = line; sub(/^[^=]*= /, "", value)
      setting[section, key] = value
    }
  }
  END {
    app = 0
    for (i = 1; i <= section; i++) if (setting[i, "PRODUCT_TYPE"] ~ /application/) app = i
    if (!app) for (i = 1; i <= section; i++) if (setting[i, "FULL_PRODUCT_NAME"] ~ /\.app$/) app = i
    if (!app) exit 3
    keys = "TARGET_BUILD_DIR FULL_PRODUCT_NAME WRAPPER_NAME EXECUTABLE_NAME PRODUCT_BUNDLE_IDENTIFIER PRODUCT_NAME MARKETING_VERSION CURRENT_PROJECT_VERSION IPHONEOS_DEPLOYMENT_TARGET PRODUCT_TYPE WRAPPER_EXTENSION"
    count = split(keys, wanted, " ")
    for (j = 1; j <= count; j++) if ((app, wanted[j]) in setting) printf "%s=%s\n", wanted[j], setting[app, wanted[j]]
  }
' "$settings_file") || die "scheme $scheme builds no application target: it may build only a framework or a test bundle. Read $settings_file."

setting() { printf '%s\n' "$app_settings" | sed -n "s/^$1=//p" | head -1; }

target_build_dir=$(setting TARGET_BUILD_DIR)
full_product_name=$(setting FULL_PRODUCT_NAME)
executable_name=$(setting EXECUTABLE_NAME)
bundle_id=$(setting PRODUCT_BUNDLE_IDENTIFIER)
product_name=$(setting PRODUCT_NAME)
marketing_version=$(setting MARKETING_VERSION)
build_number=$(setting CURRENT_PROJECT_VERSION)
deployment_target=$(setting IPHONEOS_DEPLOYMENT_TARGET)

[ -n "$target_build_dir" ] || die "the settings hold no TARGET_BUILD_DIR."
[ -n "$full_product_name" ] || die "the settings hold no FULL_PRODUCT_NAME."
[ -n "$executable_name" ] || die "the settings hold no EXECUTABLE_NAME."
[ -n "$product_name" ] || die "the settings hold no PRODUCT_NAME. Not a build setting problem: the app target has no product."
case "$full_product_name" in
  *.app) : ;;
  *) die "the scheme's app product is '$full_product_name', not an .app: it is an extension or a test bundle." ;;
esac
say "$product_name $marketing_version ($build_number), $bundle_id, iOS $deployment_target or later"

ipa_name=${ipa_name:-$product_name.ipa}
case "$ipa_name" in
  *.ipa) : ;;
  *) die "--ipa-name should end in .ipa, not '$ipa_name'." ;;
esac

step "build"
build_start=$work/build-start
: > "$build_start"
# The product an earlier build left is the one thing packaging must never pick up, and an incremental build may
# leave it untouched when no source changed. Removing it first means whatever is there afterwards is this build's,
# which the check in the next step then confirms.
if [ -d "$target_build_dir/$full_product_name" ]; then
  rm -rf "$target_build_dir/$full_product_name"
fi
build_log=$logs_dir/build-$configuration-iphoneos-$(date -u +%Y%m%dT%H%M%SZ).log
say "log: $build_log"
# Post-processing strips the symbol table, which otherwise names every source file and object file by its full
# path on the build machine. Signing is off: a signer adds its own, and nothing here holds a certificate.
set -o pipefail
if ! run_xcodebuild \
  -scheme "$scheme" \
  -configuration "$configuration" \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived_data" \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY= \
  DEPLOYMENT_POSTPROCESSING=YES \
  build -quiet 2>&1 | tee "$build_log"
then
  keep_work=1
  printf '\n%s\n' "xcodebuild failed; the errors are in $build_log:" >&2
  tail -25 "$build_log" >&2
  exit 1
fi

step "product"
app_dir=$target_build_dir/$full_product_name
[ -d "$app_dir" ] || die "the build left no $app_dir. Xcode's product names may have changed: read $settings_file."
# A product from an earlier build is the one thing a packaging step must never pick up: the executable is relinked
# by every build, so its timestamp says whether this one wrote it.
if [ ! "$app_dir/$executable_name" -nt "$build_start" ]; then
  die "$app_dir is older than this build: it is a product from an earlier one, not the app just built."
fi

plist=$app_dir/Info.plist
[ -f "$plist" ] || die "$app_dir holds no Info.plist."
plutil -lint "$plist" > /dev/null || die "$plist doesn't lint: the bundle is incomplete."
pb() { /usr/libexec/PlistBuddy -c "Print $1" "$plist" 2> /dev/null || true; }
built_bundle_id=$(pb CFBundleIdentifier)
built_executable=$(pb CFBundleExecutable)
built_platform=$(pb :CFBundleSupportedPlatforms:0)
built_package=$(pb CFBundlePackageType)
[ "$built_bundle_id" = "$bundle_id" ] || die "the built app's CFBundleIdentifier is '${built_bundle_id:-missing}', not '$bundle_id': the product isn't this target's."
[ "$built_executable" = "$executable_name" ] || die "the built app's CFBundleExecutable is '${built_executable:-missing}', not '$executable_name'."
[ "$built_platform" = iPhoneOS ] || die "the app was built for '${built_platform:-no platform}', not iPhoneOS: that is a simulator or macOS product."
[ "$built_package" = APPL ] || die "the app's CFBundlePackageType is '${built_package:-missing}', not APPL."
[ -f "$app_dir/$executable_name" ] || die "$app_dir holds no executable named $executable_name."

# Paths from this Mac have no business inside a release: they name its source tree and its user.
for needle in "$HOME" "$root" "$derived_data"; do
  [ -n "$needle" ] && [ "$needle" != "/" ] || continue
  if grep -rqaF -- "$needle" "$app_dir"; then
    die "$full_product_name still holds '$needle': the build leaked this Mac's paths into the app, so it isn't packaged. DEPLOYMENT_POSTPROCESSING=YES should have stripped them."
  fi
done
if grep -rqaF -- "$sdk_dir" "$app_dir"; then
  warn "$full_product_name names the SDK's path; it is harmless, but a release usually doesn't."
fi
say "$app_dir: $(du -sh "$app_dir" | cut -f1)"

step "package"
staging=$work/staging
mkdir -p "$staging/Payload"
# ditto keeps the bundle's symlinks, permissions and extended attributes as the build left them.
ditto "$app_dir" "$staging/Payload/$full_product_name"
staged_ipa=$work/$ipa_name
ditto -c -k --norsrc --keepParent "$staging/Payload" "$staged_ipa"
say "staged $(stat -f%z "$staged_ipa") bytes"

step "validate"
# Through bash rather than its shebang: a checkout on a filesystem without execute bits still validates.
if ! bash "$script_dir/validate-ipa.sh" "$staged_ipa" --expected-bundle-id "$bundle_id" --expected-version "$marketing_version"; then
  keep_work=1
  die "$ipa_name didn't pass validation, so it wasn't published. The unvalidated file is $staged_ipa; the build log is $build_log."
fi

step "publish"
# Only a file that compiled and validated replaces the last good one, and the rename is atomic, so a reader never
# sees half an .ipa.
mkdir -p "$output_dir"
final_ipa=$output_dir/$ipa_name
mv -f "$staged_ipa" "$final_ipa"
sha256=$(shasum -a 256 "$final_ipa" | cut -d' ' -f1)
size=$(stat -f%z "$final_ipa")
( cd "$output_dir" && shasum -a 256 "$ipa_name" > "$ipa_name.sha256" )
say "$final_ipa: $size bytes, sha256 $sha256"

versioned_ipa=$product_name-$marketing_version-$build_number-unsigned.ipa
if [ "$publish" -eq 1 ]; then
  for pair in "$product_name.ipa:$product_name.ipa" "$versioned_ipa:$versioned_ipa"; do
    name=${pair%%:*}
    cp -p "$final_ipa" "$artifacts_dir/$name.tmp.$$"
    mv -f "$artifacts_dir/$name.tmp.$$" "$artifacts_dir/$name"
    ( cd "$artifacts_dir" && shasum -a 256 "$name" > "$name.sha256" )
  done
  say "published $artifacts_dir/$product_name.ipa and $artifacts_dir/$versioned_ipa"
fi

transfer_status=skipped
if [ "$upload" -eq 1 ]; then
  step "transfer"
  # Read by the next machine, which has the project and not this Mac: a file that only exists here is not delivered.
  if transfer_output=$(bash "$script_dir/transfer-ipa.sh" --file "$final_ipa" --expect-sha256 "$sha256" --provider "$provider"); then
    printf '%s\n' "$transfer_output"
    case "$transfer_output" in
      *TRANSFER_VERIFIED=yes*) transfer_status=verified ;;
      *) transfer_status=unverified ;;
    esac
  else
    transfer_status=failed
    warn "the transfer failed; the .ipa is in $final_ipa, and it is lost when this Mac is released."
  fi
fi

step "build-info"
if [ "$publish" -eq 1 ]; then
  info_status=passed
  signing_status=unsigned
  bash "$script_dir/generate-build-info.sh" \
    --app "$app_dir" \
    --ipa "$final_ipa" \
    --output "$artifacts_dir/build-info.json" \
    --scheme "$scheme" \
    --configuration "$configuration" \
    --source-root "$root" \
    --platform iPhoneOS \
    --validation "$info_status" \
    --transfer "$transfer_status" \
    --signing-status "$signing_status" \
    --git-commit "$git_commit" \
    --git-dirty "$git_dirty" || die "the .ipa is built and valid, but its build-info.json couldn't be written: read the error above."
  say "$artifacts_dir/build-info.json"
fi

step "result"
printf 'APP=%s\n' "$product_name"
printf 'BUNDLE_ID=%s\n' "$bundle_id"
printf 'VERSION=%s\n' "$marketing_version"
printf 'BUILD=%s\n' "$build_number"
printf 'CONFIGURATION=%s\n' "$configuration"
printf 'PLATFORM=iPhoneOS\n'
printf 'MIN_IOS=%s\n' "$deployment_target"
printf 'IPA=%s\n' "$final_ipa"
printf 'IPA_BYTES=%s\n' "$size"
printf 'SHA256=%s\n' "$sha256"
printf 'VALIDATION=passed\n'
printf 'TRANSFER=%s\n' "$transfer_status"
printf 'LOG=%s\n' "$build_log"
