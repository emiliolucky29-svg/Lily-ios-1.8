# Updating Lily, keeping the design

The design is the kit; the official app is the code. An update moves the second and pins the first. This is the whole
procedure, and the reasoning behind each step.

## The branches

- `upstream/main` — the official app, fetched, never merged into and never edited. The comparison tree.
- `main` — your stable custom app.
- `integration/<version>-<sha>` — one branch per update. Nothing is pushed to `main` from it until the checks pass.

The kit itself is a folder, or its own repository pinned to a tag. Either way its commit is recorded in
`docs/compatibility.json` next to the official commit it was tested against.

## 1. Choose the version, and pin it

```sh
git fetch upstream
git log --oneline upstream/main -5
git rev-parse upstream/main          # the exact commit, not the branch
```

Stable, nightly or main: whichever you choose, the commit is what gets recorded. Do not mix files from two versions.

## 2. See what moved in what the design reads

```sh
LilyDesignKit/scripts/sync-lily-upstream.sh --host ../Lily-official --from <last tested> --to <new>
```

It prints `CHANGED` or `GONE` for each host file the design depends on. `GONE` is the one that matters: a rename breaks
a composition point, and the compiler will say so only after the install.

## 3. An isolated branch

```sh
git checkout -b integration/1.0.8-<sha> upstream/main
```

`main` stays as it is until the update is approved. If anything goes wrong, the branch is deleted and nothing was lost.

Or skip the branch entirely and use the workflow, which does the same in a fresh clone:

> Actions ▸ **Build Custom Lily** ▸ Run workflow, **upstream ref** = the commit or tag, **design ref** = `0d9bbf8`.

## 4. Install the same kit

```sh
LilyDesignKit/scripts/extract-lily-design.sh --repo ../Lily-custom --ref 0d9bbf8 --check
LilyDesignKit/scripts/inventory-lily-design.sh --repo ../Lily-custom --ref 0d9bbf8
LilyDesignKit/scripts/install-lily-design.sh --host ../Lily-official --dry-run
LilyDesignKit/scripts/install-lily-design.sh --host ../Lily-official
```

The `--check` proves the kit still holds the design's own bytes. The inventory prints what the install will replace
and what it will add. The installer refuses a dirty checkout, a missing anchor, or a project that no longer compiles
`App/` as a synchronized group, and it never removes a directory: it sorts each file into *replaces an official file*
or *is new*, and records the official hash of everything it displaces.

## 5. Build, and fix the adapter rather than the views

```sh
xcodebuild -list -project Lily.xcodeproj
xcodebuild -project Lily.xcodeproj -scheme Lily -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

A compile error is information: it names the host type that moved. Fix it in `Integration/LilyHostAdapter`, or by the
smallest edit to the design's view that the change genuinely requires — and record that edit in
`docs/integration-points.md` with its reason. What is not allowed is a rewrite of a view to make an error go away.

The one adaptation that is expected, and is a script rather than a hand edit, is `adapt-lily-design.sh`: it renames the
design's colours to `DesignTheme` and its environment key to `\.designTheme`, so the official `Theme` keeps every member
upstream gives it. If a new official version adds a member to `Theme` that official screens use, nothing changes here;
if it adds one the *design* needs, the design's copy is the place to add it.

## 6. The checks that must pass

- `swift test` in `LilyDesignKit`: the contracts and the design's own numbers.
- The host's own tests, unchanged: `cd Packages/YTMKit && swift test`.
- `scripts/verify-lily-design.sh --host ../Lily-official`: the overlay is the kit's, the composition point is single,
  no type is declared twice, and nothing outside the overlay and `RootView` changed.
- The workflow `.github/workflows/build-lily-design.yml`, which does all of the above on a runner and builds the app.

## 7. The review a compiler cannot do

Read the diff of the official commit for anything that adds a **capability** to one of the eight surfaces: a new menu
item, a new page section, a new action on a song, a new setting that changes playback or lyrics. Then open
`docs/feature-coverage.json` and, for each, answer one of:

- it has an entry in the design: done;
- it is reachable through a surface the design reuses (a menu, a sheet, a route): say which;
- it is blocked, and the user is told: say where;
- it is not applicable, and why.

An entry left as `blocked` or `officialSurface` is a decision, not a failure. An entry that does not exist is the
failure this step exists to catch, because nothing else will.

## 8. Approve, or don't

Only after 6 and 7: update `docs/compatibility.json` with the new official commit and the kit commit, commit the
integration branch, and merge it into `main` as one commit. If a check failed, `main` is untouched and the branch
carries the diagnosis.

## Doing it from a phone, with no Mac

The workflow takes the official ref and the kit ref as inputs, resolves both to commits, installs, verifies, builds and
leaves the kit's ZIP and the unsigned `.ipa` as artifacts. It is `workflow_dispatch` only: it never runs on a push and
never publishes. See the header of the workflow for what each input means and what the run leaves behind.

## What can be automated, and what cannot

| Automated | By hand |
|---|---|
| copying the design's bytes out of its commit | deciding that the design source has changed |
| installing the overlay and the one-line composition | reconciling a host type the design must now read differently |
| refusing a missing anchor, a dirty tree, a changed file | noticing a new capability with no entry |
| the package's tests, the host's tests, the build | comparing the app's look against the design's own |
| the ZIP, its SHA-256, the IPA | deciding to ship |

The middle row is the point of the whole exercise: the design stays still, and the work of an update is the host's
changes and the connections to them.
