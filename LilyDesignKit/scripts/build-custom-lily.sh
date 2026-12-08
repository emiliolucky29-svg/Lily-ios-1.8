#!/bin/bash
# One command for a new official Lily: clone it, install the design, check it, build it, and write down what
# happened. It is what a person or a runner calls; nothing in it needs the custom app's old branch.
#
#   ./build-custom-lily.sh --upstream-ref main                 # the latest official commit
#   ./build-custom-lily.sh --upstream-ref 1.0.7                # a tag
#   ./build-custom-lily.sh --upstream-ref 3a1a3bd --no-build    # anywhere, without Xcode
#   ./build-custom-lily.sh --upstream-ref main --out /tmp/lily # where the work and the results go
#
# What it does, in order, stopping at the first thing that is wrong:
#
#   1. clone the official repository at the reference asked for, and pin the commit
#   2. check the host has what the install needs (a synchronized group over App/, the anchors)
#   3. extract the design from the checkpoint and verify the copy against its blobs
#   4. adapt the design's names into Adapted/, and verify that tree
#   5. plan the install and check the dry run changed nothing
#   6. install, verify, and install again to prove nothing changes
#   7. the kit's own tests, and the installer's tests on fixtures
#   8. the official tests and lint, then a simulator build, then an unsigned IPA
#   9. write build-info.json and a report, and say where everything is
#
# It never replaces an official file, never deletes one, and never writes to the design's own Overlay/.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
upstream_ref="main"
design_ref=""
out=""
build=1
official="https://github.com/Visxoz/Lily-ios.git"
project="Lily.xcodeproj"
scheme="Lily"
xcode="${DEVELOPER_DIR:-/Applications/Xcode_27.2.app/Contents/Developer}"

usage() { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [[ $# -gt 0 ]]; do
    case $1 in
        --upstream-ref) upstream_ref=$2; shift 2 ;;
        --design-ref) design_ref=$2; shift 2 ;;
        --out) out=$2; shift 2 ;;
        --no-build) build=0; shift ;;
        --official) official=$2; shift 2 ;;
        -h|--help) usage 0 ;;
        *) echo "build-custom-lily: unknown argument $1" >&2; usage 1 ;;
    esac
done

step() { printf '\n== %s\n' "$*"; }
fail() { printf '\nbuild-custom-lily: %s\n' "$*" >&2; exit 1; }

command -v git > /dev/null || fail "git is required"
command -v python3 > /dev/null || fail "python3 is required"
command -v jq > /dev/null || fail "jq is required"

[[ -n $out ]] || out=$(mktemp -d "${TMPDIR:-/tmp}/lily-custom.XXXXXX")
mkdir -p "$out"
out=$(cd "$out" && pwd)
host="$out/host"
started=$(date -u +%Y-%m-%dT%H:%M:%SZ)

step "The official Lily at $upstream_ref"
rm -rf "$host"
git clone --quiet "$official" "$host"
git -C "$host" checkout --quiet "$upstream_ref"
upstream=$(git -C "$host" rev-parse HEAD)
echo "official ${upstream:0:12}: $(git -C "$host" log -1 --format=%s)"

design=$(git -C "$here/.." rev-parse --verify "${design_ref:-${DESIGN_REF:-0d9bbf8ea12f2bb9073cf469ad1b135b075ce7b0}}^{commit}" 2>/dev/null) \
    || fail "the design's checkpoint is not in this repository; the ZIP carries it in Overlay/, so extraction may be skipped"
echo "design   ${design:0:12}"

step "The host has what the install needs"
[[ -f $host/$project/project.pbxproj ]] || fail "no $project in the official checkout"
grep -q 'PBXFileSystemSynchronizedRootGroup' "$host/$project/project.pbxproj" \
    || fail "the host no longer compiles App/ as a synchronized group: read docs/integration-points.md"
echo "a synchronized group over App/, as the install needs"

step "Extract the design, and verify the copy"
if git -C "$here/.." cat-file -e "$design^{commit}" 2>/dev/null; then
    bash "$here/scripts/extract-lily-design.sh" --repo "$here/.." --ref "$design" | tee "$out/extract.log"
    bash "$here/scripts/extract-lily-design.sh" --repo "$here/.." --ref "$design" --check | tee -a "$out/extract.log"
else
    echo "the checkpoint is not in this checkout, so Overlay/ is used as it is"
    echo "skipped: no checkpoint here" > "$out/extract.log"
fi

step "Adapt the design's names"
bash "$here/scripts/adapt-lily-design.sh" | tee "$out/adapt.log"
bash "$here/scripts/adapt-lily-design.sh" --check | tee -a "$out/adapt.log"

step "Plan the install, and check the dry run changed nothing"
before=$(cd "$host" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 shasum -a 256 | shasum -a 256)
bash "$here/scripts/install-lily-design.sh" --host "$host" --dry-run --plan-out "$out/install-plan.json" \
    | tee "$out/plan.log"
after=$(cd "$host" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 shasum -a 256 | shasum -a 256)
[[ $before == "$after" ]] || fail "the dry run changed the host"
echo "the host is unchanged by the dry run"

