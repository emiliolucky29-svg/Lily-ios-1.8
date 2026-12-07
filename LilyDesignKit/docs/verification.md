# Verification

What was run, what it proved, and what is still open. Nothing here is marked passed unless a command produced the
result.

## What I could run in this environment

Nothing that compiles Swift. This chat has file tools and git, but no shell, no Xcode and no Swift toolchain, so
`swift build`, `swift test` and `xcodebuild` were **not** run here. That is the honest position, and it is why the
scripts and the workflow below exist: they do the work on a machine that can.

| Check | How | Result |
|---|---|---|
| the design's source is recoverable | `git_commit` of the whole working tree | **passed**: `0d9bbf8ea12f2bb9073cf469ad1b135b075ce7b0` |
| the design's source is the app's, unedited | the checkpoint contains every file as found, unmodified | **passed**: no file was edited before committing |
| files copied so far are byte-identical | `move_file` with `copy`, which copies bytes without reading them | **passed** for all 91 files under `Overlay/` |
| the copied files match the commit | `scripts/extract-lily-design.sh --check`, `git show` per file | **not run**: needs a shell |
| the package resolves and its tests pass | `swift test` in `LilyDesignKit` | **not run**: needs a Swift toolchain |
| the views compile against a host | `xcodebuild`, through `.github/workflows/build-lily-design.yml` | **not run**: needs Xcode 27.2 |
| the installer is idempotent | `scripts/install-lily-design.sh` twice, then `git status` | **not run**: needs a shell |
| the app runs and looks right | the simulator, and then an iPhone | **not run**: needs Xcode and a device |

## What is verified by construction

- **Provenance.** Every file in `Overlay/` that the extraction script copies is read out of the commit with `git show`,
  and its blob hash, mode, size and SHA-256 are written into `docs/extraction-manifest.json`. A file that differs from
  the commit fails the run; the script cannot silently copy a stale copy.
- **The overlay cannot drift from the kit.** `verify-lily-design.sh` compares each installed file byte for byte against
  the kit, and `extract-lily-design.sh --check` compares the kit against the commit.
- **The composition point is single.** The installer requires exactly one `NowPlayingScreen()` in `RootView.swift`, and
  the verifier fails if both it and `LilyDesignNowPlaying()` are presented.
- **The project file is not edited.** The host's target compiles `App/` through a file-system synchronized group, which
  the installer checks before installing and refuses if upstream has replaced it.
- **No secret is carried.** The overlay is the app's own UI source; the kit adds no key, no cookie, no certificate and
  no user data. `Config/Secrets.xcconfig` is gitignored upstream and is not in the kit.

## The tests that exist, and what they hold

`Tests/LilyDesignContractTests` — pure values, runs anywhere Swift runs:

- the line a lyric timestamp lands in, including two lines at the same second, an instrumental gap, and a time before
  the first line;
- word lookup within a line, including a line with no word timings and an index outside the document;
- unsynced lyrics having no line at any time;
- the queue's split into the manual list and AutoPlay's, with the same song three times and the two entries told apart
  by their own identity;
- an empty queue, an unstarted queue, and the last song leaving nothing waiting;
- white text staying above 4.5:1 against every accent the palette returns, and a grey accent having no vivid take.

`Tests/LilyDesignTests` — the design's own numbers and the coverage record:

- the player's clock format, including past an hour and a negative position;
- singular and plural counts;
- the coverage record naming all eight surfaces, each with an entry point, a state, and at least one action with its
  own entry and state.

These are written and **not yet run**. They are the checks I would want first on a machine with a toolchain.

## Open, and why

1. **The provenance record does not exist yet.** The overlay itself is complete: all 91 Swift files of
   `App/Sources/{Theme,Components,NowPlaying,Pages,Library}` are in place, copied with a byte copy rather than retyped.
   What is missing is `docs/extraction-manifest.json`, which only `scripts/extract-lily-design.sh` can write, because
   it needs the blob hash and SHA-256 of each file from git. Until it exists, `package-lily-design.sh` refuses to pack
   the kit — which is the behaviour I want, not an oversight. Run the script once.
2. **The package has not been compiled.** `LilyDesign` imports SwiftUI; `DesignModel`, `Theme` and the support types are
   written against the contracts and should build, but "should" is not "did".
3. **The adapter has not been compiled, and is not finished.** `LilyDesignBridge` compiles against `AppModel` as it
   stands for the playback, lyrics, queue and navigation actions. Its `TODO(host)` markers are real gaps: the page
   actions need a `PageModel` per route, which `AppModel` does not hold today. That is a small host change, deliberately
   left for review rather than made silently.
4. **One thing the overlay changes beyond the player, and it must be decided before the first build.** The overlay
   mirrors `App/Sources`, so it replaces the host's `Theme`, `Components`, `NowPlaying`, `Pages` and `Library`
   directories wholesale — that is what keeps one `Theme`, one `NowPlayingScreen` and one of every shared component in
   the module. It also means the official Home, Search and Settings screens then draw with our `Theme` and our shared
   components, which is a change to surfaces that were out of scope. Either accept it (our components are a superset and
   the official screens compile against them), or narrow `manifest/files.tsv` to the player's own directories and
   hand-reconcile the two `Theme`s. `docs/integration-points.md` names the decision; the installer does not guess.
5. **No visual comparison.** I could not run the custom app, so no baseline was captured and no screenshot compared.
   I did not generate any.
6. **No device, no IPA.** Nothing was built, so nothing was packaged, installed or run.

## Running it yourself

On a Mac with Xcode 27.2:

```sh
cd LilyDesignKit
scripts/extract-lily-design.sh --repo ../Lily-custom --ref 0d9bbf8   # completes the overlay
scripts/package-lily-design.sh                                       # the ZIP and its SHA-256
swift test                                                           # the contracts and the design's numbers
```

Then the install and the build, as `README.md` describes, or push and run
`.github/workflows/build-lily-design.yml`, which does the same on a runner and leaves the kit's ZIP and the app's
unsigned `.ipa` as artifacts.
