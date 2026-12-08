#!/bin/bash
# The installer's own tests, on throwaway fixtures. No Xcode, no Mac: these run anywhere bash and git do.
#
#   bash LilyDesignKit/tests/installer/run.sh
#
# Each case builds a small git repository that looks like the parts of Lily the install touches, runs the
# installer against it, and checks what happened. The negative cases must fail *and* leave the fixture
# exactly as it was; a case that passes by not failing is the bug this file exists to catch.
set -uo pipefail

here=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/lilydesign-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT

passed=0
failed=0
failures=()
note() { printf '\n== %s\n' "$*"; }
ok() { printf '  PASS  %s\n' "$*"; passed=$((passed + 1)); }
bad() { printf '  FAIL  %s\n' "$*"; failures+=("$*"); failed=$((failed + 1)); }
detail() { printf '        %s\n' "$*"; failures+=("    $*"); }

# ---------------------------------------------------------------- the fixture

fixture() { # <path>
    local root=$1
    mkdir -p "$root/App/Sources/Shell" "$root/App/Sources/Pages" "$root/App/Sources/Theme" \
             "$root/App/Sources/Components" "$root/Lily.xcodeproj" "$root/Packages/YTMKit/Sources"
    cat > "$root/App/Sources/Shell/RootView.swift" <<'SWIFT'
import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            Tab(value: AppTab.home) {
                TabRoot(tab: .home, transition: transition) { PageScreen(route: .home) }
            }
            Tab(value: AppTab.explore) {
                TabRoot(tab: .explore, transition: transition) { PageScreen(route: .explore) }
            }
            Tab(value: AppTab.library) {
                TabRoot(tab: .library, transition: transition) { LibraryScreen() }
            }
            Tab(value: AppTab.history) {
                TabRoot(tab: .history, transition: transition) { HistoryScreen() }
            }
        }
        .fullScreenCover(item: presented { $0 == .nowPlaying }) { SheetContent(sheet: $0) }
        .environment(\.theme, app.theme)
    }

    @Namespace private var transition
    @Environment(AppModel.self) private var app
}

struct SheetContent: View {
    var body: some View {
        Group {
            switch sheet {
            case .nowPlaying:
                NowPlayingScreen()
            }
        }
    }
}
SWIFT
    cat > "$root/App/Sources/Shell/TabRoot.swift" <<'SWIFT'
import SwiftUI

struct TabRoot<Content: View>: View {
    let tab: AppTab
    let transition: Namespace.ID
    let content: Content

