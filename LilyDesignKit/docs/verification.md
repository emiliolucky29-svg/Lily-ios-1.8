# Verification

What was run, what it proved, and what is still open. Nothing here is marked passed unless a command produced the
result.

## What the runner has actually done

The first run on GitHub's `xcode-27` image (macOS 27.0.1, Xcode 27.2, Swift 6.4) reached these steps and reported:

| Step | Result |
|---|---|
| extract the design from `0d9bbf8` | **passed**: 91 files copied with `git show` |
| verify those copies against the commit | **passed**: a second pass compared every file |
| package the kit | **passed**: `LilyDesignKit-source.zip` built and its extraction manifest written |
| adapt the names | **passed** |
| install into the official checkout | **copied**: 46 official files replaced, 45 added |

The install's own verifier then failed on a bug in the verifier, not in the install: it listed the overlay from the
kit's root and compared those paths against the host's, so every file it had just installed looked like a change it
should not have made. Fixed. Nothing beyond that has run yet.

## What this environment could run

Nothing that compiles Swift. This chat has file tools and git but no shell, no Xcode and no Swift toolchain, so
`swift build`, `swift test` and `xcodebuild` were **not** run here. That is why the work is done by
`.github/workflows/build-lily-design.yml` instead, which runs every one of those steps on a runner.

| Check | How | Result |
|---|---|---|
| the design's source is recoverable | a commit of the whole working tree | **passed**: `0d9bbf8ea12f2bb9073cf469ad1b135b075ce7b0` |
| the design's source is the app's, unedited | the checkpoint contains every file as found | **passed**: no file was edited before committing |
| the copied files are byte-identical | `move_file` with `copy`, a byte copy | **passed** for all 91 files under `Overlay/` |
| the copies match the commit, independently | `extract-lily-design.sh --check`, `git show` per file | **run by the workflow**, not here |
| the package's tests | `swift test` in the kit | **run by the workflow**, not here |
| the views compile against a host | `xcodebuild` on the official checkout | **run by the workflow**, not here |
| the installer is idempotent | install twice, then `git status` | **run by the workflow**; the report makes a second run change nothing |
| the app runs and looks right | the simulator, then an iPhone | **not run**: needs a device |

## What is verified by construction

- **Provenance.** Each file is read out of the commit with `git show`; its blob hash, mode, size and SHA-256 go into
  `docs/extraction-manifest.json`. A file that differs fails the run, so the script cannot copy a stale copy silently.
- **The overlay cannot drift from the kit.** `verify-lily-design.sh` compares each installed file byte for byte against
  the kit, and the workflow runs `extract-lily-design.sh --check` as a second, independent pass.
- **Nothing official disappears unrecorded.** The installer sorts every file into *replaces* or *adds*, writes each
  replaced file's official SHA-256 to `.lilydesign/install-report.json`, and never removes a directory. The verifier
  fails if anything outside the overlay, the adapter and the two one-line composition points changed.
- **The composition points are single.** The installer requires exactly one `NowPlayingScreen()` in `RootView.swift`,
  and the verifier fails if both it and `LilyDesignNowPlaying()` are presented.
- **No secret is carried.** The overlay is the app's UI source; the kit adds no key, cookie, certificate or user data.

## The tests that exist

`Tests/LilyDesignContractTests` — pure values, runs anywhere Swift runs:

- the line a lyric timestamp lands in, including two lines at the same second, an instrumental gap, and a time before
  the first line;
- word lookup within a line, including a line with no word timings and an index outside the document;
- unsynced lyrics having no line at any time;
- the queue's split into the manual list and AutoPlay's, with the same song three times, the two entries told apart by
  their own identity, an empty queue and the last song leaving nothing waiting;
- white text staying above 4.5:1 against every accent the palette returns, and a grey accent having no vivid take.

`Tests/LilyDesignTests` — the design's own numbers and the coverage record:

- the player's clock format, past an hour and for a negative position; singular and plural counts;
- the coverage record naming all eight surfaces, each with an entry point, a state, and at least one action with its own
  entry and state.

These are written and **not yet run**. They are the first thing the workflow executes.

## Open, and why

1. **No official commit has been built against.** The kit has never been compiled. The first workflow run is the first
   real answer, and its compatibility report is what `docs/compatibility.json` should then record.
2. **The adapter has not been compiled.** Every action now names a real host method — `toggleInLibrary`, `setPrivacy`,
   `renamePlaylist`, `moveInPlaylist`, `removeFromPlaylist`, `downloads.download(_:from:)` — read from the app's own
   source, but "read correctly" is not "compiled". The `PageModel` dependency is resolved by
   `LilyDesignPageRegistry`, which `PageBody` fills in one line.
3. **Official `main` is far ahead of our base.** The design's `LibraryScreen`, `NowPlayingScreen`, `LyricsPanel` and
   `PageScreen` replace official files that have since grown capabilities we do not draw: Replay, folders, imports,
   lyric video and export, chapters. Each is listed as `hostOnly` in `docs/feature-coverage.json`. Some will compile and
   simply be unreachable from the design's screens; some will fail to compile because a type they used is gone. The
   first run's log says which.
4. **The `Theme` decision.** Because the design's `Theme` replaces the official one, official Home, Search and Settings
   draw with our theme and components. It is a superset, so it should compile, but it is a change to surfaces this kit
   was not asked to redesign. Narrow `manifest/files.tsv` if you would rather not have it.
5. **No visual comparison.** No baseline was captured and no screenshot compared, because the custom app could not be
   run here. I did not generate any.

## Running it

Push the repository, then Actions ▸ **Build Custom Lily** ▸ Run workflow, with the upstream ref and the design ref. The
run's summary carries the toolchain, the extraction count, the install's replaced/added split, both test results and
the build; the artifacts carry `LilyDesignKit-source.zip` with its `.sha256`, `compatibility-report.json` and every
log.
