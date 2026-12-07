#!/usr/bin/env bash
# Proves an .ipa is a Release build for a physical iPhone, ready for another tool to sign and install: a valid zip
# holding one app under Payload, a processed Info.plist, arm64 Mach-O binaries whose platform is iOS rather than
# the simulator's, no dynamic library from this Mac, and no signature of its own.
#
#   scripts/validate-ipa.sh build/Lily.ipa
#   scripts/validate-ipa.sh build/Lily.ipa --expected-bundle-id local.lily.ios --expected-version 1.0.4
#
# Exit status 0 means every mandatory check passed. Anything non-zero lists what failed and nothing was written.
# Runs under bash and zsh alike, and its temporary files stay inside the repository: a sandboxed Mac may refuse
# /tmp.
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
root=$(cd -- "$script_dir/.." && pwd -P)

usage() {
  cat <<'EOF'
Checks that an .ipa is an unsigned Release build for a physical iPhone.

  scripts/validate-ipa.sh PATH [--expected-bundle-id ID] [--expected-version VERSION] [--quiet]
EOF
}

ipa=""
expected_bundle_id=""
expected_version=""
quiet=0
while [ $# -gt 0 ]; do
  case "$1" in
    --ipa|--expected-bundle-id|--expected-version)
      [ $# -ge 2 ] || { printf 'error: %s needs a value\n' "$1" >&2; exit 2; }
      option=$1
      value=$2
      shift 2
      case "$option" in
        --ipa) ipa=$value ;;
        --expected-bundle-id) expected_bundle_id=$value ;;
        --expected-version) expected_version=$value ;;
      esac
      ;;
    --quiet) quiet=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) printf 'error: unknown option %s (try --help)\n' "$1" >&2; exit 2 ;;
    *) [ -z "$ipa" ] || { printf 'error: unexpected argument %s\n' "$1" >&2; exit 2; }; ipa=$1; shift ;;
  esac
done

