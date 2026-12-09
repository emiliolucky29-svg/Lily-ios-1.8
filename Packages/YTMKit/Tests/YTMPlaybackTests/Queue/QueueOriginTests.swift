import Testing
@testable import YTMCore
@testable import YTMPlayback

/// Where each entry came from, which the queue's screen shows as its own songs and, under their own heading,
/// AutoPlay's.
struct QueueOriginTests {
    private func queue(_ count: Int) -> Queue<Int> {
        var queue = Queue<Int>(seed: 42)
        queue.set(items: 0..<count, start: 0, shuffle: false)
        return queue
    }

    @Test func entriesKeepWhereTheyCameFrom() {
        var q = Queue<Int>(seed: 1)
        q.set(items: [0, 1, 2], start: 0, shuffle: false)
        q.playNext(5)
        q.insertRecommended(4, at: 2)
        q.appendExplicit([6])
        q.extend([7], origin: .autoplay)
        #expect(q.entries.map(\.origin) == [.context, .manual, .recommended, .context, .context, .manual, .autoplay])
    }

    @Test func aSongAddedToTheQueueGoesBeforeAutoPlays() {
        var q = queue(3)
        q.jump(to: 0)
        q.extend([7, 8], origin: .autoplay)
        q.appendExplicit([9])
        #expect(Array(q.items) == [0, 1, 2, 9, 7, 8])
    }

    @Test func clearingTheQueueKeepsAutoPlaysSongs() {
        var q = queue(4)
        q.jump(to: 1)
        q.appendExplicit([9])
        q.extend([7, 8], origin: .autoplay)
        let removed = q.clearExplicit()
        #expect(removed)
        #expect(Array(q.items) == [0, 1, 7, 8])
    }

    @Test func removingAutoPlaysSongsLeavesTheQueues() {
        var q = queue(3)
        q.appendExplicit([9])
        q.extend([7, 8], origin: .autoplay)
        let removed = q.removeAutoplay()
        #expect(removed)
        #expect(Array(q.items) == [0, 1, 2, 9])
        #expect(q.entries.allSatisfy { !$0.isAutoplay })
    }

    @Test func playingARecommendationNextMakesItTheQueues() {
        var q = queue(3)
        q.extend([7], origin: .autoplay)
        let moved = q.playNextMany([3])
        #expect(moved)
        #expect(Array(q.items) == [0, 7, 1, 2])
        #expect(q.entries[1].isExplicit, "chosen by the user, so it reads as the queue's own")
    }
}

@MainActor
struct QueueAutoplayTests {
    @Test func movesAQueuedSongWhereItsRowWasDropped() async throws {
        let rig = await started()
        rig.player.play(songs("a", "b", "c", "d"))
        await rig.settle()
        await rig.soundStarts()
        let moving = try #require(rig.player.queue.entries.first { $0.item.id == "c" })
        rig.player.moveQueue(entryID: moving.id, to: 1)
        #expect(rig.player.queue.items.map(\.id) == ["a", "c", "b", "d"])
        #expect(rig.player.current?.id == "a", "the song playing stays")
    }

    @Test func clearingTheQueueLeavesAutoPlayToCarryOn() async {
        let rig = await started()
        rig.music.set { $0.radios["a"] = songs("x", "y") }
        rig.player.play(songs("a"))
        await rig.settle()
        await rig.soundStarts()
        rig.player.addToQueue(songs("z"))
        #expect(rig.player.queue.items.map(\.id) == ["a", "z", "x", "y"], "the queue's own before AutoPlay's")
        rig.player.clearQueue()
        #expect(rig.player.queue.items.map(\.id) == ["a", "x", "y"])
        #expect(rig.player.current?.id == "a", "the song playing stays")
    }

    @Test func turningAutoPlayOffTakesItsSongsAndLeavesTheQueues() async {
        let rig = await started()
        rig.music.set { $0.radios["a"] = songs("x", "y") }
        rig.player.play(songs("a"))
        await rig.settle()
        await rig.soundStarts()
        rig.player.addToQueue(songs("z"))
        rig.player.toggleAutoplay()
        #expect(!rig.settings.value.autoplay)
        #expect(rig.player.queue.items.map(\.id) == ["a", "z"])
    }
}
