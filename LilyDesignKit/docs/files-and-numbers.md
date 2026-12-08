# The files, and why the numbers differ

"Over 400 files" was my own rough count of everything under `App/` and `Packages/` in this repository, given before I
had looked at the git history. It was not a count of the design, and it was wrong as an answer to "what does the design
need". These are the real numbers, all from `git`.

## The checkpoint commit

`0d9bbf8` changed **268 files**: 32,631 insertions, 2,147 deletions. That is the whole of the work sitting uncommitted
in the working tree — our design *and* everything else we had done to the app — not the design alone.

| Where | Files | What it is | In the kit? |
|---|---|---|---|
| `App/Sources/Theme` | 5 | colours, icons, metrics, the SVG path reader | **yes**, all 5 |
| `App/Sources/Components` | 17 | shared views: artwork, sliders, buttons, cards, rows, skeletons | **yes**, all 17 |
| `App/Sources/NowPlaying` | 34 | the player, its lyrics, artwork, backdrop, queue, panels | **yes**, all 34 |
| `App/Sources/Pages` | 30 | album, EP, playlist, artist pages and the shared page machinery | **yes**, all 30 |
| `App/Sources/Library` | 5 | Library, History, Downloads, the track collection, the picker | **yes**, all 5 |
| **the design** | **91 Swift files** | | **91** |
| `App/Sources/Settings` | — | Settings, the audio diagnostics, the spatial lab | no: the host's, and not visual |
| `App/Sources/Search` | — | Search | no: the design's pages reach it, it is not redesigned |
| `App/Sources/Shell` | — | RootView, TabRoot, toasts, the account button | one line only: the composition point |
| `App/Sources` (root) | — | AppModel and its extensions, LilyApp | no: the app's own state |
| `App/Resources`, `App/Info.plist`, `App/Lily.entitlements` | — | asset catalogue, icon, localisations, SADIE audio | no: the host's resources |
| `Packages/YTMKit` | — | the engine: streams, decode, audio, Automix, spatial, lyrics, downloads | no: the host's engine, and the biggest single share of the 268 |
| `scripts/`, `docs/`, `Tests` | — | build scripts, audits, the package's tests | no |

So: **268 files changed in the app, 91 of which are the design.** The rest is the app's own work, and copying it into
a design kit would turn the kit into a fork of the whole application — the opposite of what was asked.

## Of the 91

The installer sorts each one against the official version it is going into, and since 0.3.0 it sorts them
three ways instead of two:

- **installed** — 89 of the 91, each added under `App/Sources/LilyDesign/<the same folder>/Design<its name>`,
  with the design's own type names (`DesignNowPlayingScreen`, `DesignPlayerBar`, `DesignAlbumDetailView`…).
  Nothing official sits at those paths, so nothing official is replaced;
- **left to the host** — 2: `Pages/PageModel.swift`, because the host builds one per screen and the design's
  views read it, and `Components/ScaledFont.swift`, because it declares no type of its own and the host's copy
  declares the same two `View` methods. `Integration/exclusions.json` gives the reason for each;
- **added by the adapter** — 1: `Integration/LilyHostAdapter/LilyDesignBridge.swift`, installs as
  `App/Sources/LilyDesign/LilyDesignBridge.swift`.

So an install adds 90 files (89 of the design's and 1 adapter) and edits 2 official files at 8 counted anchors,
and replaces none. `docs/file-inventory.json` follows all 91 from the checkpoint to where each ends up — its blob,
its source SHA-256, its adapted SHA-256, its install path and its state — and the workflow writes it on every run.

## Resources

The design needs **none of its own**. It draws with SF Symbols, its own Material icon paths (in `Theme/Icons.swift`,
already among the 91) and colour maths. Artwork comes through the host's image pipeline and moving covers through the
host's own provider, so there is no asset catalogue, no string catalogue and no font to carry.

## Dependencies

| Kind | Count |
|---|---|
| third-party Swift packages | 0 |
| Apple frameworks | SwiftUI, CoreGraphics, CoreImage, Foundation, Observation |
| host types read by the adapter | `AppModel`, `PlayerController`, `Queue`, `Lyrics`, `Settings`, `Page`, `PageHeader`, `PageModel`, `Route`, `Card`, `Track`, `Downloads`, `ImagePipeline` |

## The custom app is untouched

The checkpoint is a commit, and nothing since has edited `App/` or `Packages/`: `git status` on this repository shows
only `LilyDesignKit/` as new. The design is read from the commit with `git show`, never from a moved working tree.
