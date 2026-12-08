# This delivery, and what it does and does not prove

Written for the round that started at `a1d0089`. Everything below is what a command returned, not what was
intended. Run ids are given so each line can be read at its source.

## The repository moved, and the fast path to an IPA

The fork was renamed: it is `emiliolucky29-svg/Lily-ios-1.8` now, so every link written against `Lily-ios` before
this round answers 404. The addresses below are the ones that resolve.

Two things changed about how a build is made:

- **`lily-ipa-fast.yml`** builds the IPA and nothing else: extract, adapt, pack, install the ZIP into a clean
  `36221093f07f` checkout, verify, compile Release for `iphoneos` through the official `scripts/build-ipa.sh`,
  package, validate the file itself, publish. It runs on a push to an integration branch.
- **`lily-design-delivery.yml`** keeps the kit's own tests, the official tests, the lint, the ZIP gate in a second
  clean checkout and the build on `v1.0.7`, and is now started by hand. A push therefore queues one macOS job, not
  two, for one machine.

`scripts/build-ipa.sh` at `v1.0.8` takes **no arguments** — it writes `build/Lily.ipa`, ad-hoc signs the app and the
widget with `Config/Lily.entitlements`, and refuses to build under `CI` without `LASTFM_API_KEY` and
`LASTFM_API_SECRET`. The fast workflow calls it exactly as `release.yml` does, with `CI` cleared for that one step,
so the app is built without Last.fm, which then reports itself unavailable, as the official unsigned build does.

## The kit, downloadable

Every run now publishes under a path named after its own commit, and the branch it publishes to is added to
rather than replaced. So a link printed by a run keeps serving that run's bytes when a later run is made:

```
https://raw.githubusercontent.com/emiliolucky29-svg/Lily-ios-1.8/lilydesign-files/<commit>/LilyDesignKit-source.zip
```

The kit for `37ba61fea871` is the one this round built against, and it was installed into the real official checkout
twice and verified both times:

```
https://raw.githubusercontent.com/emiliolucky29-svg/Lily-ios-1.8/lilydesign-files/37ba61fea871/LilyDesignKit-source.zip
SHA-256 6654b5fbbaf27080f04b7f7394c27eb8a57cce5c8feeab9ddfb539e9741121b4, 582,093 bytes, verified by download
```

Its record, written by the Linux job, is `lilydesign-delivery/provisional.json`: 90 files added under
`App/Sources/LilyDesign`, 2 official files edited through their counted anchors, **0 replaced**, and
`compiled: false` — because nothing had built when it was written.

Two hashes circulated before this, and they were not a mistake in either direction — they were two different
kits, at one address that each run overwrote:

| Kit for | bytes | SHA-256 | what it was |
|---|---|---|---|
| `37c0633` | 549,431 | `901f37203b6a74209e2dbc3a18a84e8fd2da801f89f6b15df0e68e31a8671c50` | packed before the file names were prefixed |
| `a1d0089` | 551,627 | `b875cd77830cc8263ac7fbf268c2390c0ada481aad47f266a592965531a2c2ce` | packed after them; this is the ZIP measured by hand |

Neither is compiled. Both were packed by the Linux job, which needs no Xcode.


The kit for `fba2f72` is the one this round delivered, and its address does not change:

```
https://raw.githubusercontent.com/emiliolucky29-svg/Lily-ios/lilydesign-files/fba2f72e7ed6/LilyDesignKit-source.zip
SHA-256 95b7112c44da20b32ed24f4387175340ccdb17be11fcf558c4747827b31da65f, 562,789 bytes
```

It was uploaded, then downloaded from exactly that address and compared byte for byte before the link was
printed. It holds the design's 91 files, the 89 that are installed, two exclusions with their reasons, seven
profiles, and the adapter with `DesignHostEntries`. It is the kit the macOS job for that commit installs and
builds; whether it builds is the one thing this link does not say.

## What the Linux job proved, on `36221093f07f0f1d97b1bba52baf3bfa2191c268`

