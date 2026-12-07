# Architecture

## The shape

```
LilyDesignContracts   pure values: snapshots, actions, colour maths. No SwiftUI, no host types.
        ^
        |
LilyDesign            DesignModel, the package's own colours, layout support. SwiftUI and the contracts only.
        ^
        |
LilyHostAdapter       compiled inside the app target, not in the package. Reads AppModel, projects it.
        ^
        |
Lily (the host)       one PlayerController, one Queue, one library, one navigation stack.
```

`LilyDesignContracts` and `LilyDesign` resolve and build with no reference to Lily, YTMKit or the network. That is what
makes the package portable: a second host, or a test target, can construct a `DesignModel` with fakes and draw every
surface. The adapter is the only place the two worlds meet, and it is source, compiled with the host, never injected.

## Why the design is an overlay, not only a package

The design's views read `AppModel` from the SwiftUI environment and call its methods directly. That is how they were
written, and rewriting them into pure contract consumers would be exactly the "regenerate our UI" that the brief
forbids: it would touch every view, and every touch is a chance to change a delay, a spring or a colour.

So the package holds what genuinely separates — the contracts, the model, the theme, the layout numbers — and the
views are copied byte for byte into `Overlay/`, which the host compiles as part of its own target. They keep calling
`app.player`, `app.openAlbum(of:)` and the rest, so they keep using the host's one player, queue and library, with no
adapter in the hot path and no second source of truth.

### The one name that had to change

The design's views read a `Theme` with `home` and `init(album:)`. The official `Theme` has neither, and has
`accentGradient`, `greetingGradient`, `accentBlend` and `titleShade`, which official Home, Search and Settings use. Two
types cannot share one name in one module, and replacing the official file would take those members away from screens
this kit was not asked to redesign.

So the design's colours are called `DesignTheme`, in the same directory, beside the official `Theme`, which is left
exactly as upstream has it. `scripts/adapt-lily-design.sh` makes that rename — `Theme` to `DesignTheme`, and the
environment key `\.theme` to `\.designTheme` — mechanically, on the copy, and removes the two extensions our copy of
the theme file repeats. No view, no animation, no number is touched, and the checkpoint stays provably the app's own
bytes.

`LilyDesignNowPlaying` sets `\.designTheme` for the player. The official `\.theme` is untouched everywhere else.

## What owns what

| State | Owner | The design reads it |
|---|---|---|
| playing song, position, rate, buffer, mixing | `PlayerController` | `PlaybackSnapshot` and `PlaybackClock` |
| queue entries, shuffle, repeat, autoplay | `PlayerController.queue`, `Settings` | `QueueSnapshot` |
| lyrics and their loading | `PlayerController.lyrics` | `LyricsSnapshot` |
| artwork colours, moving cover | `AppModel.artwork`, `PlayerController.motionClip` | `ArtworkSnapshot`, `MotionArtworkSnapshot` |
| pages and their cache | `AppModel.pageCache`, `PageModel` | `CatalogSnapshot` |
| library, pins, account | `AppModel`, `Settings` | `LibrarySnapshot` |
| navigation, sheets | `AppModel.sheet`, `TabNavigation` | `NavigationActions` |
| scroll offset, sheet state, which panel is open | the design's own views | — |

The last row matters: the design keeps its own scroll, its own selected mode and its own sheet, because that is what the
app's views already do, and hoisting them into a shared model would change behaviour for nothing.

## The clock

The position is never published as an observable value. The views that draw it read `PlaybackClock.time` on the
display's tick, exactly as `PlayerControls` reads `player.currentTime` inside a `Playhead` today. A pause, a seek, a
change of speed or a change of song is the host's answer on the next frame, because there is no second clock to fall out
of step. `DesignModel.seekCount` exists only so a view that reads the position while playing still notices a seek made
while paused, which is the app's own `lastSeek` trick.

## Deliberate limits

- **No XCFramework.** The views compile with the host and read its internals; a binary could only hide that, not fix it.
  Library evolution would freeze contracts the host itself keeps changing, and a device/simulator slice pair of a
  SwiftUI tree buys nothing.
- **No second engine.** No streaming, no cache, no database, no audio session, no Automix planner. Every one of those
  belongs to the host, and duplicating any of them is how a design kit turns into a fork.
- **No runtime patching.** No swizzling, no hooks on private symbols, no IPA patching. The integration is source, and it
  is verified by compiling and running, not by trusting a binary.
- **The mini player is out of scope** beyond what Now Playing needs. `MiniPlayer.swift` is copied because `TabRoot`
  presents it and it shares `PlayerPresentation`'s geometry, but it is not redesigned here.

## Updating

The kit versions independently of Lily. `docs/compatibility.json` records the design commit and the official commits
the kit was tested against; `docs/update-guide.md` is the procedure. A new official version is a new
`integration/<version>-<sha>` branch, the same kit pinned, and the compatibility patches re-checked — never a re-extract
of the design.
