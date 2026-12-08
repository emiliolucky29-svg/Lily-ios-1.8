# This delivery, and what it does and does not prove

Written for the round that started at `a1d0089`. Everything below is what a command returned, not what was
intended. Run ids are given so each line can be read at its source.

## The kit, downloadable

Every run now publishes under a path named after its own commit, and the branch it publishes to is added to
rather than replaced. So a link printed by a run keeps serving that run's bytes when a later run is made:

```
https://raw.githubusercontent.com/emiliolucky29-svg/Lily-ios/lilydesign-files/<commit>/LilyDesignKit-source.zip
```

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

## What the first real build said (run 47924890575, kit `aab1ec3`)

46 times, one thing:

```
error: Multiple commands produce '…/Objects-normal/arm64/ArtworkView.stringsdata'
error: Multiple commands produce '…/Objects-normal/arm64/Theme.stringsdata'
```

Swift writes one `.stringsdata` per source file, named after the file, so a design file that kept the host's
name wrote the same output as the host's own. Fixed by prefixing the installed file names as well as the type
names: `App/Sources/LilyDesign/NowPlaying/DesignNowPlayingScreen.swift` beside `NowPlayingScreen.swift`.

## What the second real build said (run 47951286907, kit `a1d0089`)

The file names were enough. That build reported **two** errors, and both were the adaptation's own output
rather than anything a design view says:

```
App/Sources/LilyDesign/Theme/DesignTheme.swift:140:1: error: Expressions are not allowed at the top level
App/Sources/LilyDesign/Theme/DesignTheme.swift:141:1: error: Expressions are not allowed at the top level
```

The theme file's two repeated extension blocks (`extension RGB`, `extension Color`) are removed by
`scripts/lib/adapt_overlay.py` because the official `Theme.swift` declares the same members. The removal
started at the word `extension`, so the `nonisolated` in front of each block stayed behind, each on a line of
its own, at the end of the file. The removal now starts at the beginning of the header's line, checks that
nothing but a modifier preceded it, strips what is left at the end of the file, and refuses to finish if
either header is still there. `tests/installer/run.sh` fails on a bare modifier line, so it cannot come back
quietly.

That build also said two other things, both now fixed:

- **the kit's tests** — `Scheme LilyDesign is not currently configured for the test action`. A package gets a
  scheme per product *and* one for the package itself, `<package>-Package`, which is the one that carries the
  test targets. The step now reads the scheme list and picks the `-Package` one instead of naming a product.
- **the job's own colour** — the run read as a green tick with two compiler errors inside it, because every
  failing step is `continue-on-error` so that the files are published either way. A last step now decides the
  job's status from those outcomes.

The official app's own tests and the official lint passed in that run.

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
| lyric card | a row in the design's player menu, the host's `shareLyrics`, the host's own sheet on our screen | wired, installed; not compiled, not run |
| lyric video | the same row and sheet: `LyricFormat.video` is one choice in that sheet | wired, installed; not compiled, not run |
| chapters | the host's `ChaptersPanel`, drawn by its lyrics panel for an episode | not wired: it is not a menu row in the host, and our panel is the design's |
| top bar | the host's `NowPlayingTopBar` | deliberately replaced by the design's handle and header; it stays compiled and the official player, which Settings previews, still draws it |

## What this round delivered, and what it did not

- No finished build, so no IPA and no `build-info.json` for this round.
- No simulator run, no capture, no frame timing: the lyrics cascade, the springs and the marquee are the design's
  code, but nothing has shown them on screen.
- Seven of the nine `hostOnly` capabilities are wired to their official implementations; chapters and the top bar
  are not, and `Sources/LilyDesign/Resources/feature-coverage.json` says why per capability.
- The Swift package (`LilyDesignContracts`, `LilyDesign`) builds and passes its own tests but is not linked into the
  app; this kit does not claim it is.
