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

`Integration/LilyHostAdapter/LilyDesignBridge.swift`, compiled with the target. It holds three things and
writes nothing: `AppModel.designTheme`, the design's colours read from the app's own settings, artwork and
appearance; `Route.listsAlbums`, the one member the design's own `PageModel` declared that the host never
had; and `DesignHostEntries`, a small view that gives official screens a way in from the design's Library
lead (see §6).

## 3. The composition points — the whole list

`Integration/composition.json` is the machine-readable copy, and `scripts/install-lily-design.sh` applies it.
Each entry below is the complete text of the change in one official file.

| id | file | expected | the change |
|---|---|---|---|
| `root-design-theme` | `App/Sources/Shell/RootView.swift` | `.environment(\.theme, app.theme)`, once | the line `.environment(\.designTheme, app.designTheme)` is added after it |
| `root-now-playing` | `App/Sources/Shell/RootView.swift` | `NowPlayingScreen()`, once | becomes `DesignNowPlayingScreen()` |
| `root-pages` | `App/Sources/Shell/RootView.swift` | `PageScreen(route:`, twice | becomes `DesignPageScreen(route:` |
| `root-library` | `App/Sources/Shell/RootView.swift` | `LibraryScreen()`, once | becomes `DesignLibraryScreen()` |
| `root-history` | `App/Sources/Shell/RootView.swift` | `HistoryScreen()`, once | becomes `DesignHistoryScreen()` |
| `tab-pages` | `App/Sources/Shell/TabRoot.swift` | `PageScreen(route: route)`, once | becomes `DesignPageScreen(route: route)` |
| `tab-downloads` | `App/Sources/Shell/TabRoot.swift` | `DownloadsScreen()`, once | becomes `DesignDownloadsScreen()` |
| `tab-mini-player` | `App/Sources/Shell/TabRoot.swift` | `MiniPlayer(tab: tab, transition: transition)`, once | becomes `DesignMiniPlayer(tab: tab, transition: transition)` |

That is eight anchors, in two files, and nothing else. Why each is safe:

- **`\.theme` is left alone.** Every official screen keeps reading the app's own theme; the design's screens
  read `\.designTheme`, which is set once, in `RootView`.
- **The official presentation of Now Playing stays compiled.** `SheetContent` no longer presents it, and
  Settings still previews it, so the official screen is not made unreachable.
- **`MiniPlayer` keeps declaring `shown(on:in:)` and `room`.** The design's `DesignMiniPlayer` declares both
  with the same meaning, because `TabRoot`'s `BarRoom` reads them for the page inset; the anchor is the
  presentation only, not those members.

## 4. Why a new official route keeps its official screen

The one anchor that could take a screen away is `tab-pages`: it rewrites the *fallback* of `TabRoot`'s
`navigationDestination`, which the host writes as a `switch` with a case per route it has a screen for and a
`default:` that builds a `PageScreen`. Today the cases above it are `.downloads`, `.yourFiles`,
`.releaseRadar`, `.replay`, `.folder(id)` and `.localPlaylist(id)`, and each keeps its own screen.

An official version that adds a route with its own case keeps that case, because the case sits above the
`default:` this kit edits and the installer counts the fallback's text exactly once. A version that adds a
route with no case of its own falls to the same fallback the official app used, so the design's page draws
it — which is what the official build would have done. The one thing that would be wrong is a new route that
belongs to the design's screens and is added *without* a case: that is what
`Sources/LilyDesign/Resources/feature-coverage.json` is reviewed for on each update, and what
`docs/update-guide.md` says to look at first.

The other seven anchors name a type the design owns (`DesignNowPlayingScreen`, `DesignLibraryScreen`, …) or
add one line beside another. None of them can absorb a route.

## 5. What the design's screens read from the host

