import Foundation
import Testing
@testable import YTMCore
@testable import YTMPlayback

@MainActor
struct LyricsTests {
    /// Word timing with translations, as a downloaded song keeps it.
    private let wordSynced = Lyrics(
        lines: ["Hello", "World"],
        starts: [0, 3],
        words: [
            [Lyrics.Word(text: "Hel", start: 0, end: 0.4), Lyrics.Word(text: "lo ", start: 0.4, end: 0.9)],
            [Lyrics.Word(text: "World", start: 3, end: 3.6)],
        ],
        translations: ["Hola", "Mundo"],
        source: "Test"
    )

    @Test func wordsAreKeptBesideTheirSongAndReadBack() async {
        let files = DownloadedLyrics(directory: temporaryFolder())
        let before = await files.lyrics(for: "a")
        #expect(before == nil, "nothing kept yet")

        await files.save(wordSynced, for: "a")
        let after = await files.lyrics(for: "a")
        #expect(after == wordSynced, "the timing, the words and the translations, as they were")
        let kept = await files.kept()
        #expect(kept == ["a"])

        await files.remove(["a"])
        let gone = await files.lyrics(for: "a")
        #expect(gone == nil)
    }

    @Test func onlySongsStillDownloadedKeepTheirWords() async {
        let files = DownloadedLyrics(directory: temporaryFolder())
        await files.save(wordSynced, for: "a")
        await files.save(wordSynced, for: "b")

        // What a launch does with the songs the index still holds.
        await files.removeAll(except: ["a"])
        let (a, b) = (await files.lyrics(for: "a"), await files.lyrics(for: "b"))
        #expect(a == wordSynced)
        #expect(b == nil, "b is no longer downloaded")
    }

    @Test func aDownloadedSongHasItsWordsFetchedOnce() async {
        let rig = Rig()
        rig.music.set { $0.lyrics = ["a": wordSynced] }
        let downloads = rig.player.downloads
        downloads.index.singles = [song("a")]
        downloads.index.songs = ["a": downloaded(song("a"))]
        downloads.follow(online: true, metered: false)
        downloads.release()

        // Both a download finishing and the launch's backfill ask; only one fetch is made.
        downloads.wantLyrics([song("a")])
        downloads.backfillLyrics()
        let files = DownloadedLyrics(store: rig.store)
        let kept = await wait { await files.lyrics(for: "a") != nil }
        #expect(kept, "kept beside the song")
        #expect(rig.music.calls.filter { $0 == "lyrics a" }.count == 1, "asked for once, not once a pass")
    }

    @Test func aSongWithoutLyricsIsMarkedSoTheNextLaunchDoesNotAskAgain() async {
        let rig = Rig()
        let downloads = rig.player.downloads
        downloads.index.singles = [song("a")]
        downloads.index.songs = ["a": downloaded(song("a"))]
        downloads.follow(online: true, metered: false)
        downloads.release()

        downloads.wantLyrics([song("a")])
        let files = DownloadedLyrics(store: rig.store)
        let noted = await wait { await files.asked().contains("a") }
        #expect(noted, "noted as asked, so a launch doesn't spend a request on it again")
        let kept = await files.kept()
        #expect(kept.isEmpty, "nothing was written for a song that has none")
        let asked = await files.asked()
        #expect(downloads.lyricsToBackfill(asked: asked).isEmpty, "so the next launch has nothing to ask")
    }

    @Test func onlySongsNotAskedAboutAreFetchedAtTheNextLaunch() async {
        let rig = Rig()
        let downloads = rig.player.downloads
        downloads.index.singles = [song("a"), song("b")]
        downloads.index.songs = ["a": downloaded(song("a")), "b": downloaded(song("b"))]
        let files = DownloadedLyrics(store: rig.store)

        let fresh = downloads.lyricsToBackfill(asked: [])
        #expect(Set(fresh.map(\.id)) == ["a", "b"], "nothing asked about yet")

        await files.save(wordSynced, for: "a")
        await files.markNoLyrics(for: "b")
        let asked = await files.asked()
        #expect(downloads.lyricsToBackfill(asked: asked).isEmpty, "one has words, the other has none: neither is asked again")
        let none = await files.lyrics(for: "b")
        #expect(none == nil, "a song with none shows none, marked or not")
    }

    @Test func removingADownloadTakesItsWords() async {
        let rig = Rig()
        let downloads = rig.player.downloads
        downloads.index.singles = [song("a"), song("b")]
        downloads.index.songs = ["a": downloaded(song("a")), "b": downloaded(song("b"))]
        downloads.follow(online: true, metered: false)
        let files = DownloadedLyrics(store: rig.store)
        await files.save(wordSynced, for: "a")
        await files.save(wordSynced, for: "b")

        downloads.remove(song("a"))
        let gone = await wait { await files.lyrics(for: "a") == nil }
        #expect(gone, "the words go with the song")
        let keptB = await files.lyrics(for: "b")
        #expect(keptB == wordSynced, "the song still downloaded keeps its")
    }

    @Test func removingEveryDownloadTakesEveryWord() async {
        let rig = Rig()
        let downloads = rig.player.downloads
        downloads.index.singles = [song("a"), song("b")]
        downloads.index.songs = ["a": downloaded(song("a")), "b": downloaded(song("b"))]
        downloads.follow(online: true, metered: false)
        let files = DownloadedLyrics(store: rig.store)
        await files.save(wordSynced, for: "a")
        await files.save(wordSynced, for: "b")

        downloads.removeAll()
        let gone = await wait { await files.kept().isEmpty }
        #expect(gone)
    }

    @Test func aDownloadedSongReadsItsWordsWithNoConnection() async {
        let rig = Rig()
        let files = DownloadedLyrics(store: rig.store)
        await files.save(wordSynced, for: "a")
        // As in airplane mode: nothing to be had from YouTube or the sites.
        rig.music.set { $0.lyricsFail = true }
        let downloads = rig.player.downloads
        downloads.index.singles = [song("a")]
        downloads.index.songs = ["a": downloaded(song("a"))]

        rig.player.showsLyrics = true
        rig.player.play(songs("a"))
        let shown = await shownLyrics(rig.player)
        #expect(shown == .loaded(wordSynced), "kept, word by word, with its timing")
        #expect(!rig.music.calls.contains("lyrics a"), "the network isn't asked at all")
    }

    // MARK: Helpers

    private func downloaded(_ track: Track) -> DownloadedSong {
        DownloadedSong(track: track, stream: FakeMusic.stream(track.id), added: .now)
    }

    private func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "lyrics-\(UUID().uuidString)")
    }

    /// Waits for `condition`, as the words are fetched and deleted in the background.
    private func wait(_ condition: () async -> Bool) async -> Bool {
        for attempt in 0..<300 {
            if await condition() { return true }
            await settle(attempt)
        }
        return await condition()
    }

    /// Waits for the playing song's lyrics to settle, which for a downloaded song is off the phone.
    private func shownLyrics(_ player: PlayerController) async -> LyricsState {
        for attempt in 0..<300 {
            switch player.lyrics {
            case .loaded, .failed, .unavailable: return player.lyrics
            case .idle, .loading: await settle(attempt)
            }
        }
        return player.lyrics
    }

    /// Yields, and now and then waits a moment, so file work on another thread finishes.
    private func settle(_ attempt: Int) async {
        if attempt.isMultiple(of: 20) { try? await Task.sleep(for: .milliseconds(2)) }
        await Task.yield()
    }
}
