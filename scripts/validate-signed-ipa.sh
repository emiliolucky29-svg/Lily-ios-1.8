#!/usr/bin/env bash
# Reads a signed .ipa the way a Mac can, rather than trusting that installing it will work: the bundle it runs as,
# the App ID and team its profile authorises, the entitlements its signature carries, whether the profile
# authorises each of them, and whether the Spatial Audio Profile entitlement and a long-form audio route are there.
#
#   bash scripts/validate-signed-ipa.sh artifacts/Lily.ipa
#   bash scripts/validate-signed-ipa.sh artifacts/Lily.ipa --require-spatial-audio
#
# It stays unexecutable, so call it with bash: `scripts/validate-signed-ipa.sh` alone may be refused.
#
# Exit status 0 means every mandatory check passed. An unsigned IPA is refused with the reason: scripts/validate-ipa.sh
# checks the unsigned build, its structure and its platform. Nothing sensitive is printed: no certificate, password,
# Apple ID or device UDID.
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
root=$(cd -- "$script_dir/.." && pwd -P)

usage() {
  cat <<'EOF'
Checks a signed .ipa: its identifier, team, profile, signature and entitlements.

  scripts/validate-signed-ipa.sh PATH [--expected-bundle-id ID] [--require-spatial-audio] [--quiet]

  --require-spatial-audio  fail when com.apple.developer.spatial-audio.profile-access isn't in both the
                           signature and the provisioning profile, rather than warn.
EOF
}

ipa=""
expected_bundle_id=""
require_spatial=0
quiet=0
while [ $# -gt 0 ]; do
  case "$1" in
    --ipa|--expected-bundle-id)
      [ $# -ge 2 ] || { printf 'error: %s needs a value\n' "$1" >&2; exit 2; }
      option=$1
      value=$2
      shift 2
      case "$option" in
        --ipa) ipa=$value ;;
        --expected-bundle-id) expected_bundle_id=$value ;;
      esac
      ;;
    --require-spatial-audio) require_spatial=1; shift ;;
    --quiet) quiet=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) printf 'error: unknown option %s (try --help)\n' "$1" >&2; exit 2 ;;
    *) [ -z "$ipa" ] || { printf 'error: unexpected argument %s\n' "$1" >&2; exit 2; }; ipa=$1; shift ;;
  esac
done

ipa=${ipa:-artifacts/Lily.ipa}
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
exit_report() {
  if [ -n "$warning_list" ]; then
    printf '\nwarnings (not failures):\n%s\n' "$warning_list"
  fi
  if [ -n "$problems" ]; then
    printf '\nsigned IPA validation failed:\n%s\n' "$problems" >&2
    exit 1
  fi
  [ "$quiet" -eq 1 ] || printf '\nsigned IPA validation passed: no mandatory check failed.\n'
}

mkdir -p "$root/build/tmp"
work=$(mktemp -d "${LILY_IPA_TMP:-$root/build/tmp}/signed.XXXXXX")
cleanup() { rm -rf "$work" 2> /dev/null || true; }
trap cleanup EXIT

# PlistBuddy, quietly, or nothing: a missing key is an empty answer, not a failure.
pb() { /usr/libexec/PlistBuddy -c "$1" "$2" 2> /dev/null || true; }
# The top-level keys of a plist's dictionary, best effort: a nested list's items carry no colon.
keys_of() { plutil -convert json -o - "$1" 2> /dev/null | tr ',' '\n' | sed -n 's/^[[:space:]]*"\([^"]*\)":.*/\1/p'; }

# --- the container ---------------------------------------------------------------------------------------------

