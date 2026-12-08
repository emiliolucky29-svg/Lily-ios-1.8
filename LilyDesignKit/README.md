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
- **It is not finished.** See `docs/verification.md`. The compiler has read every one of the design's files against
  the current host and named two lines, both in the adaptation's own output, now fixed; the build that says whether
  the app links has not finished, so there is no IPA yet. Nothing here claims otherwise.

## Layout

| Path | What it holds |
|---|---|
| `Sources/LilyDesignContracts` | the presentation snapshots, actions and colour maths the design reads |
| `Sources/LilyDesign` | `DesignModel`, `Theme`, the layout support and the coverage record |
| `Overlay/App/Sources/...` | the design's own source, byte for byte, at the paths it had |
| `Integration/LilyHostAdapter` | the bridge and the one view that offers official screens a way in, compiled inside the host target |
| `manifest/files.tsv` | what is extracted, and what is only named |
| `scripts/` | extract, install, verify, sync and package |
| `docs/` | architecture, integration points, coverage, verification, the file counts, the update guide |

## Installing into a clean Lily

The whole thing runs on GitHub, with no Mac and no terminal. The kit carries no workflow of its own: the two that
build it are at the repository's root, and they are the ones that were actually run.

1. **Actions ▸ Lily design kit checks** (Linux, about a minute) runs on every push to `integration/*`: it extracts the
   design from the checkpoint, adapts it, runs the installer's checks, plans and installs into a real official
   checkout, verifies, installs a second time, inventories all 91 files, packs the ZIP and publishes it under a path
   named after the commit. The same ZIP is then tried on `v1.0.7`.
2. **Actions ▸ Lily design delivery** (macOS, `xcode-27`) takes that ZIP, installs it, runs the kit's tests and the
   official ones, lints, builds, packages an unsigned test IPA, and proves the ZIP again by building it in a second
   clean checkout. Both are keyed by the commit, so a push never replaces a delivery that is waiting.

Everything the run makes is on its page as an artifact, and its links are recorded on the `lilydesign-deliveries`
branch, one file per commit.

Or by hand, on a machine with a shell:

```sh
git clone https://github.com/Visxoz/Lily-ios.git ../Lily-official
cd ../Lily-official && git checkout <the commit you mean to test>

bash ../LilyDesignKit/scripts/build-custom-lily.sh --upstream-ref <the same commit>
```

`scripts/build-custom-lily.sh` does the lot: clone, adapt from `Overlay/`, plan, install, verify, install again, the
kit's tests, the installer's checks, the official tests, the lint, the build and the IPA, and writes `build-info.json`.
`--no-build` stops before Xcode.

The installer never removes a directory and never replaces an official file. Each of the design's files is added under
`App/Sources/LilyDesign`, with the design's own type names and file names, and only two official files are edited — at
eight counted anchors, one line each — in `RootView.swift` and `TabRoot.swift`. The plan, with the hash of every file it
wrote, goes to `<host>/.lilydesign/install-report.json`. `docs/integration-points.md` says why.

## Requirements

- Xcode 27.2 and the iOS 26 SDK, as the host itself needs (`Packages/YTMKit` declares Swift tools 6.4).
- iOS 26 or later. The Duo layouts need iOS 27.1, and are guarded exactly as the host guards them.
- No dependencies. The package has none, and neither does the app.

## Licence

The design is derived from Lily, which is GPL-3.0. `LICENSE` here is Lily's own; `NOTICE` says what was taken and from
where. Distributing the combined app keeps the obligations that licence already puts on Lily.