    var body: some View {
        NavigationStack {
            content.navigationDestination(for: Route.self) { route in
                Group {
                    switch route {
                    case .downloads:
                        DownloadsScreen()
                    default:
                        PageScreen(route: route)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                MiniPlayer(tab: tab, transition: transition)
            }
        }
    }
}
SWIFT
    cat > "$root/App/Sources/Theme/Theme.swift" <<'SWIFT'
import SwiftUI

nonisolated struct Theme: Equatable, Sendable {
    let accent: Color
    var accentGradient: LinearGradient { LinearGradient(colors: [accent], startPoint: .top, endPoint: .bottom) }
    static let titleShade = Color.black.opacity(0.75)
    /// A member the design also adds to one of its own types, so a block wrongly taken for the host's loses it.
    static let color = Color.black
}
SWIFT
    cat > "$root/App/Sources/Pages/PageScreen.swift" <<'SWIFT'
import SwiftUI

struct PageScreen: View {
    let route: Route
    var body: some View { EmptyView() }
}
SWIFT
    cat > "$root/Lily.xcodeproj/project.pbxproj" <<'PBX'
// !$*UTF8*$!
{
	objects = {
		AA0000000000000000000S01 /* App */ = {
			isa = PBXFileSystemSynchronizedRootGroup;
			path = App;
			sourceTree = "<group>";
		};
	};
}
PBX
    printf 'import Foundation\n' > "$root/Packages/YTMKit/Sources/Kit.swift"
    git -C "$root" init --quiet
    git -C "$root" config user.name "fixture"
    git -C "$root" config user.email "fixture@example.invalid"
    git -C "$root" add -A
    git -C "$root" commit --quiet -m "a fixture that looks like the parts the install touches"
}

# Every tracked and untracked file, with its digest: the state the installer must not change unless it says so.
state() { # <root>
    ( cd "$1" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 shasum -a 256 | shasum -a 256 )
}

install() { # <root> [extra arguments]
    local root=$1
    shift
    bash "$here/scripts/install-lily-design.sh" --host "$root" "$@" 2>&1
}

note "The kit is where the tests expect it"
for required in docs/extraction-manifest.json docs/adaptation-report.json Integration/composition.json \
                Adapted/App/Sources Integration/LilyHostAdapter/LilyDesignBridge.swift; do
    if [[ -e $here/$required ]]; then ok "$required"; else bad "$required is missing: run the extraction and adaptation first"; fi
done
if [[ $failed -gt 0 ]]; then
    printf '\n%d passed, %d failed: the kit is not ready to test\n' "$passed" "$failed"
    exit 1
fi

# The first real build's two errors were here: the theme file's repeated `extension RGB` and `extension Color`
# blocks are removed, and the removal used to leave the `nonisolated` in front of each one behind, on a line of
# its own, which the compiler reports as an expression at the top level. The removal is checked, not assumed.
note "The theme file's repeated extensions are gone, and nothing of them is left behind"
adapted_theme="$here/Adapted/App/Sources/Theme/Theme.swift"
if [[ -f $adapted_theme ]]; then
    ok "the adapted theme file is there"
    for block in 'extension RGB' 'extension Color'; do
        if grep -q "^\(nonisolated \)\{0,1\}$block" "$adapted_theme"; then
            bad "$block is still in the adapted theme file"
        else
            ok "$block is gone"
        fi
    done
    dangling=$(grep -nE '^[[:space:]]*(nonisolated|public|internal|package|private|fileprivate)[[:space:]]*$' "$adapted_theme" || true)
    if [[ -z $dangling ]]; then
        ok "no line holds a modifier on its own"
    else
        bad "these lines hold a modifier on its own: $(printf '%s ' $dangling)"
    fi
    last=$(tail -1 "$adapted_theme")
    [[ $last == "}" ]] && ok "the file ends with a declaration's closing brace" \
        || bad "the file ends with '$last'"
    grep -q 'RGB.white\|\.mixed(with:' "$adapted_theme" && ok "the design still reads the host's RGB members" \
        || bad "the design's RGB members are neither here nor obviously the host's"
else
    bad "Adapted/App/Sources/Theme/Theme.swift is missing"
fi

note "The Image(icon:) the host also declares is not ours to keep"
# The third real build's `ambiguous use of 'add'` in the host's own YourFilesScreen: `Image(icon: .add)`, with the
# design's `extension Image { init(icon:) }` beside the host's. The design never calls it, so it goes with the
# other blocks the host declares.
adapted_icons="$here/Adapted/App/Sources/Theme/Icons.swift"
if [[ -f $adapted_icons ]]; then
    grep -q '^extension Image' "$adapted_icons" && bad "extension Image is still in the adapted Icons" \
        || ok "the Image(icon:) the host declares is gone from the design's copy"
else
    bad "Adapted/App/Sources/Theme/Icons.swift is missing"
fi
calls=$(grep -rn 'Image(icon:' "$here/Overlay/App/Sources" | wc -l | tr -d ' ')
[[ $calls -eq 0 ]] && ok "no design view called Image(icon:), so nothing loses it" \
    || bad "$calls design call(s) to Image(icon:) would lose it"

# ---------------------------------------------------------------- the cases

note "A dry run writes nothing"
host="$work/dry"
fixture "$host"
before=$(state "$host")
output=$(install "$host" --dry-run --plan-out "$work/plan.json")
after=$(state "$host")
[[ $before == "$after" ]] && ok "the tree is identical before and after" || bad "the dry run changed the tree"
[[ -f $work/plan.json ]] && ok "the plan was written where it was asked for" || bad "no plan at the requested path"
[[ ! -e $host/.lilydesign ]] && ok "no .lilydesign in the host" || bad "the dry run created .lilydesign"
grep -q '"operations"' "$work/plan.json" && ok "the plan lists its operations" || bad "the plan has no operations"
[[ $(git -C "$host" status --porcelain=v1 -z --untracked-files=all | tr -d '\0' | wc -c) -eq 0 ]] \
    && ok "git sees a clean tree" || bad "git sees changes after a dry run"

note "A plan outside the host is required for --plan-out"
before=$(state "$host")
output=$(install "$host" --dry-run --plan-out "$host/plan.json" 2>&1)
status=$?
[[ $status -ne 0 ]] && ok "a plan inside the host is refused" || bad "a plan inside the host was accepted"
[[ $before == "$(state "$host")" ]] && ok "the refused run changed nothing" || bad "the refused run changed the tree"

note "The install adds its files and edits only the anchors"
host="$work/install"
fixture "$host"
output=$(install "$host")
status=$?
if [[ $status -ne 0 ]]; then
    bad "the install failed"
    printf '%s\n' "$output" | tail -30
    while IFS= read -r line; do detail "install said: $line"; done < <(printf '%s\n' "$output" | tail -15)
fi
[[ $status -eq 0 ]] && ok "the install succeeded"
report="$host/.lilydesign/install-report.json"
[[ -f $report ]] && ok "the install wrote its report" || bad "no install report"
added=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["counts"]["added"])' "$report" 2>/dev/null || echo 0)
edited=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["counts"]["edited"])' "$report" 2>/dev/null || echo 0)
replaced=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["counts"]["replaced"])' "$report" 2>/dev/null || echo 0)
[[ $added -gt 0 ]] && ok "$added file(s) added" || bad "nothing was added"
[[ $edited -eq 2 ]] && ok "two official files edited, RootView and TabRoot" || bad "$edited official file(s) edited"
[[ $replaced -eq 0 ]] && ok "no official file replaced" || bad "$replaced official file(s) replaced"
grep -q 'DesignNowPlayingScreen()' "$host/App/Sources/Shell/RootView.swift" && ok "RootView presents the design's player" || bad "the player anchor did not apply"
# The design's pages are reached through the dispatcher, so an official route nobody has looked at keeps the
# official screen instead of falling into a design page by being unknown.
grep -q 'DesignRouteScreen(route: route)' "$host/App/Sources/Shell/TabRoot.swift" && ok "the route falls to the dispatcher" || bad "the route anchor did not apply"
[[ $(grep -c 'DesignRouteScreen(route:' "$host/App/Sources/Shell/RootView.swift") -eq 2 ]] && ok "Home and Explore go through it too" || bad "RootView's two tabs did not both go through the dispatcher"
grep -q 'environment(\\\.designTheme' "$host/App/Sources/Shell/RootView.swift" && ok "RootView sets the design's theme" || bad "the theme anchor did not apply"
grep -q 'DesignLibraryScreen()' "$host/App/Sources/Shell/RootView.swift" && ok "Library is the design's" || bad "the Library anchor did not apply"
[[ $(git -C "$host" show HEAD:App/Sources/Theme/Theme.swift | shasum -a 256) == $(shasum -a 256 < "$host/App/Sources/Theme/Theme.swift") ]] \
    && ok "the official Theme is untouched" || bad "the official Theme changed"

