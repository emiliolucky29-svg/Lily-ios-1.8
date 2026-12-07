# Acceptance, marked one by one

Every line is PASS, FAIL or NOT RUN with what proves it. Nothing is marked PASS because a file
exists, because a JSON says so or because a script ran without being read.

The state below is the state of this repository at the commit this file was written with. The last
delivery run that reached an install used the 0.2.0 architecture; this one has been pushed but its run is
still queued on the runner, so the build column is honest about that.

| Criterion | Mark | Evidence, or why not |
|---|---|---|
| The custom app is intact and recoverable | PASS | `0d9bbf8ea12f2bb9073cf469ad1b135b075ce7b0` on `main` of the fork; no reset, no force push, no branch deleted. `App/` and `Packages/` untouched by the kit |
| The extraction is the design's, verified, with the resources it needs | PASS | 91 files from `0d9bbf8`, byte-compared twice against their blobs in run 47924890575; `docs/extraction-manifest.json` names blob, mode, length and SHA-256 per file |
| Extraction immutable, adaptation separate | PASS | `Overlay/` is never written by any script; `scripts/adapt-lily-design.sh` writes `Adapted/`, and `--check` recomputes it into a temporary directory and diffs |
| The package and overlay really compiled into a production target | FAIL | The design's files are added to the app target and compiled with it, but no build has reached the compiler since this architecture was written: the run is queued. The Swift package is **not** linked into the app in 0.3.0, and `docs/architecture.md` says so |
| Official code unchanged outside an exact allowlist | PASS (by construction), NOT RUN (by compiler) | No official file is replaced. Eight anchors in two files are the whole allowlist, each counted; `scripts/lib/install_plan.py` refuses a host whose anchor count differs |
| No blind replacement of official files by old code | PASS | The 46 replaced files of 0.2.0 are gone: every design type is prefixed and every design file is added under `App/Sources/LilyDesign`. The installer refuses to write a path the host already has |
| Adapters that do not duplicate engine, account, queue or state | PASS (source) | The design's views read `AppModel` directly; the kit adds no player, queue, lyrics provider, cache or navigation stack. `AppModel.designTheme` is the only projection |
| Dry run with no effect, real idempotency, a rollback, negative tests | PASS (source), NOT RUN (executed) | The dry run writes nothing and the workflow hashes the host's status before and after; a second install recognises its own report and changes nothing; a failure restores what was written. The negative cases are enumerated in `docs/verification.md` and are not yet executed |
| Real compilation of the design's own references | NOT RUN | No run has reached the compiler since this architecture was written |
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
| ZIP, IPA, hashes, reports and download links all verified | FAIL | The only real links are the previous run's (`47924890575`), which carry the 0.2.0 kit and not this one |
| A short guide for future versions, with no manual step for the owner | PASS | `docs/update-guide.md` and `docs/reusing.md`: the agent clones the official repository, adapts, installs, builds. The owner uploads nothing and runs no command |

## What that adds up to

The kit is honest about itself: the design's bytes, the one adaptation and its report, an install that
adds instead of replacing, an allowlist of eight counted anchors, and a verifier that reads the host's own
`git status -z`. The run packs the ZIP only after everything passed, then installs that ZIP into a second
fresh checkout.

What is missing is the compiler. No build has been read since the architecture changed, so nothing here
claims the design's views meet the current host's API. `PageModel`, `AppModel` and the page layer have
moved a long way since the design's base, and the first real build is where that shows.
