import CoreGraphics
import Foundation
import Testing
@testable import LilyDesignContracts

// The contracts are pure values, so these run anywhere: they hold the timing and identity rules the views rely on.

struct LyricsDocumentTests {
    /// A fixture of the awkward cases: an instrumental gap, two lines starting at the same second, a wrapped line
    /// with three words, a word whose end runs past the next one's start, and a last line with no end.
    static let document = LyricsDocument(lines: [
        .init(text: "First line", start: 0.5, words: [.init(text: "First ", start: 0.5, end: 0.9), .init(text: "line", start: 0.9, end: 1.4)]),
        .init(text: "Same second", start: 2.0),
        .init(text: "Also same second", start: 2.0),
        .init(text: "A longer line that wraps", start: 4.0, words: [
            .init(text: "A ", start: 4.0, end: 4.2), .init(text: "longer ", start: 4.2, end: 4.6), .init(text: "line", start: 4.6, end: 5.0),
        ]),
        .init(text: "Last line", start: 6.0),
    ], isSynced: true)

    @Test func theLinePlayingIsTheLastOneToHaveStarted() {
        #expect(Self.document.lineIndex(at: 0.4) == nil)
        #expect(Self.document.lineIndex(at: 0.5) == 0)
        #expect(Self.document.lineIndex(at: 1.9) == 0)
        // Two lines at the same second: the later of them is the one playing, as the app's own search finds.
        #expect(Self.document.lineIndex(at: 2.0) == 2)
        #expect(Self.document.lineIndex(at: 5.9) == 3)
        #expect(Self.document.lineIndex(at: 60) == 4)
    }

    @Test func aWordIsFoundWithinItsOwnLine() {
        #expect(Self.document.wordIndex(in: 0, at: 0.4) == nil)
        #expect(Self.document.wordIndex(in: 0, at: 0.5) == 0)
        #expect(Self.document.wordIndex(in: 0, at: 0.95) == 1)
        // A line with no word timings has none to find, and an index outside the document is nil rather than a crash.
        #expect(Self.document.wordIndex(in: 1, at: 2.5) == nil)
        #expect(Self.document.wordIndex(in: 99, at: 2.5) == nil)
    }

    @Test func unsyncedLyricsHaveNoLineAtAnyTime() {
        let plain = LyricsDocument(lines: [.init(text: "One", start: 0), .init(text: "Two", start: 0)], isSynced: false)
        #expect(plain.lineIndex(at: 10) == nil)
        #expect(!plain.isWordSynced)
    }

    @Test func theOptionalTracksAreReportedAsTheHostHasThem() {
        #expect(Self.document.isWordSynced)
        #expect(!Self.document.hasTranslations)
        #expect(!Self.document.isRomanised)
        var translated = Self.document
        translated.lines[0].translation = "Première ligne"
        #expect(translated.hasTranslations)
    }

    @Test func availabilityCarriesTheHostsOwnMessage() {
        #expect(LyricsSnapshot(availability: .idle).message == "Play something to see its lyrics.")
        #expect(LyricsSnapshot(availability: .unavailable).message == "Lyrics aren't available for this song.")
        #expect(LyricsSnapshot(availability: .failed("Couldn't load lyrics: You're offline.")).message
            == "Couldn't load lyrics: You're offline.")
        #expect(LyricsSnapshot(availability: .loading).message == nil)
        #expect(LyricsSnapshot(availability: .loaded(Self.document)).message == nil)
    }
}

struct QueueSnapshotTests {
    /// The same song three times, which is the case a list of song IDs would lose.
    static let repeated = DesignTrack(id: "same", title: "Same song", artists: [DesignArtist(id: "a", name: "A")])

    static func queue() -> QueueSnapshot {
        QueueSnapshot(entries: [
            .init(id: 0, track: DesignTrack(id: "a", title: "A"), origin: .context),
            .init(id: 1, track: repeated, origin: .manual),
            .init(id: 2, track: DesignTrack(id: "b", title: "B"), origin: .manual),
            .init(id: 3, track: repeated, origin: .context),
            .init(id: 4, track: DesignTrack(id: "c", title: "C"), origin: .autoplay),
            .init(id: 5, track: DesignTrack(id: "d", title: "D"), origin: .autoplay),
        ], currentIndex: 1, revision: 7)
    }