size=$(stat -f%z "$ipa")
[ "$size" -gt 0 ] || die "$ipa is empty."
[ "$(head -c 2 "$ipa")" = "PK" ] || die "$ipa isn't a zip: its first bytes aren't PK."
unzip -tq "$ipa" > /dev/null 2>&1 || die "$ipa is a zip, but damaged: unzip -t reports an error."
unzip -Z1 "$ipa" > "$work/entries.txt" 2> /dev/null || die "$ipa's file list can't be read."
absolute_entries=$(grep -c '^/' "$work/entries.txt" || true)
[ "${absolute_entries:-0}" -eq 0 ] || add_problem "it holds $absolute_entries entries with an absolute path."
traversal=$(grep -cE '(^|/)\.\.(/|$)' "$work/entries.txt" || true)
[ "${traversal:-0}" -eq 0 ] || add_problem "it holds $traversal entries that climb out of the directory they unpack into."

unzip -q "$ipa" -d "$work/unpacked" || die "$ipa couldn't be unpacked."
app=$(find "$work/unpacked/Payload" -maxdepth 1 -name '*.app' -type d 2> /dev/null | head -2)
[ -n "$app" ] || die "Payload holds no .app: this isn't an IPA."
count=$(printf '%s\n' "$app" | grep -c . || true)
[ "${count:-0}" -eq 1 ] || add_problem "Payload holds $count apps, not one."

info="$app/Info.plist"
executable_name=$(pb 'Print :CFBundleExecutable' "$info")
bundle_id=$(pb 'Print :CFBundleIdentifier' "$info")
executable="$app/$executable_name"
[ -f "$executable" ] || die "the app has no executable at '${executable_name:-missing}'."

# --- what the bundle says it is ---------------------------------------------------------------------------------

[ -n "$bundle_id" ] || add_problem "Info.plist has no CFBundleIdentifier."
if [ -n "$expected_bundle_id" ] && [ "$bundle_id" != "$expected_bundle_id" ]; then
  add_problem "the bundle is '${bundle_id:-missing}', not the expected '$expected_bundle_id'."
fi
version=$(pb 'Print :CFBundleShortVersionString' "$info")
build=$(pb 'Print :CFBundleVersion' "$info")
minimum=$(pb 'Print :MinimumOSVersion' "$info")
package_type=$(pb 'Print :CFBundlePackageType' "$info")
[ "$package_type" = APPL ] || add_problem "CFBundlePackageType is '${package_type:-missing}', not APPL."
backgrounds=$(/usr/libexec/PlistBuddy -c 'Print :UIBackgroundModes' "$info" 2> /dev/null || true)
printf '%s' "$backgrounds" | grep -q audio || add_problem "UIBackgroundModes doesn't carry 'audio': playback stops in the background."
route_policy=$(pb 'Print :AVInitialRouteSharingPolicy' "$info")
[ "$route_policy" = LongFormAudio ] || add_warning "AVInitialRouteSharingPolicy is '${route_policy:-missing}', not LongFormAudio."

# --- the signature ---------------------------------------------------------------------------------------------

signature="$app/_CodeSignature"
[ -d "$signature" ] || add_problem "the app holds no _CodeSignature: it isn't signed."
if codesign --verify --strict "$app" > /dev/null 2>&1; then
  signed=yes
else
  signed=no
  add_problem "codesign --verify --strict fails on the app: its signature doesn't match its contents."
fi
signing=$(codesign -dv "$app" 2>&1 || true)
if printf '%s' "$signing" | grep -q 'Signature=adhoc'; then
  identity="ad hoc"
elif printf '%s' "$signing" | grep -q 'Authority='; then
  identity=$(printf '%s' "$signing" | sed -n 's/^Authority=//p' | head -1)
else
  identity="unknown"
fi
printf '%s' "$signing" | grep -q 'TeamIdentifier=' || add_warning "the signature names no TeamIdentifier."

codesign -d --entitlements :- "$app" > "$work/entitlements.plist" 2> /dev/null || true
if [ ! -s "$work/entitlements.plist" ]; then
  add_problem "the app's signature carries no entitlements: it was signed without an entitlements file, or isn't signed."
  entitlements=""