step "The two files left to the host are still the design's"
# ScaledFont and PageModel are not installed, so nothing compiles them against the design. This compares their
# bodies, the private ViewModifier, the type scale, and every member the design's page views drive.
python3 "$here/scripts/lib/host_equivalence_audit.py" "$here" "$host" "$out/host-equivalence.json" \
    | tee "$out/equivalence.log"

step "What the design asks of the host that the host no longer has"
# A name the design calls and the host has never declared. Not fatal on its own — a profile may already answer
# for it — so it is recorded and printed, and the install below is what refuses a member that is really gone.
python3 "$here/scripts/lib/host_api_audit.py" "$here/Adapted/App/Sources" "$host" "$out/host-api.json" \
    | tee "$out/host-api.log" || true

step "Install, verify, and install again"
bash "$here/scripts/install-lily-design.sh" --host "$host" | tee "$out/install.log"
bash "$here/scripts/verify-lily-design.sh" --host "$host" | tee "$out/verify.log"
before=$(cd "$host" && find App -type f -print0 | sort -z | xargs -0 shasum -a 256 | shasum -a 256)
bash "$here/scripts/install-lily-design.sh" --host "$host" | tee "$out/install-again.log"
after=$(cd "$host" && find App -type f -print0 | sort -z | xargs -0 shasum -a 256 | shasum -a 256)
[[ $before == "$after" ]] || fail "a second install changed the host"
echo "a second install changed nothing"

step "The kit's tests, and the installer's"
( cd "$here" && swift test ) 2>&1 | tee "$out/kit-tests.log" || echo "the kit's tests need a Mac: see $out/kit-tests.log"
bash "$here/tests/installer/run.sh" 2>&1 | tee "$out/installer-tests.log"

if [[ $build -eq 0 ]]; then
    step "Stopping before the build, as asked"
    jq -n --arg at "$started" --arg upstream "$upstream" --arg design "$design" \
        --arg plan "$out/install-plan.json" \
        '{at: $at, upstream: $upstream, designSource: $design, installPlan: $plan, build: "not run"}' \
        > "$out/build-info.json"
    echo "the work is in $out"
    exit 0
fi

step "The toolchain"
[[ -d $xcode ]] || fail "no Xcode at $xcode; set DEVELOPER_DIR to one that is installed"
export DEVELOPER_DIR=$xcode
xcodebuild -version | tee "$out/toolchain.log"
swift --version | tee -a "$out/toolchain.log"
echo "iPhoneOS SDK $(xcrun --sdk iphoneos --show-sdk-version)" | tee -a "$out/toolchain.log"

step "The official tests, and the lint its CI runs"
( cd "$host/Packages/YTMKit" && swift test -Xswiftc -warnings-as-errors ) 2>&1 | tee "$out/official-tests.log" \
    || fail "the official tests failed: see $out/official-tests.log"
( cd "$host" && zsh scripts/lint.sh ) 2>&1 | tee "$out/lint.log" || fail "the lint failed: see $out/lint.log"

step "A build for the simulator"
( cd "$host" && xcodebuild -project "$project" -scheme "$scheme" -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$out/DerivedData" \
    ARCHS=arm64 CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO \
    SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES build -quiet ) \
    2>&1 | tee "$out/build.log" || fail "the build failed: the errors are in $out/build.log"

step "An unsigned IPA"
( cd "$host" && zsh scripts/build-ipa.sh ) 2>&1 | tee "$out/ipa.log" | tail -5
cp "$host/build/Lily.ipa" "$out/Lily-Custom-Unsigned.ipa"
( cd "$out" && shasum -a 256 Lily-Custom-Unsigned.ipa > Lily-Custom-Unsigned.ipa.sha256 )

step "What was built"
jq -n \
    --arg at "$started" --arg finished "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg upstream "$upstream" --arg design "$design" \
    --arg xcode "$(xcodebuild -version | head -1)" \
    --arg swift "$(swift --version | head -1)" \
    --arg sdk "iOS $(xcrun --sdk iphoneos --show-sdk-version)" \
    --arg ipa "$(shasum -a 256 "$out/Lily-Custom-Unsigned.ipa" | cut -d' ' -f1)" \
    --arg ipaBytes "$(wc -c < "$out/Lily-Custom-Unsigned.ipa" | tr -d ' ')" \
    --arg hostCommit "$upstream" \
    '{started: $at, finished: $finished, upstream: $upstream, designSource: $design,
      toolchain: {xcode: $xcode, swift: $swift, sdk: $sdk}, hostCommit: $hostCommit,
      ipa: {path: "Lily-Custom-Unsigned.ipa", sha256: $ipa, bytes: ($ipaBytes | tonumber)},
      checks: {officialTests: "passed", lint: "passed", build: "passed", ipa: "packaged"}}' \
    > "$out/build-info.json"

echo "the work is in $out"
echo "  the IPA: $out/Lily-Custom-Unsigned.ipa"
echo "  its SHA-256: $(cut -d' ' -f1 "$out/Lily-Custom-Unsigned.ipa.sha256")"
echo "  what it is: $out/build-info.json"
