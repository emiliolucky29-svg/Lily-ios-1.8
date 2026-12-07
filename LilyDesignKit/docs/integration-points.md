# Integration points

Everything the kit does to a clean Lily checkout, where it does it, and why.

## 1. `App/Sources/{Theme,Components,NowPlaying,Pages,Library}` — replaced

The overlay mirrors `App/Sources` exactly, and each of those directories is replaced whole, so the design's files take
the place of the official ones at the same paths. Nothing is added alongside: one `Theme`, one `NowPlayingScreen`, one
of every shared component, no duplicate declarations.

Nothing references the directories by name either: the host's target uses a `PBXFileSystemSynchronizedRootGroup` over
`App/` (see `Lily.xcodeproj/project.pbxproj`, the `AA…S01` group), so the files are compiled without the project being
edited.

**The consequence to weigh first:** the official Home, Search and Settings screens then draw with our `Theme` and our
shared components. They are a superset, so they compile, but it is a change to surfaces this kit was not asked to
redesign. Narrow `manifest/files.tsv` if you would rather not have it.

## 2. `App/Sources/LilyDesign/LilyDesignBridge.swift` — added

The adapter, in a directory of its own, compiled with the target like everything else under `App/`.

## 3. `App/Sources/Shell/RootView.swift` — one line

```swift
case .nowPlaying:
    NowPlayingScreen()
        .navigationTransition(.zoom(sourceID: app.tab, in: transition))
```

becomes

```swift
case .nowPlaying:
    LilyDesignNowPlaying()
        .navigationTransition(.zoom(sourceID: app.tab, in: transition))
```

`LilyDesignNowPlaying` is defined in `Integration/LilyHostAdapter/LilyDesignBridge.swift`, and is `NowPlayingScreen()`
with the design's `DesignModel` put in the environment. The zoom transition, the sheet's own presentation and the app's
environment are all unchanged, so the player opens and closes exactly as it does now.

Why this one line and not a factory: the host builds the player in exactly one place, inside `SheetContent`'s switch.
A typed factory would add an indirection with one caller. If upstream ever builds it in two places, the installer's
anchor check fails (it requires exactly one `NowPlayingScreen()`), which is the signal to look at the change.

## 4. Nothing else

- **No `project.pbxproj` edit.** See above.
- **No `Package.swift` edit.** The package is not added as a dependency: the views compile in the host target, and the
  package's own targets are built separately by `swift test`. A host that wants the contracts as a library can add
  `LilyDesignKit` as a local package; nothing breaks either way.
- **No entitlements, bundle identifier, App Group or Keychain change.** The design reads no new capability.
- **No new resource.** The design draws with SF Symbols and its own colour maths; there is no asset catalogue, no
  string catalogue and no font to carry.

## The compatibility points to re-check on every update

| Point | What can change | What the kit does |
|---|---|---|
| `NowPlayingScreen()` in RootView | renamed, or presented twice | installer refuses unless exactly one exists |
| `PBXFileSystemSynchronizedRootGroup` over `App/` | replaced by an explicit file list | installer refuses; the overlay must be added to the target |
| `PlayerController`'s public surface | a property or method renamed | the overlay's views fail to compile, which is the intended signal |
| `Queue<Track>.Entry` | its `id`, `item`, `origin` renamed | `QueueSections`, `QueueTrackRows` and `UpNextPanel` fail to compile |
| `Lyrics` and `LyricsState` | a field added or renamed | `LyricsPanel` fails to compile; a *new* capability (a second translation, say) compiles and is invisible, which is why the coverage record is reviewed by hand |
| `Settings` | a new preference | compiles, and is invisible until the design's own switch is added |
| `PageHeader` / `Page` | a new section kind | compiles, and draws nothing until `PageContent`'s switch learns it |

The last three rows are the reason `docs/feature-coverage.json` is not generated: a compiler cannot see a feature that
exists in the host and nowhere in the design. The update guide's step 7 is the review that catches it.

## When the adapter is needed

`LilyDesignBridge` projects the host into the contracts for anything that draws from them — the design's own model, a
future surface written against the contracts, and the tests' fakes. Its `TODO(host)` markers name the calls that must be
checked against the host's page model before it compiles: the app builds a `PageModel` per screen in `PageScreen`, and
`AppModel` does not hold it, so the composition point has to hand it over (a `pageModels: [Route: PageModel]` on
`AppModel` is the smallest change). That is a host change, deliberately not made here: it is one of the places where the
design and the official app must be reconciled by hand, and it is listed in `docs/verification.md` as open.