else
  entitlements="$work/entitlements.plist"
fi

# --- the provisioning profile ----------------------------------------------------------------------------------

profile="$app/embedded.mobileprovision"
if [ ! -f "$profile" ]; then
  add_problem "the app holds no embedded.mobileprovision: it can't be installed on a device from this file."
  profile_ok=0
else
  profile_ok=1
  if security cms -D -i "$profile" > "$work/profile.plist" 2> /dev/null; then
    :
  else
    add_problem "embedded.mobileprovision doesn't decode with security cms: it's damaged or isn't a profile."
    profile_ok=0
  fi
fi

team_id=""
app_id=""
profile_name=""
expiry_text=""
if [ "$profile_ok" -eq 1 ]; then
  profile_name=$(pb 'Print :Name' "$work/profile.plist")
  app_id=$(pb 'Print :Entitlements:application-identifier' "$work/profile.plist")
  team_id=$(pb 'Print :Entitlements:com.apple.developer.team-identifier' "$work/profile.plist")
  expiry_text=$(pb 'Print :ExpirationDate' "$work/profile.plist")
  [ -n "$app_id" ] || add_problem "the profile authorises no application-identifier."
  [ -n "$team_id" ] || add_problem "the profile names no com.apple.developer.team-identifier."
  if printf '%s' "$(pb 'Print :ProvisionedDevices' "$work/profile.plist")" | grep -q .; then
    kind="development, with a device list"
  else
    kind="distribution, with no device list"
  fi
  if [ -n "$expiry_text" ]; then
    expiry_epoch=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$expiry_text" +%s 2> /dev/null || true)
    if [ -z "$expiry_epoch" ]; then
      add_warning "the profile's ExpirationDate '${expiry_text}' can't be read here; check it by hand."
    elif [ "$expiry_epoch" -le "$(date -u +%s)" ]; then
      add_problem "the profile expired on $expiry_text: an iPhone refuses it."
    fi
  else
    add_warning "the profile carries no ExpirationDate."
  fi

  # The profile's App ID: an explicit one names the bundle, a wildcard one ends in '*'.
  if [ -n "$app_id" ]; then
    case "$app_id" in
      *.*)
        prefix=${app_id%%.*}
        suffix=${app_id#*.}
        case "$suffix" in
          *'*')
            stripped=${suffix%\*}
            case "$bundle_id" in
              "$stripped"*) wildcard="wildcard, matching '$bundle_id'; a wildcard profile can't carry every entitlement" ;;
              *) add_problem "the profile's wildcard App ID '$suffix' doesn't match the bundle '$bundle_id'." ;;
            esac
            ;;
          *)
            if [ "$suffix" = "$bundle_id" ]; then
              wildcard="explicit, matching '$bundle_id'"
            else
              add_problem "the profile authorises '$suffix', not the bundle '$bundle_id'."
            fi
            ;;
        esac
        ;;
      *) add_problem "the profile's application-identifier '${app_id}' has no App ID prefix." ;;
    esac
  fi

  # Each entitlement the signature carries has to be authorised by the profile. PlistBuddy reads a key by its colons,
  # so an entitlement's own dots are part of its name.
  if [ -n "$entitlements" ]; then
    for key in $(keys_of "$entitlements"); do
      value=$(pb "Print :Entitlements:${key}" "$work/profile.plist")
      case "$value" in
        "") add_problem "the signature carries '$key', which the profile doesn't authorise: a device refuses the install." ;;
        false) add_problem "the profile has '$key' off, so the signature's 'true' isn't authorised." ;;
      esac
    done
  fi
fi

# --- app extensions ----------------------------------------------------------------------------------------------