note "A free function the host also declares carries the design's prefix"
# The third real build's error: `ambiguous use of 'pulledPastTop'` in the host's own ChaptersPanel and
# LyricsPanel. Swift merges the module's global scope, so a design helper with the host's name is not a
# redeclaration — it is an ambiguity at every call site, and only the design's side may be renamed.
adapted_side="$here/Adapted/App/Sources/NowPlaying/SidePanel.swift"
if [[ -f $adapted_side ]]; then
    grep -q '^func DesignPulledPastTop' "$adapted_side" && ok "the helper is declared under the design's name" \
        || bad "the adapted SidePanel does not declare DesignPulledPastTop"
    grep -q '^func pulledPastTop' "$adapted_side" && bad "the helper still keeps the host's name" \
        || ok "the host's name is not declared by the design"
else
    bad "Adapted/App/Sources/NowPlaying/SidePanel.swift is missing"
fi
stale=$(grep -rln '\bpulledPastTop' "$here/Adapted/App/Sources" | wc -l | tr -d ' ')
[[ $stale -eq 0 ]] && ok "no adapted file still names the host's function" \
    || bad "$stale adapted file(s) still call pulledPastTop"
refs=$(grep -ro '\bDesignPulledPastTop' "$here/Adapted/App/Sources" | wc -l | tr -d ' ')
# One declaration and four call sites: LyricsPanel twice, UpNextPanel, QueuePanel and the declaration.
[[ $refs -ge 5 ]] && ok "$refs reference(s) to DesignPulledPastTop, so the call sites moved with it" \
    || bad "only $refs reference(s) to DesignPulledPastTop: a call site was left behind"