| Step | Result |
|---|---|
| extract 91 files from `0d9bbf8` | passed, twice: `git show` then a comparison with each blob |
| adapt | passed: 89 files, 198 types prefixed, `Pages/PageModel.swift` and `Components/ScaledFont.swift` left to the host |
| the rename audit | passed: no string literal, number or comment differs from the design's; every `Design…` name used is declared |
| the installer's tests | passed on throwaway fixtures, every negative case failing as it should |
| plan (dry run) | passed: the host's files hash the same before and after |
| install | passed: 90 files added under `App/Sources/LilyDesign/` (89 of the design's, 1 adapter), 2 official files edited, **0 replaced** |
| verify | passed: every added file, every anchor, the official `Theme.swift` byte for byte, nothing deleted |
| second install | passed: nothing changed |
| the same kit on `v1.0.7` (`0df8ed6f8cda`) | passed: planned, installed and verified, with the same anchors and profiles |

## What each real build said, and what fixed it

Every macOS run that reached the compiler has been read in full, and each one named something real. None has yet
reached `BUILD SUCCEEDED`.

| Run | Kit | What the compiler said | The fix, in the kit |
|---|---|---|---|
| 47924890575 | `aab1ec3` | 46 × `Multiple commands produce '…/ArtworkView.stringsdata'` | the installed file names are prefixed: `App/Sources/LilyDesign/NowPlaying/DesignNowPlayingScreen.swift` beside the host's `NowPlayingScreen.swift` |
| 47951286907 | `a1d0089` | 2 × `Expressions are not allowed at the top level`, at `DesignTheme.swift:140:1` and `:141:1` | the theme removal began at the word `extension`, leaving each block's `nonisolated` behind on a line of its own; it now begins at the header's line, strips the file's end and re-checks that neither header survives |
| 47955110304 | `a5712f8` | 2 × `ambiguous use of 'pulledPastTop'` — both in the **host's** own `ChaptersPanel.swift` and `LyricsPanel.swift` | Swift merges a module's global scope, so a design free function with the host's name makes every call site ambiguous. Top-level free functions are now prefixed like types: `DesignPulledPastTop`, with its four call sites |
| 47963542170 | `df62841` | `ambiguous use of 'add'` at the host's `YourFilesScreen.swift:40:61`; `switch must be exhaustive` at `DesignSectionBones.swift:37` and `DesignSkeleton.swift:138:13`; `argument passed to call that takes no arguments` at `DesignSkeleton.swift:138:38` | the design's `extension Image { init(icon:) }` is removed with the blocks the host declares; `private`/`fileprivate` types are prefixed, which the pattern had not counted, so our own `private struct HeaderBones` had resolved to the host's; two switches over the host's enums gain a `default` that draws the design's own bones |
| 47966425654 | `162aa62` | no compiler output — the installer refused the kit first: `Integration/profiles.json is not valid JSON: line 94 column 5` | a missing comma between two profiles. The kit's own check stopped it at the door, before Xcode was asked to build anything |
| 47967881648 | `3446d16` | 22 × `value of type 'DesignAlbumColour' has no member 'color'`; `value of type 'ArtworkColours' has no member 'atmosphere'`; `value of type 'PlayerController' has no member 'isMixing'`; `cannot convert value of type 'Binding<LyricsTranslation>' to expected argument type 'Binding<Bool>'`; `switch must be exhaustive`; `unable to type-check this expression in reasonable time` | the installer settled extension blocks per file, so `extension AlbumColour` in `AlbumAppearance.swift` looked like a block on the *host's* type and its `color` was dropped; the design's declared types are now collected across the whole adapted tree. The backdrop reads the design's own `DesignArtworkColours` — which carries the nine atmosphere regions the host's type does not — computed by the design's own `of(_:)` from the image the host's colours come from. `lyricsTranslation` is three states now, so the design's Toggle becomes a Picker; `SleepTimer` counts songs, so the switch gains that case; and one dictionary is given its type. `isMixing` is not shown at all: the host publishes no such state, and the design's own comment forbids claiming one |

The extension settlement's own defect is now checked where the error was: the fixture's `Theme` declares `color`,
so an extension wrongly taken for the host's loses it and `tests/installer/run.sh` fails; and every extension on a
`Design…` type in the adapted tree must still be installed. `scripts/lib/rename_audit.py` also records every one of
them, which is what tells the installer's two kinds apart.

The theme removal's own defect is now checked where the error was: `tests/installer/run.sh` fails on a bare
modifier line, on a header still in place, and on a file that does not end with a declaration's closing brace.

Two things about these runs are worth saying plainly. A green tick on the run page did not mean a green build:
for `a1d0089` it did not, because every failing step is `continue-on-error` so the files are published anyway,
and a last step now decides the job's status from those outcomes. And a run re-run with "Re-run jobs" uses its
original SHA, so a fix only reaches the compiler through a new commit — which is why each fix here is its own
commit with its own delivery.

## Why the macOS runs waited

Three separate causes, all recorded in `docs/runner-environment.md`:

1. a GitHub Actions incident on 2026-12-07, 19:29–20:09 UTC (status page incident `53t083fsgv4t`);
2. this repository's own `concurrency` setting. `cancel-in-progress: false` was not enough: GitHub holds one
   *pending* run per group and drops an older pending one without a word, so a push replaced the delivery
   that was waiting — run 34 was dropped that way when run 35 was created. The group is now keyed by the
   commit (`lily-design-delivery-<sha>`), so no run can replace another, and a delivery can be repeated for a
   commit already pushed with `workflow_dispatch` and its `commit` input;
3. `xcode-27`'s capacity: it is a smaller pool than `ubuntu-latest`, and a job can wait a long time for a runner.

`macos-latest` is not an alternative: it has Xcode 26.6 and no iOS 27 SDK, and `NowPlayingScreen` uses
`ArrangementView` and `.arrangementViewStyle(.split)`, which do not exist there.

## The nine capabilities the design's screens did not reach

Run 47955936974 installed all seven of these into a real official checkout and verified the result. Each is the
host's own implementation, reached by the host's own route, method or sheet; none is reimplemented and none of the
design's views is edited to reach it.

| Capability | What reaches it now | Stage |
|---|---|---|
| replay | a row in the adapter's `DesignHostEntries`, onto `.replay` | wired, installed; not compiled, not run |
| folders | a row per folder, onto `.folder(id)` | wired, installed; not compiled, not run |
| library imports | a row onto `.yourFiles`, the host's own import button beside it, and Replay's history import with it | wired, installed; not compiled, not run |
| release radar | a row onto `.releaseRadar` | wired, installed; not compiled, not run |
| playlist import | the host's `ImportPlaylistButton` in the design's Library lead | wired, installed; not compiled, not run |
| lyric card | a row in the design's player menu, a run picked in `DesignLyricSharePicker`, the host's `shareLyrics` and its own sheet | wired, installed; not compiled, not run |
| lyric video | the same row, run and sheet: `LyricFormat.video` is one choice in that sheet | wired, installed; not compiled, not run |
| chapters | the host's `ChaptersPanel`, which the design's lyrics panel draws when the track is an episode | wired, installed; not compiled, not run |
| top bar | the host's `NowPlayingTopBar`'s appearance is replaced by the design's handle and header; every capability its menu offered is now in the design's menu | wired, installed; not compiled, not run |

The two files the install leaves to the host are now held to the design's behaviour rather than to their member
names: `scripts/lib/host_equivalence_audit.py` compares `ScaledFont.swift`'s two `View` bodies, its private
`ViewModifier` and its twelve-point type scale, and checks that `PageModel.swift` still declares every member the
design's page views drive. It runs in the Linux job before anything is installed, so a host that changes either
one stops the run with the member named.

## What this round delivered, and what it did not

- No finished build, so no IPA and no `build-info.json` for this round. Two deliveries are in flight for the
  commits this round produced.
- No simulator run, no capture, no frame timing: the lyrics cascade, the springs and the marquee are the design's
  code, but nothing has shown them on screen.
- All nine `hostOnly` capabilities are now wired to their official implementations — eight through a route, a
  method or a view, and the top bar's capabilities through the design's own menu. `feature-coverage.json` marks
  each as `wired` and none as `compiled` or `reachable`, because nothing has built or run yet.
- The Swift package (`LilyDesignContracts`, `LilyDesign`) builds and passes its own tests but is not linked into the
  app; this kit does not claim it is.