extensions=$(find "$app/PlugIns" -maxdepth 1 -name '*.appex' -type d 2> /dev/null || true)
extension_count=0
find "$app/PlugIns" -maxdepth 1 -name '*.appex' -type d > "$work/extensions.txt" 2> /dev/null || true
while IFS= read -r extension; do
  [ -n "$extension" ] || continue
  extension_count=$((extension_count + 1))
  extension_info="$extension/Info.plist"
  extension_id=$(pb 'Print :CFBundleIdentifier' "$extension_info")
  extension_profile="$extension/embedded.mobileprovision"
  [ -n "$extension_id" ] || add_problem "an extension has no CFBundleIdentifier."
  [ -f "$extension_profile" ] || add_problem "the extension '${extension_id:-unnamed}' holds no profile of its own."
  if [ -f "$extension_profile" ] && security cms -D -i "$extension_profile" > "$work/extension.plist" 2> /dev/null; then
    extension_app_id=$(pb 'Print :Entitlements:application-identifier' "$work/extension.plist")
    if [ -n "$extension_app_id" ] && [ -n "$extension_id" ]; then
      case "$extension_app_id" in
        *."$extension_id") : ;;
        *'*')
          stripped=${extension_app_id%\*}
          case "$extension_id" in
            "$stripped"*) : ;;
            *) add_problem "the extension's profile authorises '$extension_app_id', not '$extension_id'." ;;
          esac
          ;;
        *) add_problem "the extension's profile authorises '$extension_app_id', not '$extension_id'." ;;
      esac
    fi
  fi
done < "$work/extensions.txt"

# --- what the audio needs ----------------------------------------------------------------------------------------

spatial="com.apple.developer.spatial-audio.profile-access"
spatial_signature=no
spatial_profile=no
if [ -n "$entitlements" ] && [ "$(pb "Print :${spatial}" "$entitlements")" = true ]; then
  spatial_signature=yes
fi
if [ "$profile_ok" -eq 1 ] && [ "$(pb "Print :Entitlements:${spatial}" "$work/profile.plist")" = true ]; then
  spatial_profile=yes
fi
if [ "$spatial_signature" = yes ] && [ "$spatial_profile" = yes ]; then
  spatial_state="present in both the signature and the profile"
elif [ "$spatial_signature" = yes ]; then
  spatial_state="in the signature, not in the profile"
elif [ "$spatial_profile" = yes ]; then
  spatial_state="in the profile, not in the signature"
else
  spatial_state="absent from both"
fi
if [ "$require_spatial" -eq 1 ]; then
  [ "$spatial_state" = "present in both the signature and the profile" ] || add_problem \
    "$spatial is $spatial_state: Apple applies the personalized spatial audio profile only when both carry it."
else
  [ "$spatial_state" = "present in both the signature and the profile" ] || add_warning \
    "$spatial is $spatial_state. Apple's page documents it for AVAudioEngine, AUSpatialMixer and PHASE; \
a profile that doesn't carry it can't be signed with it. Sign with a paid set-up that enables the Spatial Audio \
Profile capability, then install again."
fi

# --- the report -------------------------------------------------------------------------------------------------

plan=$(pb 'Print :Entitlements:get-task-allow' "$work/profile.plist")
if [ "$profile_ok" -eq 1 ]; then
  printf 'profile: %s, %s, team %s, expires %s, get-task-allow %s\n' \
    "${profile_name:-unnamed}" "${kind:-unknown}" "${team_id:-unknown}" "${expiry_text:-unknown}" "${plan:-absent}"
  printf 'app id: %s (%s)\n' "${app_id:-unknown}" "${wildcard:-unknown}"
fi
printf 'bundle: %s, version %s (%s), minimum iOS %s, executable %s\n' \
  "${bundle_id:-missing}" "${version:-missing}" "${build:-missing}" "${minimum:-missing}" "${executable_name:-missing}"
printf 'signature: %s, %s, extensions %s\n' "$identity" "$signed" "$extension_count"
printf 'spatial: %s\n' "$spatial_state"
printf 'note: team, App ID and entitlements are read from the signature and the profile only; nothing secret is printed.\n'

exit_report
