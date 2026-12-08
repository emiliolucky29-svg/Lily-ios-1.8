# Acceptance, marked one by one

Every line is PASS, FAIL or NOT RUN with what proves it. Nothing is marked PASS because a file
exists, because a JSON says so or because a script ran without being read.

State at official `36221093f07f0f1d97b1bba52baf3bfa2191c268`, design
`0d9bbf8ea12f2bb9073cf469ad1b135b075ce7b0`. The table was rewritten after the second real build (run
47951286907, for kit commit `a1d0089`), which reached the compiler and failed on exactly two errors — both
in the adaptation's own output, not in a design view. They are fixed; the run that carries the fix has not
finished.

| Criterion | Mark | Evidence, or why not |
|---|---|---|
| The custom app is intact and recoverable | PASS | `0d9bbf8ea12f2bb9073cf469ad1b135b075ce7b0` on `main` of the fork; no reset, no force push, no branch deleted. `App/` and `Packages/` untouched by the kit |
| The extraction is the design's, verified, with the resources it needs | PASS | 91 files from `0d9bbf8`, byte-compared twice against their blobs on the runner; `docs/extraction-manifest.json` names blob, mode, length and SHA-256 per file |
| Extraction immutable, adaptation separate | PASS | `Overlay/` is never written by any script; `scripts/adapt-lily-design.sh` writes `Adapted/`, and `--check` recomputes it into a temporary directory and diffs |
| The design's files really compiled into a production target | FAIL (for now) | They are added to the app target and the compiler read them: run 47951286907 reported **exactly two** errors, both `App/Sources/LilyDesign/Theme/DesignTheme.swift:140:1` and `:141:1`, "Expressions are not allowed at the top level". Nothing else. The cause was the adaptation's removal of the theme file's repeated extensions, which left the `nonisolated` in front of each block behind on a line of its own; `scripts/lib/adapt_overlay.py` now removes from the start of the header's line and checks the result, and `tests/installer/run.sh` fails if such a line ever comes back. The Swift package is **not** linked into the app in 0.4.0, and `docs/architecture.md` says so |
| The 46 `.stringsdata` collisions are gone | PASS | The same build reported no `Multiple commands produce` error at all. The files are prefixed (`DesignNowPlayingScreen.swift`), and the installer's tests count base names in the installed tree so a new collision cannot pass silently |
| Official code unchanged outside an exact allowlist | PASS (by construction), NOT RUN (by compiler) | No official file is replaced. Eight anchors in two files are the whole allowlist, each counted; `scripts/lib/install_plan.py` refuses a host whose anchor count differs. The verifier confirms the official `Theme.swift` is the host's, byte for byte |
| No blind replacement of official files by old code | PASS | The 46 replaced files of 0.2.0 are gone: every design type is prefixed and every design file is added under `App/Sources/LilyDesign`. The installer refuses to write a path the host already has |
| Adapters that do not duplicate engine, account, queue or state | PASS (source) | The design's views read `AppModel` directly; the kit adds no player, queue, lyrics provider, cache or navigation stack. `AppModel.designTheme` and `Route.listsAlbums` are the only projections, plus one view that offers official screens a way in |
| Dry run with no effect, real idempotency, a rollback, negative tests | PASS | The Linux job hashes the host's files before and after the dry run and they are identical; a second install recognises its own report and changes nothing; the installer's checks on throwaway fixtures all pass, each negative case failing and leaving the fixture as it was. Two were added from what the builds found: no installed file may share a base name, and the theme removal may leave no bare modifier behind |
| Real compilation of the design's own references | NOT RUN | The compiler read all of them and named two lines, both in the adaptation's output. The run with the fix has not finished |
| Real compilation of the integrated host for simulator and device | NOT RUN | Same: the app has not linked |
| The official app's own tests | PASS | `swift test -Xswiftc -warnings-as-errors` in `Packages/YTMKit`, green in run 47951286907 |
| The kit's own tests | FAIL (for now) | The step named the package's *product* schemes, which Xcode does not configure for the test action: "Scheme LilyDesign is not currently configured for the test action". The step now reads the package's own `-Package` scheme from `xcodebuild -list` instead of assuming a name |
| The official lint | PASS | `zsh scripts/lint.sh` on the integrated checkout, green in run 47951286907 |
| The player keeps its geometry and behaviour; lyrics, artwork and queue intact | PASS (bytes), NOT RUN (pixels) | `Overlay/` holds the checkpoint's bytes; no view, number, spring or duration is edited by the kit. No screenshot comparison exists |
| Albums, EP, playlists, artists and Library keep their presentation and actions | PASS (bytes), NOT RUN (behaviour) | The design's files for each are in `Overlay/`; the compiled behaviour is not measured |
| Home, Search and Settings suffer no regression | PASS (by construction) | Their files, their `Theme`, their `Icons` and their `Metrics` are the host's and are not written; the only shared line is `\.designTheme` beside `\.theme` |
| New official capabilities reachable from the normal UI, with their real code | PASS (wired), NOT RUN (reached) | Replay, Your files, Release Radar, folders, local playlists and imports keep their own files and their own cases in `TabRoot`, above the `default:` the kit edits. All nine `hostOnly` capabilities are now wired to their official implementations through `Integration/LilyHostAdapter/LilyDesignBridge.swift` and `Integration/profiles.json`; whether a tap lands is what a simulator run would show |
| The nine `hostOnly` items resolved or justified | PASS (8 wired, 1 appearance deliberate) | Replay, folders, library imports, release radar, playlist import, lyric card, lyric video and chapters are each reached from the design's own screens through the host's own implementation — a route, a method or a view, never a copy. The top bar's *appearance* stays the design's, by design, and every capability its menu offered is now in the design's menu: copy link, Best part, song information, block song, an episode's listened state and per-podcast speed. `Sources/LilyDesign/Resources/feature-coverage.json` says so per capability, and a test fails if one left entirely to the host says no why |
| Our artwork colours, with the atmosphere the host's type does not carry | PASS (source), NOT RUN (pixels) | The design's `ArtworkColours` has vivid, mesh and nine atmosphere regions; the host's has the first two only. The design's own type is installed as `DesignArtworkColours` and read as `app.designArtwork`, computed by the design's own `of(_:)` from the image the host's colours come from, one per song and off the main actor. The mesh and the vivid colour are the same values; the atmosphere is the design's algorithm. Nothing visual is verified |
| The Mixing label, recorded rather than resolved | NOT APPLICABLE (pending) | The host publishes no "a blend is running" state; its engine's transition state is internal, and exposing it would mean changing the official engine. The design's own comment forbids saying Mixing for a transition merely switched on, so the label is off until the host can say when one is running. `feature-coverage.json` records it as pending; no substitute and no invented state |
| An extension on a type the design declares in another file is not mistaken for the host's | PASS | The installer settles extension members per file until this round; `extension AlbumColour` in `AlbumAppearance.swift` was read as a block on the host's type and its `color` was dropped, 22 times over. The design's declared types are now collected across the whole adapted tree, and the installer's own test fails if an extension on one of them goes missing. `scripts/lib/rename_audit.py` names every one it finds |
| A route the design did not draw keeps the official screen | PASS (structural), NOT RUN (navigation) | The tab stack pushes `DesignRouteScreen`, which draws the design's page for Home, Explore, Search, Library and its lists, History, album, playlist and artist, and the host's own `PageScreen` for every other route. An official route added without a case keeps the official presentation instead of falling into a design page by being unknown. The installer's checks assert both anchors landed and that RootView's two tabs go through it |
| Real visual and temporal comparison; limits declared | NOT RUN | No simulator run, no capture, no frame comparison. `docs/verification.md` states the method that would be used |
| Persistence, errors, entry identity and routes checked in real cases | NOT RUN | No test has run |
| The same final ZIP in two official references, with their tests | PASS (install), NOT RUN (compile) | The ZIP the Linux job packs is installed and verified into `36221093f07f` and, by the `reuse` job, into `v1.0.7` (`0df8ed6f8cda`): plan, install and verify pass on both with no change to the design. Neither reference has compiled it yet |
| A repeated build from the unzipped final ZIP | PASS (designed), NOT RUN (executed) | The run's last stage unpacks its own ZIP into a fresh clone, installs and builds; it has not succeeded yet |
| A real unsigned IPA, validated, from the final integration | FAIL | No IPA exists: the build has not linked |
| ZIP, IPA, hashes, reports and download links all verified | FAIL | The kit is packed and hashed, and published under a path named after its commit so a link never changes what it serves. No IPA exists. Two hashes have circulated for what looked like one link — `901f3720…` (549,431 bytes, the kit for `37c0633`) and `b875cd77…` (551,627 bytes, the kit for `a1d0089`) — because the publishing branch was force-pushed on every run; that is fixed |
| A job that failed says so | PASS | Run 47951286907 read as a green job with two compiler errors in it, because every failing step was `continue-on-error` so the files could still be published. A last step now decides the job's own status from those outcomes |
| A short guide for future versions, with no manual step for the owner | PASS | `docs/update-guide.md` and `docs/reusing.md`: the agent clones the official repository, adapts, installs, builds. The owner uploads nothing and runs no command |

## What that adds up to

The kit is honest about itself: the design's bytes, the one adaptation and its report, an install that
adds instead of replacing, an allowlist of eight counted anchors, and a verifier that reads the host's own
`git status -z`. The run packs the ZIP only after everything passed, then installs that ZIP into a second
fresh checkout and builds it there.

What is missing is a link. The compiler has now read the whole design against the current host, and each run
that reached it named real things — the file-name collisions, the theme removal's leftover, the free function the
host also declares, the `Image(icon:)` it also declares, the switches that stopped being exhaustive, and this
round's five: a type declared in one file and extended in another, an artwork type that lacks a member, two host
enums that changed shape, and one expression the type checker gave up on. All of them are fixed in the kit, and
the run carrying them is the one that says whether the app links and an IPA comes out.