ipa=${ipa:-build/Lily.ipa}
case "$ipa" in
  /*) : ;;
  *) ipa=$PWD/$ipa ;;
esac
[ -f "$ipa" ] || { printf 'error: no .ipa at %s\n' "$ipa" >&2; exit 1; }

problems=""
warning_list=""
add_problem() {
  if [ -z "$problems" ]; then
    problems="  - $1"
  else
    problems="$problems
  - $1"
  fi
}
add_warning() {
  if [ -z "$warning_list" ]; then
    warning_list="  - $1"
  else
    warning_list="$warning_list
  - $1"
  fi
}
die() {
  printf 'error: %s\n' "$1" >&2
  [ -z "$problems" ] || printf 'also:\n%s\n' "$problems" >&2
  exit 1
}

mkdir -p "$root/build/tmp"
work=$(mktemp -d "${LILY_IPA_TMP:-$root/build/tmp}/validate.XXXXXX")
cleanup() { rm -rf "$work" 2> /dev/null || true; }
trap cleanup EXIT

# --- the container ---------------------------------------------------------------------------------------------

size=$(stat -f%z "$ipa")
[ "$size" -gt 0 ] || die "$ipa is empty."
if [ "$(head -c 2 "$ipa")" != "PK" ]; then
  die "$ipa isn't a zip: its first bytes aren't PK. A page saved from a browser with an .ipa name looks like this."
fi
if head -c 2048 "$ipa" | grep -qiE '<!doctype|<html' ; then
  die "$ipa holds HTML, not an .ipa."
fi
unzip -tq "$ipa" > /dev/null 2>&1 || die "$ipa is a zip, but damaged: unzip -t reports an error."
entries=$work/entries.txt
unzip -Z1 "$ipa" > "$entries" 2> /dev/null || die "$ipa's file list can't be read."

[ -s "$entries" ] || die "$ipa holds no files."
absolute_entries=$(grep -c '^/' "$entries" || true)
[ "${absolute_entries:-0}" -eq 0 ] || add_problem "it holds $absolute_entries entries with an absolute path."
traversal=$(grep -cE '(^|/)\.\.(/|$)' "$entries" || true)
[ "${traversal:-0}" -eq 0 ] || add_problem "it holds $traversal entries that climb out of the directory they unpack into."
duplicates=$(sort "$entries" | uniq -d | grep -v '/$' | head -5 || true)
[ -z "$duplicates" ] || add_problem "it holds the same path more than once: $(printf '%s' "$duplicates" | tr '\n' ' ')"

tops=$(printf '%s\n' "$(cut -d/ -f1 "$entries" | LC_ALL=C sort -u)")
[ "$tops" = Payload ] || add_problem "the top level should be Payload alone, not: $(printf '%s' "$tops" | tr '\n' ' ')"
apps=$(awk -F/ '$1 == "Payload" && $2 ~ /\.app$/ { print $2 }' "$entries" | LC_ALL=C sort -u)
[ -n "$apps" ] || add_problem "Payload holds no .app."
[ "$(printf '%s\n' "$apps" | wc -l | tr -d ' ')" -le 1 ] || add_problem "Payload holds more than one app: $(printf '%s' "$apps" | tr '\n' ' ')"
stray=$(grep -Ev '^Payload/?$|^Payload/[^/]+\.app(/.*)?$' "$entries" | head -10 || true)
[ -z "$stray" ] || add_problem "it holds paths outside Payload/<app>/: $(printf '%s' "$stray" | tr '\n' ' ')"
if [ -n "$problems" ] && [ -z "$apps" ]; then
  die "$ipa isn't an .ipa: an app under Payload is what every check below needs."
fi

appname=$(printf '%s\n' "$apps" | head -1)
case "$appname" in
  *.appex|*xctest*) die "the app under Payload is $appname, a test bundle or an extension, not an app." ;;
esac

# ditto restores the bundle's permissions and symlinks as an .ipa needs them.
unpacked=$work/unpacked
ditto -x -k "$ipa" "$unpacked" 2> /dev/null || die "$ipa didn't unpack."
app=$unpacked/Payload/$appname
[ -d "$app" ] || die "the archive's $appname didn't unpack."

# --- the bundle ------------------------------------------------------------------------------------------------

plist=$app/Info.plist
[ -f "$plist" ] || die "$appname holds no Info.plist."
plutil -lint "$plist" > /dev/null || add_problem "Info.plist doesn't lint."
pb() { /usr/libexec/PlistBuddy -c "Print $1" "$plist" 2> /dev/null || true; }
bundle_id=$(pb CFBundleIdentifier)
executable=$(pb CFBundleExecutable)
version=$(pb CFBundleShortVersionString)
build_number=$(pb CFBundleVersion)
min_os=$(pb MinimumOSVersion)
platform=$(pb :CFBundleSupportedPlatforms:0)
package=$(pb CFBundlePackageType)
dt_platform=$(pb DTPlatformName)
dt_sdk=$(pb DTSDKName)
processed=$(pb DTXcode)

[ -n "$bundle_id" ] || add_problem "no CFBundleIdentifier."
case "$bundle_id" in
  *.*) : ;;
  '') : ;;
  *) add_problem "CFBundleIdentifier '$bundle_id' isn't a reverse-DNS identifier." ;;
esac
[ -z "$bundle_id" ] || case "$bundle_id" in
  *' '*) add_problem "CFBundleIdentifier '$bundle_id' holds a space." ;;
esac
[ -n "$executable" ] || add_problem "no CFBundleExecutable."
[ -n "$version" ] || add_problem "no CFBundleShortVersionString."
case "$version" in
  ''|*[!0-9.]*) add_problem "CFBundleShortVersionString '$version' isn't a version number." ;;
esac
[ -n "$build_number" ] || add_problem "no CFBundleVersion."
[ -n "$min_os" ] || add_problem "no MinimumOSVersion."
case "$min_os" in
  ''|*[!0-9.]*) add_problem "MinimumOSVersion '$min_os' isn't a version number." ;;
esac
[ "$platform" = iPhoneOS ] || add_problem "CFBundleSupportedPlatforms is '${platform:-missing}', not iPhoneOS."
[ "$package" = APPL ] || add_problem "CFBundlePackageType is '${package:-missing}', not APPL."
[ -z "$dt_platform" ] || [ "$dt_platform" = iphoneos ] || add_problem "DTPlatformName is '$dt_platform', not iphoneos."
case "$dt_sdk" in
  *simulator*) add_problem "DTSDKName is '$dt_sdk', which is a simulator SDK." ;;
esac
# Xcode writes this into the Info.plist it processes; the source App/Info.plist has no such key.
[ -n "$processed" ] || add_warning "Info.plist has no DTXcode: it may be the source one rather than the one Xcode processed."
if [ -n "$expected_bundle_id" ] && [ "$bundle_id" != "$expected_bundle_id" ]; then
  add_problem "the bundle identifier is '$bundle_id', not the expected '$expected_bundle_id'."
fi
if [ -n "$expected_version" ] && [ "$version" != "$expected_version" ]; then
  add_problem "the version is '$version', not the expected '$expected_version'."
fi

# --- Mach-O: architecture and platform --------------------------------------------------------------------------

# An Apple silicon simulator builds arm64 too, so the architecture alone proves nothing: LC_BUILD_VERSION's
# platform is what separates IOS from IOSSIMULATOR.
check_macho() {
  binary=$1
  label=$2
  if [ ! -f "$binary" ]; then
    add_problem "$label is missing."
    return 0
  fi
  if ! file "$binary" | grep -q 'Mach-O'; then
    add_problem "$label isn't a Mach-O binary."
    return 0
  fi
  archs=$(lipo -archs "$binary" 2> /dev/null || true)
  case " $archs " in
    *" arm64 "*) : ;;
    *) add_problem "$label doesn't hold arm64 (its architectures are '${archs:-none}')." ;;
  esac
  case " $archs " in
    *" x86_64 "*|*" i386 "*) add_problem "$label holds an Intel slice ('$archs'): that comes from a simulator or Mac build." ;;
  esac
  platforms=$(xcrun vtool -show-build "$binary" 2> /dev/null | sed -n 's/^ *platform //p' | LC_ALL=C sort -u | tr '\n' ' ')
  platforms=${platforms% }
  case "$platforms" in
    IOS) : ;;
    '') add_problem "$label states no build platform: it has no LC_BUILD_VERSION, so it can't be proven an iOS binary." ;;
    *) add_problem "$label is built for '${platforms}', not iOS." ;;
  esac
  minos=$(xcrun vtool -show-build "$binary" 2> /dev/null | sed -n 's/^ *minos //p' | head -1)
  if [ -n "$minos" ] && [ -n "$min_os" ] && [ "$minos" != "$min_os" ]; then
    add_warning "$label is built for iOS $minos or later while Info.plist says $min_os."
  fi
}

if [ -n "$executable" ]; then
  check_macho "$app/$executable" "the executable $executable"
  if [ -f "$app/$executable" ] && [ ! -x "$app/$executable" ]; then
    add_problem "the executable $executable has no execute permission."
  fi
fi

# Bundles linked into the app: an extension or a framework is where a simulator slice would hide. Found with find
# rather than a glob, which in zsh fails outright when it matches nothing.
find "$app" -maxdepth 1 -type d -name 'Frameworks' > "$work/frameworks-dir.txt"
while IFS= read -r frameworks_dir; do
  find "$frameworks_dir" -maxdepth 1 -type d -name '*.framework' > "$work/frameworks.txt"
  while IFS= read -r framework; do
    name=$(basename "$framework" .framework)
    check_macho "$framework/$name" "the framework $name"
    [ ! -d "$framework/_CodeSignature" ] || add_problem "the framework $name is signed: its _CodeSignature is inside it."
  done < "$work/frameworks.txt"
  find "$frameworks_dir" -maxdepth 1 -type f -name '*.dylib' > "$work/dylibs.txt"
  while IFS= read -r dylib; do
    check_macho "$dylib" "the library $(basename "$dylib")"
  done < "$work/dylibs.txt"
done < "$work/frameworks-dir.txt"

find "$app" -maxdepth 1 -type d -name 'PlugIns' > "$work/plugins-dir.txt"
while IFS= read -r plugins_dir; do
  find "$plugins_dir" -maxdepth 1 -type d -name '*.appex' > "$work/extensions.txt"
  while IFS= read -r extension; do
    label=$(basename "$extension" .appex)
    extension_plist=$extension/Info.plist
    if [ ! -f "$extension_plist" ]; then
      add_problem "the extension $label holds no Info.plist."
      continue
    fi
    plutil -lint "$extension_plist" > /dev/null || add_problem "the extension $label's Info.plist doesn't lint."
    extension_exe=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$extension_plist" 2> /dev/null || true)
    [ -n "$extension_exe" ] || add_problem "the extension $label names no CFBundleExecutable."
    [ -z "$extension_exe" ] || check_macho "$extension/$extension_exe" "the extension $label"
    extension_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$extension_plist" 2> /dev/null || true)
    case "$extension_id" in
      "$bundle_id".*) : ;;
      '') : ;;
      *) add_problem "the extension $label's bundle identifier '$extension_id' isn't under the app's $bundle_id." ;;
    esac
  done < "$work/extensions.txt"
done < "$work/plugins-dir.txt"

# --- dynamic dependencies ---------------------------------------------------------------------------------------

# otool -L lists what the loader will look for. A path from this Mac in a release means the app can't start on a
# phone at all.
if [ -n "$executable" ] && [ -f "$app/$executable" ]; then
  otool -L "$app/$executable" 2> /dev/null | tail -n +2 | sed 's/ (compatibility version.*$//' | sed 's/^[[:space:]]*//' > "$work/dependencies.txt"
  while IFS= read -r dependency; do
    [ -n "$dependency" ] || continue
    case "$dependency" in
      /System/Library/*|/usr/lib/*) : ;;
      @rpath/libswift*.dylib|@rpath/libobjc*.dylib) : ;;
      @rpath/*|@loader_path/*|@executable_path/*)
        relative=${dependency#@rpath/}
        relative=${relative#@loader_path/}
        relative=${relative#@executable_path/}
        if ! find "$app" -path "*/$relative" -print -quit 2> /dev/null | grep -q .; then
          add_problem "the app loads $dependency, which isn't inside it."
        fi
        ;;
      /Users/*|/opt/*|/usr/local/*|*DerivedData*|*/Xcode*.app/*)
        add_problem "the app loads '$dependency', a path from the Mac that built it."
        ;;
      *)
        add_problem "the app loads '$dependency', which is neither a system library nor a path inside the app."
        ;;
    esac
  done < "$work/dependencies.txt"
fi

# --- signing state ----------------------------------------------------------------------------------------------

[ ! -d "$app/_CodeSignature" ] || add_problem "the app is already signed: _CodeSignature is inside it."
nested_signature=$(find "$app" -mindepth 2 -maxdepth 3 -name _CodeSignature -print -quit)
if [ -n "$nested_signature" ]; then
  add_problem "a nested component is signed: ${nested_signature#"$app/"}"
fi
profile=$(find "$app" -name embedded.mobileprovision -print -quit)
[ -z "$profile" ] || add_problem "a provisioning profile is inside: $(basename "$profile")"
symbols=$(find "$app" -name '*.dSYM' -print -quit)
[ -z "$symbols" ] || add_problem "debug symbols are inside: $(basename "$symbols")"

signing_status=unsigned
signature=$(codesign -dv "$app" 2>&1 || true)
case "$signature" in
  *'not signed at all'*) signing_status=unsigned ;;
  *'Signature=adhoc'*)
    signing_status=adhoc
    add_problem "the app carries an ad hoc signature, which a signer would have to replace anyway."
    ;;
  *Authority=*|*'Signature size='*)
    signing_status=signed
    add_problem "the app is signed: ${signature%%$'\n'*}"
    ;;
  *)
    add_problem "codesign can't be sure what the app is: ${signature%%$'\n'*}"
    ;;
esac
# A Mach-O signature blob is not a signature a phone would trust, but it is not nothing either, and a report that
# called the app completely unsigned while it held one would be wrong.
if [ -n "$executable" ] && [ -f "$app/$executable" ]; then
  if otool -l "$app/$executable" 2> /dev/null | grep -q LC_CODE_SIGNATURE; then
    [ "$signing_status" = unsigned ] && signing_status='unsigned, with an empty LC_CODE_SIGNATURE'
  fi
fi

# --- resources --------------------------------------------------------------------------------------------------

icon=$(pb :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName)
if [ -n "$icon" ] && [ ! -f "$app/Assets.car" ]; then
  add_problem "the icon $icon has no Assets.car to come from."
fi
[ ! -f "$app/Assets.car" ] || [ -s "$app/Assets.car" ] || add_problem "Assets.car is empty."
[ -n "$(pb CFBundleDisplayName)" ] || add_warning "no CFBundleDisplayName: the home screen would show $bundle_id's last part."

# --- the verdict ------------------------------------------------------------------------------------------------

if [ -n "$warning_list" ]; then
  printf 'warnings for %s:\n%s\n' "$(basename "$ipa")" "$warning_list" >&2
fi
if [ -n "$problems" ]; then
  printf 'error: %s is not an unsigned build for a physical iPhone:\n%s\n' "$(basename "$ipa")" "$problems" >&2
  exit 1
fi

if [ "$quiet" -eq 0 ]; then
  printf 'Payload/%s: %s %s (%s), iOS %s or later, %s, built for iPhoneOS, %s.\n' \
    "$appname" "$bundle_id" "$version" "$build_number" "$min_os" "$(lipo -archs "$app/$executable" 2> /dev/null || echo '?')" "$signing_status"
  printf 'The app is %s; %s is %s.\n' "$(du -sh "$app" | cut -f1)" "$(basename "$ipa")" "$(du -sh "$ipa" | cut -f1)"
  printf 'The .ipa is a build for a physical iPhone, ready to sign.\n'
fi
