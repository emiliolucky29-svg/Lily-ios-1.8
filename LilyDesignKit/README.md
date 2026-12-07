# LilyDesign

Our Lily design, as a source kit that drops into a clean Lily checkout. The player, its lyrics, artwork and queue, the
album/EP, playlist and artist pages, and Library: the code we wrote, copied byte for byte out of our own commit, with
the connections that make it run on the official app's services.

## What it is, and what it is not

- **It is our code.** Every view in `Overlay/` was read out of the design checkpoint
  (`0d9bbf8ea12f2bb9073cf469ad1b135b075ce7b0`) with `git show`, not retyped, not re-derived from screenshots. The
  manifest at `docs/extraction-manifest.json` names each file, the blob it came from and its SHA-256.
- **It is not a second app.** It holds no player, no queue, no library and no network. It reads the host's one set of
  services through small contracts, and sends actions back to the same methods the official screens call.
- **It is not finished.** See `docs/verification.md`: the contracts and the design's own numbers are tested, and the
  views have not yet been compiled against a host. Nothing here claims otherwise.

## Layout

| Path | What it holds |
|---|---|
| `Sources/LilyDesignContracts` | the presentation snapshots, actions and colour maths the design reads |
| `Sources/LilyDesign` | `DesignModel`, `Theme`, the layout support and the coverage record |
| `Overlay/App/Sources/...` | the design's own source, mirroring the host's paths, copied over them |
| `Integration/LilyHostAdapter` | the bridge compiled inside the host target, and the composition point |
| `manifest/files.tsv` | what is extracted, and what is only named |
| `scripts/` | extract, install, verify, sync and package |
| `docs/` | architecture, integration points, coverage, verification, update guide |

## Installing into a clean Lily

```sh
# 1. A clean checkout of the official app, at the version you mean to test.
git clone https://github.com/Visxoz/Lily-ios.git ../Lily-official
cd ../Lily-official && git checkout <the commit you tested>

# 2. The design's source, from our own commit. Run once; safe to run again.
LilyDesignKit/scripts/extract-lily-design.sh --repo ../Lily-custom --ref 0d9bbf8

# 3. Into the host. --dry-run says what it would do and changes nothing.
LilyDesignKit/scripts/install-lily-design.sh --host ../Lily-official --dry-run
LilyDesignKit/scripts/install-lily-design.sh --host ../Lily-official

# 4. Build and run.
cd ../Lily-official
xcodebuild -list -project Lily.xcodeproj
open Lily.xcodeproj      # or the workflow in .github/workflows/build-lily-design.yml
```

The installer replaces `App/Sources/{Theme,Components,NowPlaying,Pages,Library}` whole, so a second run cannot leave a
stale file behind, and makes one edit: `NowPlayingScreen()` in `RootView.swift` becomes `LilyDesignNowPlaying()`. It
never touches `project.pbxproj`, because the host's target uses a file-system synchronized group over `App/`, which
compiles what is there.

Because those directories are replaced rather than added to, the official Home, Search and Settings screens then draw
with our `Theme` and shared components. Read `docs/integration-points.md` before the first build: that is a deliberate
consequence, and there is a way to narrow it.

## Requirements

- Xcode 27.2 and the iOS 26 SDK, as the host itself needs (`Packages/YTMKit` declares Swift tools 6.4).
- iOS 26 or later. The Duo layouts need iOS 27.1, and are guarded exactly as the host guards them.
- No dependencies. The package has none, and neither does the app.

## Licence

The design is derived from Lily, which is GPL-3.0. `LICENSE` here is Lily's own; `NOTICE` says what was taken and from
where. Distributing the combined app keeps the obligations that licence already puts on Lily.
