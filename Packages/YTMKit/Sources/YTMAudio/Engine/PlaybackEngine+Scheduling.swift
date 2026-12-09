import AVFoundation
import os

extension PlaybackEngine {
    func fill() {
        prepareBlend()
        while aheadFrames < frames(Self.aheadSeconds), let (buffer, entry) = nextBuffer() {
            schedule(buffer, entry)
        }
        if scheduled.isEmpty {
            drained()
        }
        updateBuffering()
    }

    private func frames(_ seconds: Double) -> Int {
        Int(seconds * (producing?.sampleRate ?? 48_000))
    }

    private func nextBuffer() -> (AVAudioPCMBuffer, Scheduled)? {
        while let track = producing, track.decoder != nil {
            if let fade {
                return mixedBuffer(track, under: fade)
            }
            planFade()
            var limit = frames(Self.bufferSeconds)
            if let plan, plan.from === track {
                let left = plan.start - track.position
                guard left > 0 else {
                    beginFade(plan)
                    continue
                }
                limit = min(limit, Int(left))
            }
            if let made = decodedBuffer(track, frames: limit) {
                return made
            }
            guard track.finished, followOn() else { return nil }
        }
        return nil
    }

    // MARK: One item's sound, as heard

    /// What an item gave when asked for its next frames.
    private enum Supplied {
        case frames(Int)
        case waiting
        case ended

        var isEnded: Bool { if case .ended = self { true } else { false } }
        var isWaiting: Bool { if case .waiting = self { true } else { false } }

        /// The frames it can give: everything the buffer holds, or none, for an item that has ended.
        var count: Int { if case .frames(let count) = self { count } else { .max } }
    }

    /// The item's next frames, at most `limit`, at `tempo` source frames for each frame played. A plain item gives
    /// its decoder's; one whose tempo a blend moved gives its stretch's, fed from its decoder as it asks.
    private func produce(_ track: Track, limit: Int, tempo: Double) -> Supplied {
        guard limit > 0 else { return .waiting }
        guard let stretch = track.stretch else {
            switch track.supply() {
            case .frames(let count): return .frames(count)
            case .waiting: return .waiting
            case .ended: return .ended
            }
        }
        if track.finished { stretch.finish() }
        feeding: while stretch.wanted(limit, rate: tempo) > 0 {
            switch track.supply() {
            case .waiting:
                // What it holds is enough to fill the buffer it was asked for, though not all of it.
                if stretch.available >= limit { break feeding }
                return .waiting
            case .ended:
                stretch.finish()
                break feeding
            case .frames(let count):
                guard let channels = track.channels else { return .waiting }
                stretch.push(channels, count: count)
                track.decoder?.consume(count)
            }
        }
        let made = stretch.fill(limit, rate: tempo)
        guard made > 0 else { return stretch.exhausted ? .ended : .waiting }
        return .frames(made)
    }

    /// The frames its sound is in, wherever they are held until `consume`.
    private func channels(_ track: Track) -> Crossfade.Channels? {
        track.stretch.map(\.channels) ?? track.channels
    }

    private func consume(_ track: Track, _ count: Int) {
        if let stretch = track.stretch {
            stretch.consume(count)
        } else {
            track.decoder?.consume(count)
        }
    }

    private func decodedBuffer(_ track: Track, frames limit: Int) -> (AVAudioPCMBuffer, Scheduled)? {
        if track.stretch != nil {
            return stretchedBuffer(track, frames: limit)
        }
        guard case .frames = track.supply(), let (buffer, out) = Self.buffer(track, frames: limit) else { return nil }
        let first = track.position
        let gain = gainRamp(track, frames: limit)
        var filled = 0
        while filled < limit, case .frames(let count) = track.supply(), let channels = track.channels {
            let taken = min(count, limit - filled)
            Crossfade.copy(channels, gain: gain, count: taken, into: out, at: filled)
            track.decoder?.consume(taken)
            filled += taken
        }
        track.gain = gain.at(filled)
        guard filled > 0 else { return nil }
        buffer.frameLength = AVAudioFrameCount(filled)
        return (buffer, Scheduled(track: track, first: first, frames: filled))
    }

    /// The item once a blend has moved its tempo: its sound at its own tempo again, through the same stretch, so
    /// its position never steps when the blend ends.
    private func stretchedBuffer(_ track: Track, frames limit: Int) -> (AVAudioPCMBuffer, Scheduled)? {
        guard case .frames(let available) = produce(track, limit: limit, tempo: 1), let channels = channels(track)
        else { return nil }
        let count = min(available, limit)
        guard count > 0, let (buffer, out) = Self.buffer(track, frames: count) else { return nil }
        let first = track.position
        let gain = gainRamp(track, frames: count)
        Crossfade.copy(channels, gain: gain, count: count, into: out, at: 0)
        track.gain = gain.at(count)
        consume(track, count)
        buffer.frameLength = AVAudioFrameCount(count)
        return (buffer, Scheduled(track: track, first: first, frames: count))
    }