    @Test func thePanelSplitsWhereAutoplayBegins() {
        let sections = Self.queue().sections
        #expect(sections.base == 2)
        #expect(sections.waiting.map(\.id) == [2, 3])
        #expect(sections.autoplay.map(\.id) == [4, 5])
    }

    @Test func anEntryIsFoundByItsOwnIdentityNotItsSongs() {
        let queue = Self.queue()
        // The two entries holding the same song are told apart.
        #expect(queue.offset(of: 1) == 1)
        #expect(queue.offset(of: 3) == 3)
        #expect(queue.offset(of: 99) == nil)
    }

    @Test func anEmptyOrUnstartedQueueHasNoSections() {
        #expect(QueueSnapshot().sections.waiting.isEmpty)
        #expect(QueueSnapshot(entries: [.init(id: 0, track: Self.repeated, origin: .context)]).sections.base == 0)
    }

    @Test func theLastSongLeavesNoWaitingEntries() {
        let queue = QueueSnapshot(entries: [
            .init(id: 0, track: DesignTrack(id: "a", title: "A"), origin: .context),
            .init(id: 1, track: DesignTrack(id: "b", title: "B"), origin: .autoplay),
        ], currentIndex: 0)
        #expect(queue.sections.waiting.isEmpty)
        #expect(queue.sections.autoplay.map(\.id) == [1])
    }
}

struct ColourTests {
    @Test func whiteTextReadsOnEveryAccentThePaletteReturns() {
        // Every accent the design draws with is put through the readable range, which is what keeps 4.5:1 against
        // white. A colour already in the range is left alone.
        for hex in [0x2f5cff, 0xffff00, 0xffffff, 0x000000, 0x808080, 0xff0033] as [UInt32] {
            let colour = RGB(hex: hex)
            let read = ArtworkPalette.readable(colour, look: .black)
            let luminance = ArtworkPalette.luminance(read)
            #expect(luminance >= 0.175 - 0.001, "luminance \(luminance) for \(hex)")
            #expect(luminance <= 0.3 + 0.001, "luminance \(luminance) for \(hex)")
        }
    }

    @Test func aGreyishAccentHasNoVividTakeAndASaturatedOneDoes() {
        #expect(ArtworkPalette.vivid(RGB(r: 0.5, g: 0.5, b: 0.5)) == nil)
        let vivid = ArtworkPalette.vivid(RGB(hex: 0x2f5cff))
        #expect(vivid != nil)
        let (_, saturation, _) = ArtworkPalette.hsl(vivid ?? .white)
        #expect(saturation >= 0.5)
    }

    @Test func mixingWeightsTowardsTheFirstColour() {
        #expect(RGB.white.mixed(with: .black, weight: 1) == .white)
        #expect(RGB.white.mixed(with: .black, weight: 0) == .black)
        #expect(RGB.white.mixed(with: .black, weight: 0.5) == RGB(r: 0.5, g: 0.5, b: 0.5))
    }
}

struct SnapshotTests {
    @Test func aStoppedPlayerHasNoSong() {
        #expect(PlaybackSnapshot().isStopped)
        #expect(!PlaybackSnapshot(track: DesignTrack(id: "a", title: "A")).isStopped)
    }

    @Test func artworkWithNothingInItSaysSo() {
        #expect(ArtworkSnapshot().isEmpty)
        #expect(!ArtworkSnapshot(vivid: RGB(hex: 0x2f5cff)).isEmpty)
    }

    @Test func aCardOpensItsOwnPageAndASongCardDoesNot() {
        #expect(DesignCard(kind: .album, id: "x", title: "X").route == .album("x"))
        #expect(DesignCard(kind: .artist, id: "y", title: "Y").route == .artist("y"))
        #expect(DesignCard(kind: .song, id: "z", title: "Z").route == nil)
    }
}