note "An extension on a type the design declares in another file survives the install"
# The sixth real build's 22 errors: `extension AlbumColour` lives in AlbumAppearance.swift and
# `struct AlbumColour` in AlbumPalette.swift. Read per file, the block looked like one on the *host's* type, and
# its `color` — a member the host happens to declare too — was dropped. The fixture's Theme declares `color`, so
# this case fails if the installer ever goes back to reading a file's own declarations only.
album_appearance="$host/App/Sources/LilyDesign/Pages/Album/DesignAlbumAppearance.swift"
album_palette="$host/App/Sources/LilyDesign/Pages/Album/DesignAlbumPalette.swift"
if [[ -f $album_appearance && -f $album_palette ]]; then
    grep -q 'struct DesignAlbumColour' "$album_palette" && ok "the type is declared in one file" \
        || bad "DesignAlbumColour is not declared in DesignAlbumPalette.swift"
    grep -q 'extension DesignAlbumColour' "$album_appearance" && ok "the extension is in another" \
        || bad "the extension is not in DesignAlbumAppearance.swift"
    grep -q 'var color: Color' "$album_appearance" && ok "its member survived the install" \
        || bad "the installer dropped a member of the design's own type"
else
    bad "the album appearance files are not in the installed tree"
fi
# Every extension on a Design… type in the adapted tree must still be there in the installed one, whichever file
# declares the type. This is the whole class of the defect, not the one instance of it: every extension on a
# `Design…` type, whichever file declares the type, must be installed with exactly the design's body — nested types,
# generic constraints, private and fileprivate extensions, initialisers, computed properties and conformances included,
# because it is the body that is compared rather than its name.
output=$(python3 "$here/tests/installer/extension_blocks.py" \
    "$here/Adapted/App/Sources" "$host/App/Sources/LilyDesign" 2>&1)
status=$?
[[ $status -eq 0 ]] && ok "$(printf '%s' "$output" | head -1)" || {
    bad "an extension on the design's own type is missing or differs"
    while IFS= read -r line; do detail "extension_blocks said: $line"; done < <(printf '%s\n' "$output" | head -12)
}

note "No installed file shares its name with another: one .stringsdata per file name"
# Swift writes one `.stringsdata` per source file, named after the file, and Xcode compiles them into one
# directory. Two source files of the same base name in one target therefore fail with "Multiple commands
# produce '…/<name>.stringsdata'". That is what stopped the first real build, 46 times: the design's
# `ArtworkView.swift` beside the host's. Every installed file is `Design…`-prefixed, so no base name can be
# shared; this counts the names in the installed tree rather than trusting the mapping.
unprefixed=$(cd "$host" && find App/Sources/LilyDesign -type f -name '*.swift' ! -name 'Design*' \
    ! -name 'LilyDesignBridge.swift' | sort)
[[ -z $unprefixed ]] && ok "every installed file carries the design's file-name prefix" \
    || bad "these installed files do not: $(printf '%s ' $unprefixed)"
duplicates=$(cd "$host" && find App/Sources -type f -name '*.swift' -exec basename {} \; | sort | uniq -d)
[[ -z $duplicates ]] && ok "no two source files share a base name" \
    || bad "these base names are shared: $(printf '%s ' $duplicates)"

note "A second install changes nothing"
before=$(state "$host")
output=$(install "$host")
status=$?
[[ $status -eq 0 ]] && ok "the second install succeeded" || bad "the second install failed"
[[ $before == "$(state "$host")" ]] && ok "the tree is identical after the second install" || bad "the second install changed the tree"

note "The verifier passes on a good install"
output=$(bash "$here/scripts/verify-lily-design.sh" --host "$host" 2>&1)
status=$?
if [[ $status -ne 0 ]]; then
    bad "the verifier failed"
    printf '%s\n' "$output" | grep -E 'FAIL' | head -10
    while IFS= read -r line; do detail "verify said: $line"; done < <(printf '%s\n' "$output" | grep -E 'FAIL' | head -10)
fi
[[ $status -eq 0 ]] && ok "the verifier passed"

note "The verifier fails when a design file is edited by hand"
# The installed file keeps the design's own base name under the design's prefix, so no host file of the
# same name shares its .stringsdata output.
echo "// a change nobody recorded" >> "$host/App/Sources/LilyDesign/NowPlaying/DesignNowPlayingScreen.swift"
output=$(bash "$here/scripts/verify-lily-design.sh" --host "$host" 2>&1)
status=$?
[[ $status -ne 0 ]] && ok "an edited design file is caught" || bad "an edited design file passed verification"
printf '%s\n' "$output" | grep -q 'differs' && ok "the report names the file that differs" || bad "the report does not say what differs"

note "The installer refuses to overwrite a hand edit"
output=$(install "$host" 2>&1)
status=$?
[[ $status -ne 0 ]] && ok "a hand-edited install is refused" || bad "a hand-edited install was overwritten"
printf '%s\n' "$output" | grep -q 'edited since the install' && ok "the diagnosis names the edit" || bad "the diagnosis does not name the edit"

