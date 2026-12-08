# Reusing LilyDesignKit on a future Lily

The kit is meant to be pinned and reused, not rebuilt. An update moves the official code and re-applies the kit; our
views are read once, from our own commit, and never retyped.

## What is in the ZIP

```
LilyDesignKit/
  Package.swift                 LilyDesignContracts and LilyDesign, with no dependency on Lily
  Sources/                      the contracts (values, actions) and the design's model and colours
  Overlay/App/Sources/          our views, byte for byte from the checkpoint, 91 files
  Adapted/App/Sources/          the same files after the mechanical rename, with a report of every change
  Integration/LilyHostAdapter/  the adapter compiled inside the app target
  Integration/composition.json  the 8 anchors in 2 official files, each with the text it expects
  Integration/exclusions.json   the design's files the install must not write, and why
  Integration/profiles.json     corrections for host changes the design cannot know, and why
  manifest/files.tsv            what is extracted, and what is only named
  scripts/                      extract, adapt, install, verify, inventory, package, publish, build
  tests/installer/              the checks that must fail when they should
  docs/                         architecture, integration points, coverage, verification, this guide
  LICENSE, NOTICE               GPL-3.0, and what was taken and from where
```

## Into a fresh official checkout, with one command

```sh
git clone https://github.com/Visxoz/Lily-ios.git Lily-official
cd Lily-official && git checkout <the exact commit>

bash ../LilyDesignKit/scripts/build-custom-lily.sh --upstream-ref <the exact commit>
```

It clones, checks the host's shape, adapts, plans, installs, verifies, installs again, runs the tests, lints, builds
and packages the IPA, and writes `build-info.json` with what passed and with which toolchain. `--no-build` stops
before the build, which is what runs anywhere without Xcode.

## By hand, step by step

```sh
bash LilyDesignKit/scripts/adapt-lily-design.sh
bash LilyDesignKit/scripts/install-lily-design.sh --host . --dry-run
bash LilyDesignKit/scripts/install-lily-design.sh --host .
bash LilyDesignKit/scripts/verify-lily-design.sh --host .
```

The installer refuses a dirty checkout, a path it would collide with, an anchor that is not there exactly as often as
the kit says, a project that no longer compiles `App/` as a synchronized group, and a kit whose files do not match its
own manifest. It writes `.lilydesign/install-report.json` naming every file it added, every official file it edited,
and every profile it applied.

**It never replaces an official file.** The design's files go under `App/Sources/LilyDesign/`, with the design's own
type names and file names, and the only official files written are the eight anchors' two.

## Without a Mac

Two workflows, separate on purpose:

- `.github/workflows/lily-design-kit-checks.yml` (Linux, about a minute): extract, adapt, the rename audit, the
  installer's checks, the plan against a real checkout, install, verify, second install, the inventory of all 91
  files, pack, publish under a path named after the commit. It needs no Xcode, so the kit is downloadable whatever
  the Mac queue does. It also tries the same kit on `v1.0.7`.
- `.github/workflows/lily-design-delivery.yml` (macOS, `xcode-27`): takes the ZIP the Linux job packed for the same
  commit, installs from it, runs the kit's tests and the official ones, lints, builds, packages an unsigned test
  IPA, and gates the result by installing the same ZIP into a second clean checkout and building that.

Both are keyed by the commit in their `concurrency` group, so a push never replaces a delivery that is waiting or
building; `workflow_dispatch` with its `commit` input repeats a delivery for a commit already pushed.

## What to change when an official version moves

| Symptom | What to do |
|---|---|
| `… has N of 'X', and the kit expects M` | the anchor moved. Read the new file, update `Integration/composition.json`, and say why in its `why`. |
| `the host does not declare X` | the host renamed or removed a member the design calls. Add an edit to `Integration/profiles.json`, with the text it replaces and the reason. |
| `… has 4 of '…', and the kit expects 5` | a profile's text moved. Read the adapted file, correct the `find` and its `count`, and say why. A profile that no longer applies stops the install; it never applies half. |
| the build fails in the adapter | a host type moved. Fix it in `Integration/LilyHostAdapter`, not in a view. |
| the build fails in one of our views | the host API that view reads changed. The smallest edit that makes it compile is allowed, in a profile or the adapter — never in `Overlay/`, which is the checkpoint's bytes. A rewrite to make an error go away is not. |
| `Multiple commands produce …/X.stringsdata` | two source files share a base name in one target. The design's files are prefixed for exactly this; a new collision needs a new name, and the installer's checks count them. |
| `Expressions are not allowed at the top level` | the adaptation removed a block and left a modifier behind. `trim_repeated_extensions` in `scripts/lib/adapt_overlay.py` is where that is decided; it checks the line it starts on and fails rather than cutting too little. |
| the job says success with errors in it | a step is `continue-on-error` so the files are published anyway. The last step of the delivery job decides its status from those outcomes; keep it last. |
| it builds, but an official feature is unreachable | a capability the design's screen does not draw. Wire it through its official screen — a row in `DesignHostEntries`, a route, or the host's own method — and record it in `docs/feature-coverage.json` with the stages it reached; or say why it is not wired, as chapters and the top bar do. |

## What is deliberately not automated

The decision that a new official capability is covered, blocked or not applicable. A compiler cannot see a feature that
exists in the host and nowhere in the design, which is why `feature-coverage.json` is reviewed on every update.

## Versioning

The kit versions on its own (`docs/compatibility.json`). The host commit it was tested against is recorded beside it,
with what each step returned, because a version number alone does not say what it was built with.

## Asking for an update, from the iPhone

Open a chat in a FreeMilk project that holds this repository, attach the kit's ZIP if it is not already there, and say:

> Aquí tienes LilyDesignKit. Instálalo sobre la última versión oficial de Lily-ios
> (https://github.com/Visxoz/Lily-ios), conserva mi diseño tal cual y no sobrescribas ningún archivo
> oficial. Si algo del host ha cambiado, corrígelo dentro del kit —perfiles, adaptador o puntos de
> composición— y no en mi Overlay. Compila, pruébalo y dame el ZIP final, el IPA unsigned y sus SHA-256.

That is the whole request. The agent has the kit's scripts, its docs and its checks; nothing else is needed from you.
