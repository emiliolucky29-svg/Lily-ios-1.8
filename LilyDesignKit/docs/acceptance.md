# Acceptance, marked one by one

Every line is PASS, FAIL or NOT RUN with what proves it. Nothing is marked PASS because a file
exists, because a JSON says so or because a script ran without being read.

State at official `36221093f07f0f1d97b1bba52baf3bfa2191c268`, design
`0d9bbf8ea12f2bb9073cf469ad1b135b075ce7b0`. The table below was written after the first real build: it
reached the compiler and failed on one thing, the duplicate `.stringsdata` outputs of files that kept the
host's names, which is fixed. Everything marked NOT RUN has not run.

Every row was checked against what the runs actually returned, on the commit named above.

| Criterion | Mark | Evidence, or why not |
|---|---|---|
| The custom app is intact and recoverable | PASS | `0d9bbf8ea12f2bb9073cf469ad1b135b075ce7b0` on `main` of the fork; no reset, no force push, no branch deleted. `App/` and `Packages/` untouched by the kit |
| The extraction is the design's, verified, with the resources it needs | PASS | 91 files from `0d9bbf8`, byte-compared twice against their blobs in run 47924890575; `docs/extraction-manifest.json` names blob, mode, length and SHA-256 per file |
| Extraction immutable, adaptation separate | PASS | `Overlay/` is never written by any script; `scripts/adapt-lily-design.sh` writes `Adapted/`, and `--check` recomputes it into a temporary directory and diffs |
| The package and overlay really compiled into a production target | FAIL (for now) | The design's files are added to the app target and the compiler did reach them: the first build failed only on 46 duplicate `.stringsdata` outputs from files that kept the host's names. That is fixed by prefixing the file names too. No build has yet finished. The Swift package is **not** linked into the app in 0.3.0, and `docs/architecture.md` says so |
| Official code unchanged outside an exact allowlist | PASS (by construction), NOT RUN (by compiler) | No official file is replaced. Eight anchors in two files are the whole allowlist, each counted; `scripts/lib/install_plan.py` refuses a host whose anchor count differs |
| No blind replacement of official files by old code | PASS | The 46 replaced files of 0.2.0 are gone: every design type is prefixed and every design file is added under `App/Sources/LilyDesign`. The installer refuses to write a path the host already has |
| Adapters that do not duplicate engine, account, queue or state | PASS (source) | The design's views read `AppModel` directly; the kit adds no player, queue, lyrics provider, cache or navigation stack. `AppModel.designTheme` is the only projection |
| Dry run with no effect, real idempotency, a rollback, negative tests | PASS | The Linux job hashes the host's files before and after the dry run and they are identical; a second install recognises its own report and changes nothing; 44 installer checks on throwaway fixtures all pass, each negative case failing and leaving the fixture as it was |
| Real compilation of the design's own references | NOT RUN | The compiler read the design's files and reported only the `.stringsdata` collisions; the run that carries the fix has not finished |
| Real compilation of the integrated host for simulator and device | NOT RUN | Same |
| The official and kit tests, without reduced coverage | NOT RUN | The steps exist; the run is queued |
| The player keeps its geometry and behaviour; lyrics, artwork and queue intact | PASS (bytes), NOT RUN (pixels) | `Overlay/` holds the checkpoint's bytes; no view, number, spring or duration is edited by the kit. No screenshot comparison exists |
| Albums, EP, playlists, artists and Library keep their presentation and actions | PASS (bytes), NOT RUN (behaviour) | The design's files for each are in `Overlay/`; the compiled behaviour is not measured |
| Home, Search and Settings suffer no regression | PASS (by construction) | Their files, their `Theme`, their `Icons` and their `Metrics` are the host's and are not written; the only shared line is `\.designTheme` beside `\.theme` |
| New official capabilities reachable from the normal UI, with their real code | PASS (still compiled), NOT RUN (reached) | Replay, Your files, Release Radar, folders, local playlists and imports keep their own files and their own cases in `TabRoot`, above the `default:` the kit edits. Whether the design's screens offer an entry to them is recorded as `hostOnly` in `docs/feature-coverage.json` and is not done |
| The nine `hostOnly` items resolved or justified | FAIL | They are recorded, not resolved: this revision states the gap instead of claiming it closed |
| Real visual and temporal comparison; limits declared | NOT RUN | No simulator run, no capture, no frame comparison. `docs/verification.md` states the method that would be used |
| Persistence, errors, entry identity and routes checked in real cases | NOT RUN | No test has run |
| The same final ZIP in two official references, with their tests | NOT RUN | One upstream reference is pinned for the next run; a second is not attempted |
| A repeated build from the unzipped final ZIP | PASS (designed), NOT RUN (executed) | The run's last stage unpacks its own ZIP into a fresh clone, installs and builds; it has not run |
| A real unsigned IPA, validated, from the final integration | FAIL | No IPA has been produced from this architecture |
| ZIP, IPA, hashes, reports and download links all verified | FAIL | The kit is packed and hashed (`c53a1444a7a077d10d7ccc740b6f5b8094388ac66781712071ccc8ff8a7f651a`, 543,148 bytes), but no host served it back byte for byte from the runner, so no link is offered. No IPA exists |
| A short guide for future versions, with no manual step for the owner | PASS | `docs/update-guide.md` and `docs/reusing.md`: the agent clones the official repository, adapts, installs, builds. The owner uploads nothing and runs no command |

## What that adds up to

The kit is honest about itself: the design's bytes, the one adaptation and its report, an install that
adds instead of replacing, an allowlist of eight counted anchors, and a verifier that reads the host's own
`git status -z`. The run packs the ZIP only after everything passed, then installs that ZIP into a second
fresh checkout.

What is missing is the compiler. No build has been read since the architecture changed, so nothing here
claims the design's views meet the current host's API. `PageModel`, `AppModel` and the page layer have
moved a long way since the design's base, and the first real build is where that shows.