`AppModel` — `app.player`, `app.pageCache`, `app.settings`, `app.artwork`, `app.open(_:)`, `app.sheet`,
`app.rate(_:)`, `app.pinned` and the rest — plus `Route`, `Page`, `Section`, `Card`, `Track`,
`PlaylistPrivacy`, `ImagePipeline` and `ArtworkPalette` from `YTMCore`, and `PlayerController`, `Queue`,
`Settings`, `SleepTimer`, `Downloads` from the packages beside it.

That is the dependency this kit is honest about: the design's views are **not** a standalone library, and
`docs/architecture.md` says so, with what a port to the contracts would cost.

## 6. How the official capabilities are reached

`Integration/profiles.json` applies seven counted edits to the design's adapted files on the way into the
host. Five of them exist because the host's API moved under the design (`nowPlayingPicker` →
`nowPlayingSheet`, the sheet's body, `app.theme` → `app.designTheme`, the audio-diagnostics condition). The
other two are the connections, and both are one line of text:

- a row in the design's own player menu that calls the host's `shareLyrics(_:run:)`, and the host's own
  `.sheet(item: app.lyricShare)` presentation added to the design's screen, which is what makes the official
  lyric card and lyric video reachable from our player;
- `DesignHostEntries()` added after the design's two cards in Library's lead. It is the adapter's view, and
  everything it draws is the host's: a row per folder onto `.folder(id)`, three rows onto `.replay`,
  `.yourFiles` and `.releaseRadar`, and the host's own `ImportPlaylistButton`. Replay carries the host's
  history import; the button carries the file and Spotify imports.

Nothing of the design's own views is edited to reach any of it, and nothing is reimplemented.

## 7. Nothing else

- **No `project.pbxproj` edit.** The host's target compiles `App/` as a `PBXFileSystemSynchronizedRootGroup`,
  so a file added under `App/Sources/LilyDesign` is compiled without the project being touched. An upstream
  that replaces that group with an explicit file list stops the installer with a diagnosis.
- **No `Package.swift` edit.** The design's views compile in the host target; the kit's Swift package is
  built and tested on its own, and is not linked into the app in 0.3.0.
- **No entitlements, bundle identifier, App Group or Keychain change.** The design reads no new capability.
- **No new resource.** SF Symbols, the design's own icon paths and its colour maths; no asset, string or font
  catalogue.
- **No file removed, and no directory removed.**

## What the compiler has said, and what is still open

The compiler, not this document, decides whether the design's views meet the host's current API. It has now
read all of them: the second real build (run 47951286907) named two lines, both in the adaptation's own
output — the `nonisolated` left behind by the theme removal — and nothing in a design view. That is fixed;
the run carrying the fix has not finished. The table below is what the port had to answer for, in this
order, and what became of each.

| Area | What the host has that the design's base did not | What happened to it |
|---|---|---|
| `PageModel` | `yourReleases` replaces `releaseArtists`; `foundNone` and `radarRead` in `PageContent` | the host's model is the one in the build; the design's views read it |
| `Library` | `Replay*`, folders, `YourFilesScreen`, imports, `ReleaseRadarScreen` | wired: rows in the adapter's `DesignHostEntries`, each onto the host's own screen |
| lyrics | `LyricShare`, `LyricVideo`, `LyricExport`, `LyricsOptions` | `LyricShare` (card and video) wired through the host's `shareLyrics`; `LyricsOptions` remains the host's own panel's |
| player | `ChaptersPanel`, `NowPlayingTopBar`, `PhoneLyrics`, `SungText`, `LyricCard` | not wired: chapters are what the host's lyrics panel draws for an episode, and the top bar is deliberately the design's own |
| pages | `FastScroller`, `TrackSelection`, `PastEdges`, `StickyTitle`, `UploadButton` | untouched and unreachable from the design's pages; the design has its own page layer |
| `AppModel` | `AppModel+Folders/History/LocalLibrary/LyricActivity/Scrobbling/Uploads/Widget`, `Intents`, `Widget` | untouched; the design's views call the same `AppModel` |

Every one of them stays compiled and reachable, because none of them is replaced. What the design's own
screens do about them is a separate question, and `docs/feature-coverage.json` records it per capability —
never as one word "integrated".