    /// Counts as the incoming item's buffer: the switch is heard as the fade starts.
    private func mixedBuffer(_ track: Track, under fade: Fade) -> (AVAudioPCMBuffer, Scheduled)? {
        let count = min(frames(Self.bufferSeconds), Int(fade.remaining))
        guard count > 0, let (buffer, out) = Self.buffer(track, frames: count) else { return nil }
        let first = track.position
        let gains = (incoming: gainRamp(track, frames: count), outgoing: gainRamp(fade.from, frames: count))
        var filled = 0
        while filled < count {
            let position = fade.mixed + Int64(filled)
            let outgoing = produce(fade.from, limit: count - filled, tempo: 1)
            if outgoing.isWaiting { break }
            var taken = min(outgoing.count, count - filled)
            let incoming = produce(track, limit: taken, tempo: fade.rate(atFrame: position))
            if incoming.isWaiting { break }
            taken = min(taken, incoming.count)
            guard taken > 0 else { break }
            Crossfade.mix(
                incoming: incoming.isEnded ? nil : channels(track).map { ($0, gains.incoming) },
                outgoing: outgoing.isEnded ? nil : channels(fade.from).map { ($0, gains.outgoing) },
                count: taken,
                at: position,
                of: fade.length,
                trade: fade.trade,
                lean: fade.lean,
                into: out,
                offset: filled
            )
            if !incoming.isEnded { consume(track, taken) }
            if !outgoing.isEnded { consume(fade.from, taken) }
            filled += taken
        }
        track.gain = gains.incoming.at(filled)
        fade.from.gain = gains.outgoing.at(filled)
        let tempo = fade.tempo(over: filled)
        self.fade?.mixed += Int64(filled)
        if let fade = self.fade, fade.remaining <= 0 {
            self.fade = nil
        }
        guard filled > 0 else { return nil }
        buffer.frameLength = AVAudioFrameCount(filled)
        return (buffer, Scheduled(track: track, first: first, frames: filled, tempo: tempo))
    }

    /// The most a quiet track is turned up, +3 dB, as its peaks are unknown and quiet tracks are often the
    /// dynamic ones; the sound unit's limiter catches the rest.
    static let maxBoost: Float = 1.412_537_5

    /// The gain played for a track whose loudness correction is `gain`. The cap comes after the level, so Quiet
    /// turns up as far as Normal does.
    static func normalised(_ gain: Float, by level: Float?) -> Float {
        level.map { min(gain * $0, maxBoost) } ?? 1
    }

    /// Ramps from where the last buffer ended, so a change of normalisation reaches the item playing without a click.
    private func gainRamp(_ track: Track, frames: Int) -> Crossfade.Ramp {
        let gain = Self.normalised(track.loudnessGain, by: normalise)
        return Crossfade.Ramp(from: track.gain ?? gain, to: gain, length: frames)
    }

    private static func frames(in supply: PacketDecoder.Supply) -> Int {
        if case .frames(let count) = supply { count } else { .max }
    }

    private static func buffer(_ track: Track, frames: Int) -> (AVAudioPCMBuffer, UnsafePointer<UnsafeMutablePointer<Float>>)? {
        guard frames > 0, let format = track.bufferFormat,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData else { return nil }
        return (buffer, UnsafePointer(out))
    }

    /// The end a blend will need, asked for as soon as one is in sight: fetched early, it is analysed as deeply on a
    /// song still streaming as on one on disk, so both blends are drawn from the same music.
    private func prepareBlend() {
        guard nextTransition == .automix, next != nil, let track = producing else { return }
        track.prefetchTail(seconds: Automix.prefetchTailSeconds)
    }

