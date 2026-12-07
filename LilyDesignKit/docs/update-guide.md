# Updating Lily, keeping the design

The design is the kit. An official update moves the app and leaves the design alone. This is the whole procedure,
and what each step is for.

You do not run any of it. You ask for an update and the agent runs `scripts/build-custom-lily.sh`, which does every
step below in one go and stops at the first thing that is wrong.

## What is pinned, and why

| What | Where | Why it is a commit and not a branch |
|---|---|---|
| the design | `Overlay/`, from `0d9bbf8` | the checkpoint's bytes; never re-extracted to build, only to make a new kit |
| the official app | `UPSTREAM_REF` in both workflows | a moving `main` turns each fix into a different problem |
| the kit | `docs/extraction-manifest.json` and `docs/adaptation-report.json`, hashed | an install knows exactly which kit made it |

## 1. Choose the official commit

```sh
git ls-remote https://github.com/Visxoz/Lily-ios.git refs/heads/main
```

Whatever comes back, the full SHA is what goes into `UPSTREAM_REF`. A tag or a branch name is resolved to its commit
before anything else happens, and the commit is recorded in the run's `compatibility.json`.

## 2. One command

```sh
LilyDesignKit/scripts/build-custom-lily.sh --upstream-ref <sha>
```

In order, and stopping at the first failure:

1. clone the official repository at that commit, into a directory of its own
2. check the host has what the install needs: a `PBXFileSystemSynchronizedRootGroup` over `App/`, and the anchors
3. extract the design from `0d9bbf8` and verify every file against its blob
4. adapt the design's names into `Adapted/`, and verify that tree against `Overlay/`
5. plan the install, and prove the dry run changed nothing in the host
6. install, verify, install again, and prove the second install changed nothing
7. the kit's own tests, and the installer's checks on throwaway fixtures
8. the official tests, the lint its CI runs, a simulator build, an unsigned IPA
9. write `build-info.json`, with the toolchain, the SDK, the IPA's SHA-256 and the checks that passed

`--no-build` stops after step 7, which is what runs anywhere without Xcode.

## 3. When it stops

Each failure names what moved, and the fix is in the kit, never in the host:

| What it says | What happened | What to do |
|---|---|---|
| `… has N of 'X', and the kit expects M` | an official file moved the text a composition point anchors on | read the new file, update the anchor in `Integration/composition.json`, and say why |
| `the host does not declare X` | the host renamed or removed a member the design calls | add an edit to `Integration/profiles.json` with the text it replaces and the reason, or declare it in the adapter |
| `the host already has App/Sources/LilyDesign/…` | a design file name is taken | the design's file names are prefixed; if a host file now uses the same prefixed name, the kit needs a new name, not a replacement |
| `every member it declares belongs to a type the host owns` | a design file adds nothing of its own | it is not installed, and the report says so |
| `the official tests failed` | the host itself is broken at that commit | choose another commit |

The kit never deletes an official file, never writes over one, and never edits `Overlay/`. A fix that is not in the
kit's own files or its profiles is a fix the next update will lose.

## 4. A second official version

Once one commit builds, the same ZIP is tried on another, with real differences between them. Nothing of the design
is re-extracted: only `Integration/profiles.json` and `Integration/composition.json` may differ, and both travel in
the ZIP.

```sh
LilyDesignKit/scripts/build-custom-lily.sh --upstream-ref <the other sha>
```

What has to be recorded, per commit, in `docs/compatibility.json`: extract, adapt, install, verify, second install,
the official tests, lint, build, IPA — each one passed, failed or not run, with the toolchain. A version is
`supported` because a build passed on it, never because it shares a name with one that did.

## 5. What the kit carries, so none of this needs the old app

- `Overlay/` — the design's 91 files, byte for byte, with `docs/extraction-manifest.json` naming blob, length, mode
  and SHA-256 for each.
- `Adapted/` — the same files after the mechanical rename, with `docs/adaptation-report.json` naming every change.
- `Integration/` — the adapter, the composition points, the exclusions, the version profiles.
- `scripts/` — extract, adapt, install, verify, inventory, package, publish, build.
- `tests/installer/` — the checks that must fail when they should.
- `docs/` — this file and the reports.

The old app is needed only to make a *new* kit from a *new* checkpoint. Building from a kit that already exists needs
nothing but the official repository.

## The commands, if you ever want them

```sh
# the whole thing, for an official commit
LilyDesignKit/scripts/build-custom-lily.sh --upstream-ref <sha>

# the parts
LilyDesignKit/scripts/extract-lily-design.sh --repo .. --ref 0d9bbf8
LilyDesignKit/scripts/extract-lily-design.sh --repo .. --ref 0d9bbf8 --check
LilyDesignKit/scripts/adapt-lily-design.sh
LilyDesignKit/scripts/adapt-lily-design.sh --check
LilyDesignKit/scripts/install-lily-design.sh --host ../Lily-official --dry-run
LilyDesignKit/scripts/install-lily-design.sh --host ../Lily-official
LilyDesignKit/scripts/verify-lily-design.sh --host ../Lily-official
LilyDesignKit/scripts/install-lily-design.sh --host ../Lily-official --uninstall
LilyDesignKit/scripts/inventory-files.sh --host ../Lily-official
LilyDesignKit/scripts/package-lily-design.sh
LilyDesignKit/scripts/publish-file.sh --file dist/LilyDesignKit-source.zip --label KIT
LilyDesignKit/tests/installer/run.sh
python3 LilyDesignKit/scripts/lib/host_api_audit.py LilyDesignKit/Adapted/App/Sources ../Lily-official /tmp/audit.json
```
