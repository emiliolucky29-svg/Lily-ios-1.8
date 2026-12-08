# Verification

What was run, what it proved, and what is still open. Nothing here is marked passed unless a command produced the
result.

## The first real build, and what it said

Run 47924890575, kit `aab1ec3`. The build reached the compiler and failed for exactly one reason, forty-six
times over:

```
error: Multiple commands produce '…/Lily.build/Objects-normal/arm64/ArtworkView.stringsdata'
error: Multiple commands produce '…/Lily.build/Objects-normal/arm64/Theme.stringsdata'
error: Multiple commands produce '…/Lily.build/Objects-normal/arm64/NowPlayingScreen.stringsdata'
…
```

Swift writes one `.stringsdata` per source file, named after the file. The design's files kept the host's names —
`ArtworkView.swift`, `Theme.swift`, `NowPlayingScreen.swift` — so each pair wrote the same output. Nothing else in
that build was reported.

Fixed by giving the installed file the same prefix its types already get: the design's `NowPlayingScreen.swift`
installs as `App/Sources/LilyDesign/NowPlaying/DesignNowPlayingScreen.swift`, beside the host's own
`NowPlayingScreen.swift`. The content is unchanged; only the file name moves.

## The second real build, and what it said

Run 47951286907, kit `a1d0089`. No `Multiple commands produce` at all: the file names were enough. The compiler
read every one of the design's files and named two lines:

```
App/Sources/LilyDesign/Theme/DesignTheme.swift:140:1: error: Expressions are not allowed at the top level
App/Sources/LilyDesign/Theme/DesignTheme.swift:141:1: error: Expressions are not allowed at the top level
```

Both are the adaptation's own output. The theme file's two repeated extension blocks (`extension RGB`,
`extension Color`) are removed because the official `Theme.swift` declares the same members, and the removal began
at the word `extension`, so the `nonisolated` in front of each block stayed behind on a line of its own at the end
of the file. The removal now begins at the start of the header's line, refuses to proceed if anything but a
modifier preceded the header, strips what is left at the end of the file, and re-checks that neither header
survives. `tests/installer/run.sh` fails on a bare modifier line, so it cannot return quietly.

