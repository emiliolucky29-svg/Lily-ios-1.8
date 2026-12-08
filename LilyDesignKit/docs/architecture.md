# Architecture

This describes the kit as it is built and verified, not as it is hoped to become. Where a claim is not
backed by a build, it says so.

## The shape

```
Overlay/              the design's own bytes, straight out of the checkpoint, never edited
        |
        | scripts/adapt-lily-design.sh   (mechanical: a name, and only a name)
        v
Adapted/              the same files, every design type prefixed Design…
        |
        | scripts/install-lily-design.sh (add-only, one transaction)
        v
Lily (the host)       App/Sources/LilyDesign/**   the design's views, added
                      App/Sources/Shell/**        two files, a few counted anchors
                      Integration/profiles.json  seven counted edits, applied to Adapted/ on the way in
```

Nothing official is replaced. The host keeps every file it has, under its own name, with its own code, so
every official capability that existed before the install still compiles and still runs.

## Why the design's types and files carry a prefix

The design was written as the whole app: its files sit at the same paths as the official ones and declare
the same names — `Theme`, `NowPlayingScreen`, `PageScreen`, `PlayerBar`, `LibraryScreen`, `MiniPlayer`,
`Metrics`, `Icons`, `TrackRow`… Compiled beside the official sources — which is what installing into a
current Lily means — those names collide, and 0.2.0 resolved the collision by replacing 46 official files
with the design's older copies of them. That is how official code left the build while the report said
nothing was lost.

So every type the design declares at the top level of a file is given the design's own prefix:

| The design declares | It becomes | The official name |
|---|---|---|
| `struct Theme` | `struct DesignTheme` | `Theme`, untouched |
| `struct NowPlayingScreen` | `struct DesignNowPlayingScreen` | `NowPlayingScreen`, untouched |
| `struct PageScreen` | `struct DesignPageScreen` | `PageScreen`, untouched |
| `struct MiniPlayer` | `struct DesignMiniPlayer` | `MiniPlayer`, untouched |
| `\.theme` | `\.designTheme` | `\.theme`, untouched |
| `Theme.swift` (the file) | `DesignTheme.swift` | `Theme.swift`, untouched |

The file names carry it too, and for one reason: Swift writes one `.stringsdata` per source file, named after
the file, and the first real build failed 46 times with `Multiple commands produce '…/ArtworkView.stringsdata'`.
The file is `App/Sources/LilyDesign/NowPlaying/DesignNowPlayingScreen.swift`, beside the host's own
`NowPlayingScreen.swift`, and `tests/installer/run.sh` counts base names in the installed tree so the collision
cannot come back quietly.

`scripts/lib/adapt_overlay.py` makes that change on Swift tokens, not on text: a word inside a comment or
a string is left alone, and a name after a dot (a member, not a type) is left alone. It writes
`docs/adaptation-report.json`, which names every file it changed, every type it renamed and every symbol
it removed, so the difference between `Overlay/` and `Adapted/` is auditable line by line.

It also removes, from the design's copy of the theme file, the two extensions the official `Theme.swift`
already declares in the same module (`RGB.white`/`.black`/`.mixed`/`.darker`, `Color.init(rgb:)`). It names
the members it removes instead of cutting the file's tail, it refuses to remove a block that declares anything
beyond them, and it removes from the start of the header's line — the second real build's two errors were the
`nonisolated` it used to leave behind there.

Two files are not installed at all, and `Integration/exclusions.json` says why for each:
`Components/ScaledFont.swift`, which declares no type of its own, so the rename has nothing to rename, and
whose two `View` methods the host's own copy declares with identical bodies; and `Pages/PageModel.swift`,
which the host builds one of per screen and which the design's views read.

## Where the design is composed into the host

`Integration/composition.json` is the list, and it is the whole of it: eight anchors in two official files.
Each names the text it expects and how many times, so a host that moved stops the install rather than
editing the wrong place. `docs/integration-points.md` prints them, and says why a new official route keeps
its own official screen.

The host's own screens stay: Search, Settings, Replay, Your files, Release Radar, folders, local playlists
and the rest are official, reached from the host's own navigation, and unchanged. The design's screens take
the tabs and the routes the anchors name.

## What owns what

The design's views read `AppModel` directly — `app.player`, `app.openAlbum(of:)`, `app.pageCache` — exactly
as they were written. There is no second player, queue, lyrics provider, cache or navigation stack in the
kit, and no projection that renames `AppModel` into something else.

| State | Owner | The design reads it |
|---|---|---|
| playing song, position, rate, buffer, mixing | `PlayerController` | `app.player` |
| queue entries, shuffle, repeat, autoplay | `PlayerController.queue`, `Settings` | `app.player.queue` |
| lyrics and their loading | `PlayerController.lyrics` | `app.player.lyrics` |
| artwork colours, moving cover | `AppModel.artwork`, `PlayerController.motionClip` | `app.artwork` |
| pages and their cache | `AppModel.pageCache`, `PageModel` | `app.pageCache` |
| library, pins, account | `AppModel`, `Settings` | `app.isSignedIn`, `app.pinned` |
| navigation, sheets | `AppModel.sheet`, `TabNavigation` | `app.open(_:)`, `app.sheet` |
| scroll offset, sheet state, which panel is open | the design's own views | — |

## Deliberate limits, stated plainly

- **The design's views are not a standalone library.** They read `AppModel`, which is the app's own class,
  so they compile inside the app target. A Swift package that compiled without Lily would prove nothing about
  these views, and rewriting them into contract consumers would touch every view — which is the
  regeneration the brief forbids.
- **The Swift package is not linked into the app in 0.4.0.** `Sources/LilyDesignContracts` and
  `Sources/LilyDesign` build and pass their own tests, and they hold the presentation contracts, the colour
  maths and a host-free `DesignModel`. Nothing in the app reads them yet, so this kit does not claim they
  are the app's runtime. Linking them, or porting a screen to them, is the next step and it needs its own
  build.
- **No XCFramework, no binary, no swizzling, no IPA patching.** The integration is source.
- **No second engine.** No streaming, no cache, no database, no audio session, no Automix planner.
- **Nothing is deleted from the host.** The kit only adds files and edits the anchors above.

## Updating

The kit versions independently of Lily. `docs/compatibility.json` records the design commit, the official
commit, the toolchain and what was actually run against them; `docs/update-guide.md` is the procedure. A
new official version means: clone it, adapt the same `Overlay/` again, install, and read the compiler — the
design is never re-extracted and never regenerated.