note "A dirty checkout is refused, and nothing is written"
host="$work/dirty"
fixture "$host"
printf '// work in progress\n' >> "$host/App/Sources/Shell/TabRoot.swift"
before=$(state "$host")
output=$(install "$host" 2>&1)
status=$?
[[ $status -ne 0 ]] && ok "a dirty checkout is refused" || bad "a dirty checkout was installed into"
[[ $before == "$(state "$host")" ]] && ok "the refused install changed nothing" || bad "the refused install changed the tree"

note "A moved anchor is refused, with its name"
host="$work/anchor"
fixture "$host"
python3 - "$host/App/Sources/Shell/RootView.swift" <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read().replace("NowPlayingScreen()", "PlayerSheet()")
open(path, "w", encoding="utf-8").write(text)
PY
git -C "$host" commit --quiet -am "the host moved its player presentation"
before=$(state "$host")
output=$(install "$host" 2>&1)
status=$?
[[ $status -ne 0 ]] && ok "a moved anchor is refused" || bad "a moved anchor was accepted"
printf '%s\n' "$output" | grep -q 'root-now-playing\|NowPlayingScreen' && ok "the diagnosis names the anchor" || bad "the diagnosis does not name the anchor"
[[ $before == "$(state "$host")" ]] && ok "nothing was written" || bad "a refused install wrote something"

note "A path the design would occupy is refused"
host="$work/collision"
fixture "$host"
mkdir -p "$host/App/Sources/LilyDesign/NowPlaying"
printf '// already here\n' > "$host/App/Sources/LilyDesign/NowPlaying/DesignNowPlayingScreen.swift"
git -C "$host" add -A
git -C "$host" commit --quiet -m "something already at the design's path"
before=$(state "$host")
output=$(install "$host" 2>&1)
status=$?
[[ $status -ne 0 ]] && ok "the collision is refused" || bad "the collision was overwritten"
printf '%s\n' "$output" | grep -q 'already has' && ok "the diagnosis names the path" || bad "the diagnosis does not name the path"
[[ $before == "$(state "$host")" ]] && ok "nothing was written" || bad "a refused install wrote something"

note "A host whose project is not a synchronized group is refused"
host="$work/nosync"
fixture "$host"
python3 - "$host/Lily.xcodeproj/project.pbxproj" <<'PY'
import sys
path = sys.argv[1]
open(path, "w", encoding="utf-8").write("// !$*UTF8*$!\n{ objects = { }; }\n")
PY
git -C "$host" commit --quiet -am "the project lists its files by hand"
output=$(install "$host" 2>&1)
status=$?
[[ $status -ne 0 ]] && ok "a project without the group is refused" || bad "a project without the group was accepted"
printf '%s\n' "$output" | grep -q 'synchronized group' && ok "the diagnosis explains why" || bad "the diagnosis does not explain why"

note "Uninstall puts the host back"
host="$work/uninstall"
fixture "$host"
before=$(git -C "$host" rev-parse HEAD)
install "$host" > /dev/null
bash "$here/scripts/install-lily-design.sh" --host "$host" --uninstall > /dev/null 2>&1
status=$?
[[ $status -eq 0 ]] && ok "uninstall succeeded" || bad "uninstall failed"
[[ -z $(git -C "$host" status --porcelain=v1 --untracked-files=all) ]] && ok "the tree is clean again" || bad "uninstall left changes behind"
[[ ! -e $host/.lilydesign/install-report.json ]] && ok "the report is gone" || bad "the report survived uninstall"

note "A corrupted kit is refused"
host="$work/corrupt"
fixture "$host"
kitcopy="$work/kit"
cp -R "$here" "$kitcopy"
printf '// tampered\n' >> "$kitcopy/Overlay/App/Sources/NowPlaying/NowPlayingScreen.swift"
before=$(state "$host")
output=$(bash "$kitcopy/scripts/install-lily-design.sh" --host "$host" 2>&1)
status=$?
[[ $status -ne 0 ]] && ok "a tampered overlay is refused" || bad "a tampered overlay was installed"
printf '%s\n' "$output" | grep -q 'manifest' && ok "the diagnosis names the manifest" || bad "the diagnosis does not name the manifest"
[[ $before == "$(state "$host")" ]] && ok "nothing was written" || bad "a refused install wrote something"

note "The result"
printf '\n%d passed, %d failed\n' "$passed" "$failed"
if [[ $failed -gt 0 ]]; then
    printf '\nEvery failure, in order:\n'
    printf '  %s\n' "${failures[@]}"
    exit 1
fi
