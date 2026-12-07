# Integration points

Everything the kit does to a Lily checkout, where it does it, and why. Two rules shape it:

1. **No official file is replaced, and none is removed.** Every one of the design's files is added under
   `App/Sources/LilyDesign/`, with the design's own type names.
2. **Every official file written is an entry in `Integration/composition.json`**, with the text it expects and
   how often, so an upstream change stops the install instead of editing the wrong place.

## 1. `App/Sources/LilyDesign/**` — added

`Adapted/App/Sources` is copied there, file for file, 91 files at the checkpoint this kit was built from
(`docs/extraction-manifest.json` names each one, with the blob, length and SHA-256 it was extracted from).

The path is the design's own, so a file of the same name in the host — `Theme/Theme.swift`,
`Pages/PageScreen.swift`, `NowPlaying/PlayerBar.swift` — is never touched. The types inside are the design's
own too, prefixed at adaptation: `DesignTheme`, `DesignPageScreen`, `DesignNowPlayingScreen`,
`DesignPlayerBar`…

**The consequence, stated plainly:** the host's `Theme`, `PageScreen`, `PlayerBar`, `LibraryScreen`,
`MiniPlayer` and every other type the design also declares stay compiled, with their own code, and the
official screens that read them keep working exactly as they did. The design's screens are entries beside
them, reached at the composition points below.

## 2. `App/Sources/LilyDesign/LilyDesignBridge.swift` — added

`Integration/LilyHostAdapter/LilyDesignBridge.swift`, compiled with the target. It is one extension:
`AppModel.designTheme`, the design's colours read from the app's own settings, artwork and appearance. It
writes nothing and owns nothing.

## 3. The composition points — the whole list

`Integration/composition.json` is the machine-readable copy, and `scripts/install-lily-design.sh` applies it.
Each entry below is the complete text of the change in one official file.

| id | file | expected | the change |
|---|---|---|---|
| `root-design-theme` | `App/Sources/Shell/RootView.swift` | `.environment(\.theme, app.theme)`, once | the line `.environment(\.designTheme, app.designTheme)` is added after it |
| `root-now-playing` | `App/Sources/Shell/RootView.swift` | `NowPlayingScreen()`, once | becomes `DesignNowPlayingScreen()` |
| `root-pages` | `App/Sources/Shell/RootView.swift` | `PageScreen(route:`, twice | becomes `DesignPageScreen(route:` |
| `tab-pages` | `App/Sources/Shell/TabRoot.swift` | `PageScreen(route: route)`, once | becomes `DesignPageScreen(route: route)` |
| `tab-library` | `App/Sources/Shell/TabRoot.swift` | `LibraryScreen()`, once | becomes `DesignLibraryScreen()` |
| `tab-history` | `App/Sources/Shell/TabRoot.swift` | `HistoryScreen()`, once | becomes `DesignHistoryScreen()` |
| `tab-downloads` | `App/Sources/Shell/TabRoot.swift` | `DownloadsScreen()`, once | becomes `DesignDownloadsScreen()` |
| `tab-mini-player` | `App/Sources/Shell/TabRoot.swift` | `MiniPlayer(tab: tab, transition: transition)`, once | becomes `DesignMiniPlayer(tab: tab, transition: transition)` |

That is eight anchors, in two files, and nothing else. Why each is safe:

- **`\.theme` is left alone.** Every official screen keeps reading the app's own theme; the design's screens
  read `\.designTheme`, which is set once, in `RootView`.
- **The official presentation of Now Playing stays compiled.** `SheetContent` no longer presents it, and
  Settings still previews it, so the official screen is not made unreachable.
- **The host's newest routes stay official.** `TabRoot` handles `.downloads`, `.yourFiles`,
  `.releaseRadar`, `.replay`, `.folder` and `.localPlaylist` in its own cases above the `default:` the kit
  edits, so folders, imports, Your files, Replay and Release Radar keep their own screens and their own code.
- **`MiniPlayer` keeps declaring `shown(on:in:)` and `room`.** The design's `DesignMiniPlayer` declares both
  with the same meaning, because `TabRoot`'s `BarRoom` reads them for the page inset; the anchor is the
  presentation only, not those members.

## 4. What the design's screens read from the host

`AppModel` — `app.player`, `app.pageCache`, `app.settings`, `app.artwork`, `app.open(_:)`, `app.sheet`,
`app.rate(_:)`, `app.pinned` and the rest — plus `Route`, `Page`, `Section`, `Card`, `Track`,
`PlaylistPrivacy`, `ImagePipeline` and `ArtworkPalette` from `YTMCore`, and `PlayerController`, `Queue`,
`Settings`, `SleepTimer`, `Downloads` from the packages beside it.

That is the dependency this kit is honest about: the design's views are **not** a standalone library, and
`docs/architecture.md` says so, with what a port to the contracts would cost.

## 5. Nothing else

- **No `project.pbxproj` edit.** The host's target compiles `App/` as a `PBXFileSystemSynchronizedRootGroup`,
  so a file added under `App/Sources/LilyDesign` is compiled without the project being touched. An upstream
  that replaces that group with an explicit file list stops the installer with a diagnosis.
- **No `Package.swift` edit.** The design's views compile in the host target; the kit's Swift package is
  built and tested on its own, and is not linked into the app in 0.3.0.
- **No entitlements, bundle identifier, App Group or Keychain change.** The design reads no new capability.
- **No new resource.** SF Symbols, the design's own icon paths and its colour maths; no asset, string or font
  catalogue.
- **No file removed, and no directory removed.**

## What the first real build has to prove

The compiler, not this document, decides whether the design's views meet the host's current API. The run
records every error in `links.json`, and `docs/verification.md` says which stages ran and what they returned.
The list below is what a port would have to answer for, in this order:

| Area | What the host has that the design's base did not |
|---|---|
| `PageModel` | `yourReleases` replaces `releaseArtists`; `foundNone` and `radarRead` in `PageContent` |
| `Library` | `Replay*`, folders, `YourFilesScreen`, imports, `ReleaseRadarScreen` |
| lyrics | `LyricShare`, `LyricVideo`, `LyricExport`, `LyricsOptions` |
| player | `ChaptersPanel`, `NowPlayingTopBar`, `PhoneLyrics`, `SungText`, `LyricCard` |
| pages | `FastScroller`, `TrackSelection`, `PastEdges`, `StickyTitle`, `UploadButton` |
| `AppModel` | `AppModel+Folders/History/LocalLibrary/LyricActivity/Scrobbling/Uploads/Widget`, `Intents`, `Widget` |

Every one of them stays compiled and reachable, because none of them is replaced. What the design's own
screens do about them is a separate question, and `docs/feature-coverage.json` records it per capability —
never as one word "integrated".