    /// Cuts at most `silenceTrimSeconds` of trailing silence so the blend ends where the music does. A next item of
    /// another rate follows with a gap instead.
    private func planFade() {        guard plan == nil, let next, next.leadTrimmed, let track = producing,
              let rate = track.sampleRate, next.sampleRate == rate, let declared = track.declaredEnd else { return }
        let limit = Int64(AudioPlayer.silenceTrimSeconds * rate)
        let (end, length, trade, tempo, lean): (Int64, Int64, Automix.Trade?, (Double, Double), Double)
        var relay = false
        var tail: Automix.Analysis?
        switch nextTransition {
        case .gapless:
            return
        case .crossfade(let seconds):
            guard let found = track.soundEnd(limit: limit) else { return }
            (end, length, trade, tempo, lean) = (found, Int64(seconds * rate), nil, (1, 1), 1)
        case .automix:
            guard let intro = next.intro(frames: Int64(Automix.introSeconds * rate)) else { return }
            // Its own end where its file is complete, the length its container states where it is still streaming.
            let heard = track.tail(end: declared, limit: limit, frames: Int64(Automix.tailSeconds * rate))
            // Its end's bytes may still be coming, the prefetch ahead of them: wait while there is room for a blend
            // worth waiting for, then mix what has arrived, the whole of it or none.
            if heard == nil, declared - track.position > Int64(3 * Automix.minSeconds * rate) { return }
            let found = heard?.end ?? declared
            let room = Int(max(found - track.position, 0))
            // Within what is yet to be scheduled, so the beats still land together. Its end's bytes never coming
            // leaves the blend drawn from the incoming item alone, which is the last of the fallbacks.
            let mix: Automix.Mix
            if let heard {
                mix = Automix.plan(tail: heard.analysis, intro: intro, rate: rate, room: room)
            } else {
                Logger.audio.debug("Automix: its end was not read, a plain blend of \(room) frames")
                mix = Automix.plan(end: found, intro: intro, rate: rate, room: room)
            }
            (end, length, trade, tempo, lean) = (found, Int64(mix.frames), Automix.Trade(mix, rate: rate), (mix.rate, mix.rateEnd), mix.lean)
            (relay, tail) = (mix.kind == .relay, heard?.analysis)
        }
        // What is scheduled already plays as it is, so a late plan shortens the fade.
        var start = max(end - length, track.position)
        // A relay cuts between phrases, on the outgoing item's last downbeat before its end, not across theirs.
        if relay, let bars = tail?.bars, bars.period > 1 {
            let beat = ((Double(end) - bars.first) / bars.period).rounded(.down)
            let downbeat = Int64(bars.first + beat * bars.period)
            if downbeat >= track.position, downbeat < end {
                start = downbeat
            }
        }
        plan = FadePlan(
            from: track, start: start, length: max(end - start, 0), trade: trade,
            rate: tempo.0, rateEnd: tempo.1, lean: lean
        )
    }

    private func beginFade(_ plan: FadePlan) {
        self.plan = nil
        producing = next
        next = nil
        // Its beat is taken to the outgoing item's as the blend starts, and kept to its end.
        if plan.rate != 1 || plan.rateEnd != 1 {
            producing?.beginStretch()
        }
        fade = plan.length > 0
            ? Fade(
                from: plan.from, length: plan.length, trade: plan.trade,
                rate: plan.rate, rateEnd: plan.rateEnd, lean: plan.lean
            )
            : nil
        // A blend too short to be heard still takes its tempo: the switch is a step of its own.
        if fade == nil, let track = producing, plan.rate != 1 || plan.rateEnd != 1, let rate = track.sampleRate {
            track.dropStretch()
            clock.pin(Double(track.position) / rate, since: nil)
        }
    }

    private func followOn() -> Bool {
        guard let next, let track = producing, track.failure == nil, next.sampleRate == track.sampleRate,
              nextTransition == .gapless || next.leadTrimmed else { return false }
        producing = next
        self.next = nil
        plan = nil
        return true
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, _ entry: Scheduled) {
        var entry = entry
        if scheduled.isEmpty, graph.playerFormat != buffer.format {
            resetPlayer()
            guard graph.connectPlayer(buffer.format) else {
                outputFailed()
                return
            }
        }
        if fadeInNext, let out = buffer.floatChannelData {
            Crossfade.fadeIn(out, count: entry.frames, over: Int(Self.fadeInSeconds * buffer.format.sampleRate))
            fadeInNext = false
        }
        // The player ran dry before this buffer, so it starts the next item at once.
        if scheduled.isEmpty, let heard, entry.track !== heard {
            crossed(into: entry.track)
        }
        entry.start = playerFrames
        playerFrames += Int64(entry.frames)
        aheadFrames += entry.frames
        scheduled.append(entry)
        let generation = generation
        let presentationDelay = graph.processingLatency
        graph.player.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { [weak self] _ in
            guard let self else { return }
            // Keep the entry alive until its last samples have crossed the common DSP delay.
            // The generation check inside rendered() discards completions from a seek/stop.
            self.queue.asyncAfter(deadline: .now() + presentationDelay) {
                self.assumeIsolated { $0.rendered(generation) }
            }
        }
        if !entry.track.hasSounded {
            entry.track.hasSounded = true
            if entry.track.announcesStart {
                emit(.started(id: entry.track.item.id))
            }
        }
        if !playerRunning, !paused {
            startPlayer()
        }
    }

