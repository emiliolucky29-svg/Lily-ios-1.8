# Reusing LilyDesignKit on a future Lily

The kit is meant to be pinned and reused, not rebuilt. An update moves the official code and re-applies the kit; our
views are read once, from our own commit, and never retyped.

## What is in the ZIP

```
LilyDesignKit/
  Package.swift                 LilyDesignContracts and LilyDesign, with no dependency on Lily
  Sources/                      the contracts (values, actions) and the design's model and colours
  Overlay/App/Sources/          our views, byte for byte from the checkpoint
  Integration/LilyHostAdapter/  the bridge compiled inside the app target
  Integration/patches/          the one-line page-screen patch, as a record
  manifest/files.tsv            what is extracted, and what is only named
  scripts/                      extract, adapt, install, verify, inventory, package, report
  docs/                         architecture, integration points, coverage, verification, this guide
  LICENSE, NOTICE               GPL-3.0, and what was taken and from where
```

## Into a fresh official checkout, by hand

```sh
git clone https://github.com/Visxoz/Lily-ios.git Lily-official
cd Lily-official && git checkout <the version you want>

# 1. The design, from its own commit. Needs the custom repository, or its commit in this one.
bash LilyDesignKit/scripts/extract-lily-design.sh --repo ../Lily-custom --ref 0d9bbf8

# 2. What will be replaced and what will be added, before anything is written.
bash LilyDesignKit/scripts/inventory-lily-design.sh --repo ../Lily-custom --ref 0d9bbf8

# 3. In, with the one adaptation. --dry-run first, if you like.
bash LilyDesignKit/scripts/install-lily-design.sh --host . --dry-run
bash LilyDesignKit/scripts/install-lily-design.sh --host .
```

The installer refuses a dirty checkout, a missing anchor, or a project that no longer compiles `App/` as a
synchronized group. It never removes a directory, and it writes `.lilydesign/install-report.json` naming every official
file it replaced and that file's official SHA-256.

## Without a Mac

`.github/workflows/build-lily-design.yml` does the whole of it on a runner: clone, extract, verify, adapt, inventory,
install, lint, test, build, package, and publish the kit's ZIP and an unsigned IPA as artifacts. Start it from
**Actions ▸ Build Custom Lily ▸ Run workflow** with the official ref and the design ref.

## What to change when an official version moves

| Symptom | What to do |
|---|---|
| the installer says the anchor is gone | the player or the page screen moved. Read `docs/integration-points.md`, adapt the one line, and update the patch in `Integration/patches/`. |
| the installer says the project no longer uses a synchronized group | the overlay's files must be added to the target by hand, or the project's group structure copied. |
| the build fails in the adapter | a host type moved. Fix it in `Integration/LilyHostAdapter`, not in a view. |
| the build fails in one of our views | the host API that view reads changed. The smallest edit that makes it compile is allowed; record it in `docs/integration-points.md` with its reason. A rewrite to make an error go away is not. |
| it builds, but an official feature is unreachable | a capability the design's screen does not draw. Add it to `docs/feature-coverage.json` as `hostOnly` or, better, wire it, and say which. |

## What is deliberately not automated

The decision that a new official capability is covered, blocked or not applicable. A compiler cannot see a feature that
exists in the host and nowhere in the design, which is why `feature-coverage.json` is reviewed by hand on every update
and why `Tests/LilyDesignTests` fails if a surface records no gaps at all.

## Versioning

The kit versions on its own (`docs/compatibility.json`). A change to the contracts bumps `contractsVersion`. The host
commit it was tested against is recorded beside it, because a version number alone does not say what it was built with.
