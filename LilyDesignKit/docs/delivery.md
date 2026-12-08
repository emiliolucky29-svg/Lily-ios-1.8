# This delivery, and what it does and does not prove

Written for the round that started at `aab1ec3`. Everything below is what a command returned, not what was
intended.

## The kit, downloadable

- `https://raw.githubusercontent.com/emiliolucky29-svg/Lily-ios/lilydesign-files/LilyDesignKit-source.zip`
- SHA-256 `901f37203b6a74209e2dbc3a18a84e8fd2da801f89f6b15df0e68e31a8671c50`, 549,431 bytes.

Uploaded by the Linux job for `37c0633`, then downloaded again from that address and compared byte for byte; the
comparison is what made the link print. The branch holds one delivery at a time: a later run replaces the file, so
check the SHA against the one you were given.

This is the **provisional** kit: extracted, adapted, installed on a real official checkout, verified, installed a
second time, inventoried, packed. It is **not compiled** — no macOS run has finished since the architecture changed.

## What the Linux job proved, on `36221093f07f0f1d97b1bba52baf3bfa2191c268`

| Step | Result |
|---|---|
| extract 91 files from `0d9bbf8` | passed, twice: `git show` then a comparison with each blob |
| adapt | passed: 90 files, 198 types prefixed, `Pages/PageModel.swift` left to the host |
| the rename audit | passed: no string literal, number or comment differs from the design's; every `Design…` name used is declared |
| the installer's tests | passed: 44 checks on throwaway fixtures, every negative case failing as it should |
| plan (dry run) | passed: the host's files hash the same before and after |
| install | passed: 91 files added under `App/Sources/LilyDesign/`, 2 official files edited, **0 replaced** |
| verify | passed: every added file, every anchor, the official `Theme.swift` byte for byte, nothing deleted |
| second install | passed: nothing changed |
| inventory | passed: 91 extracted, 90 adapted, 90 installed, 1 left to the host, 1 added by the adapter |
| the same kit on `v1.0.7` (`0df8ed6f8cda`) | passed: planned, installed and verified, with the same anchors and profiles |

## What the first real build said

The macOS run that reached the compiler built the design into official Lily and stopped on one thing, 46 times:

```
error: Multiple commands produce '…/Objects-normal/arm64/ArtworkView.stringsdata'
error: Multiple commands produce '…/Objects-normal/arm64/Theme.stringsdata'
```

Swift writes one `.stringsdata` per source file, named after the file, so a design file that kept the host's name
wrote the same output as the host's own. Fixed by prefixing the installed file names as well as the type names:
`App/Sources/LilyDesign/NowPlaying/DesignNowPlayingScreen.swift` beside `NowPlayingScreen.swift`. Nothing else was
reported by that build — no missing type, no wrong signature, no unresolved member.

The run that carries the fix is queued on `xcode-27`. Until it finishes, this kit is not known to compile.

## Why the macOS runs waited

Three separate causes, all recorded in `docs/runner-environment.md`:

1. a GitHub Actions incident on 2026-12-07, 19:29–20:09 UTC (status page incident `53t083fsgv4t`);
2. this repository's own `concurrency` setting, which replaced the queued macOS job with a newer one on every push
   (`Canceling since a higher priority waiting request … exists`). It now has one group and does not cancel;
3. `xcode-27`'s capacity: it is a smaller pool than `ubuntu-latest`, and a job can wait a long time for a runner.

`macos-latest` is not an alternative: it has Xcode 26.6 and no iOS 27 SDK, and `NowPlayingScreen` uses
`ArrangementView` and `.arrangementViewStyle(.split)`, which do not exist there.

## What is still open

- No finished build, so no IPA and no `build-info.json` for this round.
- No simulator run, no capture, no frame timing: the lyrics cascade, the springs and the marquee are the design's
  code, but nothing has shown them on screen.
- The nine `hostOnly` capabilities are recorded as gaps, not closed.
- The Swift package (`LilyDesignContracts`, `LilyDesign`) builds and passes its own tests but is not linked into the
  app; this kit does not claim it is.