    func rendered(_ generation: Int) {
        guard generation == self.generation, !scheduled.isEmpty else { return }
        let done = scheduled.removeFirst()
        aheadFrames -= done.frames
        if let following = scheduled.first, following.track !== done.track {
            crossed(into: following.track)
        }
        pinClock()
        fill()
    }

    private func crossed(into track: Track) {
        heard = track
        describeHeard()
        emit(.advanced(id: track.item.id))
    }

    /// Nothing is scheduled: the item heard has ended, or the download has fallen behind.
    private func drained() {
        guard let track = producing else { return }
        if track.finished, fade == nil {
            // Let the finite HRIR and the decaying rear all-passes ring out at true EOF, not at gapless joins.
            let token = generation
            queue.asyncAfter(deadline: .now() + graph.processingTail) { [self] in
                assumeIsolated { engine in
                    guard engine.generation == token, engine.scheduled.isEmpty else { return }
                    engine.ended()
                }
            }
        } else if playerRunning {
            resetPlayer()
            clock.hold()
        }
    }

    /// The item has played out; a next that could not follow on (another rate, or still opening) starts afresh.
    private func ended() {
        guard let track = producing else { return }
        if let failure = track.failure {
            next?.cancel()
            next = nil
            emit(Self.event(track, failure))
            // A next that failed before a sound of it was heard leaves the item heard to end as usual.
            if let heard, heard !== track {
                producing = heard
                finish()
                return
            }
            heard = nil
            producing = nil
            resetPlayer()
            // Should the player not answer the failure, the output still sleeps.
            stopOutputWhenIdle()
        } else if let next {
            if isReady(next) {
                startAfresh(next)
            } else {
                awaitingNext = true
            }
        } else {
            finish()
        }
    }

    /// An item's failure, as a dropped connection when its download says so.
    static func event(_ track: Track, _ failure: AudioFailure) -> AudioEvent {
        failure == .dropped ? .dropped(id: track.item.id) : .failed(id: track.item.id, message: failure.message)
    }

    /// A silent item's failure may go unanswered by the player, so the output still sleeps after it.
    func finish() {
        guard let track = producing ?? heard else { return }
        heard = nil
        producing = nil
        resetPlayer()
        if track.hasSounded {
            emit(.finished)
        } else {
            emit(.failed(id: track.item.id, message: AudioFailure.silent.message))
            stopOutputWhenIdle()
        }
    }

    /// Starts the item on a fresh player timeline, as one of another rate must.
    func startAfresh(_ track: Track) {
        heard?.cancel()
        heard = track
        producing = track
        next = nil
        plan = nil
        awaitingNext = false
        if let rate = track.sampleRate {
            clock.pin(Double(track.position) / rate, since: nil)
        }
        describeHeard()
        emit(.advanced(id: track.item.id))
        restartPlayer()
    }

    // MARK: The player

    func restartPlayer() {
        resetPlayer()
        fill()
    }

    /// Drops the schedule; what follows fades in.
    func resetPlayer() {
        generation += 1
        graph.player.stop()
        scheduled.removeAll()
        aheadFrames = 0
        playerFrames = 0
        playerRunning = false
        fadeInNext = true
        graph.resetSound()
    }

    func startPlayer() {
        guard graph.start(), graph.play() else {
            outputFailed()
            return
        }
        playerRunning = true
        clock.run(after: graph.processingLatency)
    }

    private func outputFailed() {
        let failed = heard ?? producing
        clear()
        if let failed {
            emit(.failed(id: failed.item.id, message: AudioFailure.output.message))
        }
    }

    /// Pins the clock to the frame of the item heard that the player renders now. Through a blend the item's sound
    /// moves on faster or slower than the frames played, so each buffer's own tempo carries it a step's worth.
    private func pinClock() {
        guard let heard, let rate = heard.sampleRate,
              let last = scheduled.last(where: { $0.track === heard }) else { return }
        let end = (Double(last.first) + Double(last.frames) * last.tempo) / rate
        guard playerRunning, let (sample, hostTime) = graph.renderedSample(),
              let entry = scheduled.first(where: { $0.track === heard && sample < $0.start + Int64($0.frames) })
        else {
            clock.pin(min(clock.position(), end), since: nil)
            return
        }
        let frame = Double(entry.first) + Double(max(sample - entry.start, 0)) * entry.tempo
        clock.pin(frame / rate, since: hostTime, limit: end)
    }

    func updateBuffering() {
        let waiting = !paused && (producing != nil || awaitingNext) && scheduled.isEmpty
        if waiting != buffering {
            buffering = waiting
            emit(.buffering(waiting))
        }
    }
}
