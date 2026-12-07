# Integration points

Everything the kit does to a Lily checkout, where it does it, and why. Two rules shape it:

1. **No directory is removed.** Each of the design's files either replaces an official file at the same path or is new.
2. **Every replaced file is named**, with the SHA-256 of the official file it displaced, so nothing disappears quietly.

## How the overlay is sorted

The overlay mirrors `App/Sources`. The installer decides per file, against the host as it is:

| Case | What happens | Why |
|---|---|---|
| the host has a file at that path | the design's file replaces it | the type it declares is one we redesigned (`NowPlayingScreen`, `LyricsPanel`, `Theme`…) |
| the host has nothing there | the design's file is added | a view only we have (`PlayerBar`, `PlayerPhonePresentation`, `AlbumPalette`…) |

Both lists are written to `<host>/.lilydesign/install-report.json`, with each replaced file's official hash.
`docs/inventory.md` prints the same split before anything is installed.

**The consequence, stated plainly:** the official Home, Search and Settings screens then draw with our `Theme`,
`Icons`, `Metrics` and shared components, because those types are ours now. They are a superset — the official screens
compile against them — but it is a change to surfaces this kit was not asked to redesign. If that is not wanted,
narrow `manifest/files.tsv` to the player's own directories and reconcile the two `Theme`s by hand.

## 1. `App/Sources/{Theme,Components,NowPlaying,Pages,Library}` — replaced or added

See above. Nothing references the directories by name: the host's target uses a
`PBXFileSystemSynchronizedRootGroup` over `App/` (`Lily.xcodeproj/project.pbxproj`, the `AA…S01` group), so a new file
is compiled without the project being edited. If upstream ever replaces that group with an explicit file list, the
installer stops with a diagnosis rather than installing a kit that will not compile.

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

`LilyDesignNowPlaying` is `NowPlayingScreen()` with the design's `DesignModel` in the environment. The zoom, the sheet
and the app's environment are unchanged. The installer requires exactly one `NowPlayingScreen()` in that file and
refuses otherwise, which is the signal that upstream moved the player's presentation.

## 4. `PageBody` — one line, for the page actions

The app builds its `PageModel` inside `PageBody`, one per screen. The page actions need *that* model, because an edit
must land on the page the reader is looking at as well as on the cached copy. So `PageBody.body` gains:

```swift
.onAppear { LilyDesignPageRegistry.register(model, for: route) }
```

`LilyDesignPageRegistry` is in the adapter. It holds the model weakly, and falls back to a model seeded from the host's
cached page when a menu is used away from the page. **This is the second and last edit to an official file**, and it is
one line. Without it the page actions would update the cache and leave the screen behind, which is worse than not
having them.

## The 46 replaced files, and what happens to what they had

The install replaces an official file wherever the design has one at the same path. That is a real risk, so it is
checked rather than trusted:

`scripts/compare-replaced-files.sh` reads each official file from the host's `HEAD`, extracts the declarations it makes
(types, functions, properties, cases) and reports the ones the design's version does not declare. Every entry it prints
is a place where the design may have dropped something official still needs. It is a declaration-level filter, not a
verdict: it cannot see that a body changed, so the entries are reviewed by hand and the outcome goes in
`docs/feature-coverage.json`.

The three outcomes, and what each demands:

| Outcome | What it means | What to do |
|---|---|---|
| the design's version is a superset | every official declaration is still there | nothing; the design is the official file with our drawing |
| official gained a member the design lacks | a capability the official screen offered | port it into the design's file, or reach it through an official surface, and record which |
| official changed a body the design also changed | both sides edited the same logic | keep the design's presentation and take the official behaviour, line by line |

The known case is `Theme`: official has `accentGradient`, `greetingGradient`, `accentBlend` and `titleShade`, which our
version never had. That is why the design's colours are `DesignTheme` in their own file and the official `Theme` is
never replaced — the verifier checks that it still carries `accentGradient`.

Official's newer files — `Replay*`, folders, imports, `LyricShare`, `LyricVideo`, `ChaptersPanel`, `NowPlayingTopBar`,
`PhoneLyrics`, `SungText`, `LyricCard`, `TrackSwipe`, `CreditsSheet`, `VersionsSheet`, `EpisodeMark`, `FastScroller`,
`TrackSelection` — are **not** in the design's overlay, so they are never replaced and stay in the build. What they
lack is an entry point from the design's screens, which is a separate question from whether the file survived.

## 5. Nothing else

- **No `project.pbxproj` edit.** See above.
- **No `Package.swift` edit.** The views compile in the host target; the package's targets are built by `swift test`.
- **No entitlements, bundle identifier, App Group or Keychain change.** The design reads no new capability.
- **No new resource.** SF Symbols, our own icon paths and colour maths; no asset, string or font catalogue.
- **No removed file.** The kit never deletes anything the host has.

## What upstream has that our base did not

Official `main` has moved well beyond the commit our design was made on. These are present there and absent from the
design's source, and the list is what the first real build has to be judged against:

| Official area | What the design does today |
|---|---|
| `Replay*`, `LibraryChips`, `LibraryShortcuts`, folders, imports, `YourFilesScreen` | untouched: the design's `LibraryScreen` replaces the official one, so these screens are unreachable from Library |
| `LyricShare`, `LyricShareSheet`, `LyricVideo`, `LyricExport`, `LyricsOptions` | the design's `LyricsPanel` has its own share path (`LyricsActions.share`); the official lyric-video and export surfaces are not reached |
| `ChaptersPanel`, `NowPlayingTopBar`, `PhoneLyrics`, `SungText`, `LyricCard` | not drawn: the design's player has its own header and lyrics |
| `FastScroller`, `TrackSelection`, `PastEdges`, `StickyTitle`, `UploadButton` | not drawn by the design's pages |
| `AppModel+Folders/History/LocalLibrary/LyricActivity/Scrobbling/Uploads/Widget`, `AppNavigation`, `Intents`, `Widget` | untouched: these are the host's, and the design reads them only through the contracts |

Every one of these is a **known gap**, not an oversight: `docs/feature-coverage.json` records each with its state. The
first build's report names which of them still compile and which the design's files have made unreachable.

## The compatibility points to re-check on every update

| Point | What can change | What the kit does |
|---|---|---|
| `NowPlayingScreen()` in RootView | renamed, or presented twice | installer refuses unless exactly one exists |
| `PageBody`'s `model` | renamed, or built elsewhere | the registry line fails to compile; the page actions go with it |
| `PBXFileSystemSynchronizedRootGroup` over `App/` | replaced by an explicit file list | installer refuses |
| `PlayerController`'s surface | a property or method renamed | the overlay fails to compile, which is the intended signal |
| `Queue<Track>.Entry`, `Lyrics`, `Settings`, `PageHeader` | a field renamed, or a capability added | a rename fails to compile; **an addition compiles and is invisible**, which is why `docs/feature-coverage.json` is reviewed by hand |
