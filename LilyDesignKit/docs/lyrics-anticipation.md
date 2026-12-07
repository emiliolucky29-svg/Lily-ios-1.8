# The lyrics anticipation, and what the host has instead

Our lyrics are the part of the design that is least replaceable. This records, file by file, whether the
design's anticipation engine is the one in the build, and — where it is not — what the host has in its place
and why that is or is not the same thing.

Checked against official `36221093f07f0f1d97b1bba52baf3bfa2191c268`.

## What the host has, in its NowPlaying folder

`LyricsPanel.swift`, `LyricsOptions.swift`, `LyricsPassCheck.swift`, `SungText.swift`, `PhoneLyrics.swift`,
`LyricCard.swift`, `LyricShare.swift`, `LyricShareSheet.swift`, `LyricExport.swift`, `LyricVideo.swift`.

It has **no** `LyricsLayout.swift`, `LyricsPrediction.swift`, `LyricsPredictionState.swift`,
`LyricsSweep.swift`, `LyricsWordState.swift` or `LyricsStateReadout.swift`. The host's lyrics were rewritten
since the design's base: its panel now carries its own presentation, and the six files that make up our
engine do not exist there at all.

## So none of the engine is shared with the host

| Design file | In the host? | Where it goes |
|---|---|---|
| `LyricsPrediction.swift` | no | installed as `DesignLyricsPrediction`, `DesignLyricsPrediction.Word`, `.Timing`, `.Plan` |
| `LyricsPredictionState.swift` | no | installed as `DesignLyricsPredictionState` |
| `LyricsLayout.swift` | no | installed as `DesignLyricsLayout` |
| `LyricsSweep.swift` | no | installed as `DesignLyricsSweep` |
| `LyricsWordState.swift` | no | installed as `DesignLyricsWordState` |
| `LyricsStateReadout.swift` | no | installed as `DesignLyricsStateReadout` |
| `LyricsPanel.swift` | yes, rewritten | installed as `DesignLyricsPanel`, in the design's directory |
| `LyricsPassCheck.swift` | yes | installed as `DesignLyricsPassCheck` |

Nothing of the anticipation is dropped, and nothing of it is taken from the host. The rename is a rename: a
type called `DesignLyricsPrediction` holds exactly the bytes a type called `LyricsPrediction` held.

## What `LyricsPredictionState` is, and what it is not

It is 21 lines, and its whole job is to hold the arithmetic:

```swift
@Observable final class LyricsPredictionState {
    private(set) var model: LyricsPrediction
    init(_ lyrics: Lyrics) { model = Self.model(lyrics) }
    func replace(_ lyrics: Lyrics) { model = Self.model(lyrics) }
    private static func model(_ lyrics: Lyrics) -> LyricsPrediction { … }
}
```

It holds no playhead and no view state, deliberately: the schedule it proposes is a pure function of the
engine clock, so nothing accumulates between frames or between songs. The behaviour the lyrics have —
anticipation, cascade, staggered springs, progressive blur and opacity, the fill of each word, the sharpness
of the phrase just sung — is in `LyricsPrediction` (the arithmetic), `LyricsLayout` (the emphasis and the
geometry), `LyricsSweep` (the fill), `LyricsWordState` (one word's state), and `LyricsPanel` (the view that
drives them from the real clock). Those five are installed, unchanged but for their names.

`LyricsPredictionState` itself is installed too, since the host has no type of that name: it is
`DesignLyricsPredictionState`, and the panel that reads it is `DesignLyricsPanel`.

## How this was established

- The listing of `App/Sources/NowPlaying` at the pinned commit, which is where the absence is visible.
- The installer's own member check: a member a design file adds to a host type the host does not declare
  fails the install with its name, so a rename that had been missed would stop there rather than compile into
  a different behaviour.
- `scripts/lib/host_api_audit.py` against the real checkout, which reports every `app.` name the design calls
  that the host does not mention at all.

What is **not** established: that the lyrics animate identically on screen. That needs a simulator run with
a controlled clock and frame captures, and it has not been done. The arithmetic is the design's; whether the
same numbers reach the same pixels is what a run would show.