That run also showed two faults of the run itself, both fixed: the kit's test step named the package's product
schemes, which Xcode does not configure for the test action ("Scheme LilyDesign is not currently configured for
the test action") — it now reads the package's own `-Package` scheme from `xcodebuild -list`; and the job read as
a green tick with two compiler errors inside it, because every failing step is `continue-on-error` so the files are
published either way — a last step now decides the job's status from those outcomes.

The official app's own tests and the official lint passed in that run.

The fix itself is now checked where the error was: the installer's tests run on the adapted tree, and in run
47955936974 they passed the two that name it — `extension RGB is gone`, `extension Color is gone`, `no line holds
a modifier on its own`, and `the file ends with a declaration's closing brace`. That is the defect the compiler
named, gone from the tree that is installed, rather than the same file left as it was.

## What v1.0.8 changed under the design

`36221093f07f` is the release tagged `v1.0.8`, and it moved several things the kit had been written against. Each
was read from the official sources at that commit, not assumed:

| Fact | Read from | What the kit does about it |
|---|---|---|
| `scripts/build-ipa.sh` takes **no arguments**, writes `build/Lily.ipa`, and exits when `CI` is set without `LASTFM_API_KEY`/`LASTFM_API_SECRET` | `scripts/build-ipa.sh` | the fast workflow calls it as `release.yml` does, with `CI` cleared for that one step, so the app builds without Last.fm, as the official unsigned build does |
| `scripts/` holds only `build-ipa.sh`, `lint.sh`, `release-notes.sh`: there is **no `validate-ipa.sh`** | `contents/scripts` | the workflow makes every check on the file itself instead of calling a validator that is not there |
| it ad-hoc signs the app and the widget with `Config/Lily.entitlements`, so the widget keeps its App Group | `scripts/build-ipa.sh` | the IPA is reported as ad hoc with no certificate, which is what a signing tool replaces; the workflow fails if a certificate is found |
| `MARKETING_VERSION = 1.0.8`, `CURRENT_PROJECT_VERSION = 1`, `IPHONEOS_DEPLOYMENT_TARGET = 26.0`, widget `local.lily.ios.widget`, `App` is a `PBXFileSystemSynchronizedRootGroup` | `Lily.xcodeproj/project.pbxproj` | the version and bundle ids are checked in the built app; no project edit is needed for the added files |
| `PageModel.swift` replaced `Route.listsAlbums` with `sortsLibrary` and `LibraryList`, and kept `listsPlaylists`, `showsPinBadges`, `pagesOnScroll` | `App/Sources/Pages/PageModel.swift` | `listsAlbums` stays declared in the adapter, where the design's `PageScreen` reads it; `host_equivalence_audit.py` requires the three the host still has and says why it does not require this one |
| `Theme.swift` still declares `extension RGB` (`white`, `black`, `mixed`, `darker`) and `Color(rgb:)` | `App/Sources/Theme/Theme.swift` | the design's copies stay removed, which is what stopped the top-level-expressions errors |
| `LyricCard.artwork(_:)` is the host's own artwork lookup: any copy in memory at `ImagePipeline.smallEdge`, else a fetch at that edge | `App/Sources/NowPlaying/LyricCard.swift` | `DesignArtworkStore` reads the image through it, so the design's colours are computed from the same pixels at the same size as the host's own |
| `Pages/Album`, `Pages/Artist` and `Pages/Playlist` are gone; albums, artists and playlists are drawn from `PageContent`, `PageHeaderView` and `PageScreen` | the tree at `36221093` | nothing: the design brings its own album, artist and playlist views, and the two official files the install touches are `NowPlayingScreen.swift` and `TabRoot.swift` |

Two defects were found by reading those sources and fixed in the kit before any build: the artwork store called
`LyricCard.artwork(url)` without the `CoreGraphics` import the returned `CGImage` needs, and the store's doc
described a lookup it did not make. Both are in `Integration/LilyHostAdapter/LilyDesignBridge.swift`.

## The Linux checks, on the real official checkout

Run on `ubuntu-latest` against `Visxoz/Lily-ios` at `36221093f07f0f1d97b1bba52baf3bfa2191c268`:

| Step | Result |
|---|---|
| extract the design from `0d9bbf8` | **passed**: 91 files copied with `git show` |
| verify those copies against the commit | **passed**: a second pass compared every file with its blob |
| adapt the design's names | **passed**: 89 files adapted, 198 types prefixed, `Pages/PageModel.swift` and `Components/ScaledFont.swift` left to the host |
| the rename audit | **passed**: no string literal, number or comment differs from the design's; every `Design…` name used is declared |
| the installer's own tests | **passed**: every case, including the ones that must fail, and the ones added from what the builds found |
| audit what the design asks of the host | **2 names** the host does not mention: `app.diagnostics`, `app.nowPlayingPicker` — both covered by `Integration/profiles.json` |
| plan the install, dry run | **passed**: the host's files hashed before and after are identical |
| install, verify, install again | **passed**: 90 files added under `App/Sources/LilyDesign` (89 of the design's, 1 adapter), 2 official files edited through 8 counted anchors, **0 replaced**, and the second install changed nothing |
| the verifier | **passed**: every added file, every anchor, the official `Theme.swift` byte for byte, nothing deleted |
| follow every file to where it ends up | **passed**: 91 extracted, 89 adapted, **89 installed**, 2 not installed (`Pages/PageModel.swift`, `Components/ScaledFont.swift`), 1 added by the adapter |
| pack the kit | **passed**, and published: the Linux job's link was downloaded again and compared byte for byte |
| the same kit on `v1.0.7` | **passed**: planned, installed and verified on `0df8ed6f8cda` with the same anchors and the same profiles |

## What is verified by construction

- **Provenance.** Each file is read out of the checkpoint with `git show`; its blob, mode, size and SHA-256 go into
  `docs/extraction-manifest.json`, and a file that differs fails the run.
- **`Overlay/` cannot drift.** No script writes it. `adapt-lily-design.sh --check` recomputes `Adapted/` into a
  temporary directory and diffs it; `extract-lily-design.sh --check` compares every file with its blob.
- **Nothing official is replaced.** The installer refuses a path the host already has, and the verifier fails if any
  path outside the plan changed, read from `git status --porcelain=v1 -z`.
- **Members the design adds to the host's types are settled one by one** against the host as it is: a member the host
  declares is dropped, a member it does not is kept. A member the host has lost stops the install with its name.
- **The composition points are counted.** Eight anchors in two files, each with the text it expects and how often.
- **The design's files are the design's.** `docs/adaptation-report.json` names every file the adaptation changed,
  every type it renamed and every symbol it removed.
- **No two installed files share a base name.** The installer's tests count them in the installed tree, so the
  `.stringsdata` collision that stopped the first build cannot come back without a red check.

## The tests that exist

`LilyDesignKit/tests/installer/run.sh` — 44 checks on throwaway git fixtures, plus one for each problem a real
build found: that every installed file carries the design's file-name prefix and that no two source files share a
base name, and that the theme removal left no bare modifier behind and no header still in place. No Xcode needed.
Every negative case must fail *and* leave the fixture exactly as it was: a dry run that writes nothing; a plan
refused inside the host; the install; a second install that changes nothing; the verifier green; the verifier
catching a hand-edited design file; the installer refusing to overwrite one; a dirty checkout; a moved anchor; a
path already taken; a project without the synchronized group; an uninstall that leaves the host clean; a tampered
overlay.

`Tests/LilyDesignContractTests` and `Tests/LilyDesignTests` — the kit's own Swift tests: lyric timestamps, word
lookup, the queue's split, contrast against every accent, the player's clock format. They run with the macOS job,
on the simulator the package targets, through the package's own `-Package` scheme.

## Open, and why

1. **No successful build yet.** The two errors the second build named are fixed, the bridge's `LyricCard` defect is
   fixed, and the run carrying them is the one that says whether the app links. Until it does, the design's views
   are not known to compile against `36221093f07f`. The last real compiler output was from `a1d0089`; every fix
   since is reasoned from the sources at that commit, not from a compiler.
2. **No simulator run, no capture, no frame timing.** The animations — the lyrics cascade, the springs, the marquee —
   are the design's code, but nothing has shown them on screen. A screenshot would not prove a spring; a frame
   sequence or a recording would.
3. **No IPA yet.** One is packaged as soon as the build succeeds, and it is labelled a test version.
4. **Chapters and the top bar are not wired.** The top bar is deliberately replaced by the design's own handle and
   header; chapters are what the host's lyrics panel draws for an episode, and the design's panel draws words. The
   other seven `hostOnly` capabilities are wired to their official implementations, and
   `docs/feature-coverage.json` says which, per capability.
5. **The Swift package is not linked into the app.** `Sources/LilyDesignContracts` and `Sources/LilyDesign` build and
   pass their tests on their own. Nothing in the app reads them, and this kit does not claim otherwise.
