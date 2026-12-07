import SwiftUI
import YTMCore

/// The word timing of one set of lyrics, shared with the panel. It holds no playhead and no view state: the schedule
/// it proposes is a pure function of the engine clock, so nothing accumulates between frames or between songs.
@Observable final class LyricsPredictionState {
    private(set) var model: LyricsPrediction

    init(_ lyrics: Lyrics) {
        model = Self.model(lyrics)
    }

    func replace(_ lyrics: Lyrics) {
        model = Self.model(lyrics)
    }

    private static func model(_ lyrics: Lyrics) -> LyricsPrediction {
        LyricsPrediction(lines: lyrics.lines, starts: lyrics.starts,
            words: lyrics.isWordSynced ? lyrics.words.map { $0.map { .init(text: $0.text, start: $0.start, end: $0.end) } } : [])
    }
}
