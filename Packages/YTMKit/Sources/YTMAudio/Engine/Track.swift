import AVFoundation

final class Track {
    let item: AudioItem
    let loudnessGain: Float
    /// The normalisation gain its last buffer ended on, so a setting change ramps from there.
    var gain: Float?
    let loader: StreamLoader
    /// `play` started it, so its first sound is announced as `started`.
    let announcesStart: Bool
    var download: Task<Void, Never>?
    private(set) var isCancelled = false
    private(set) var source: (any PacketSource)?
    private(set) var decoder: PacketDecoder?
    /// Stereo, at its own rate.
    private(set) var bufferFormat: AVAudioFormat?
    private(set) var failure: AudioFailure?
    /// Its last frame has been decoded, or it failed.
    private(set) var finished = false
    /// A buffer of its sound has been scheduled.
    var hasSounded = false
    private(set) var leadTrimmed = false
    /// Automix's analyses, kept as each decodes seconds of the file.
    private var analysedTail: (end: Int64, analysis: Automix.Analysis)?
    private var analysedIntro: Automix.Analysis?
    /// The bytes its end was last scanned over, so a scan waiting on them runs once an arrival, not once a buffer.
    private var scannedBytes: Int64 = -1
    private var startAt: Double
    /// The file's first bytes, until there are enough to tell its container.
    private var head = Data()
    private var parsed: Int64 = 0
    /// Lists packets from a seek point past those listed from the file's start, so a seek ahead plays once its own
    /// bytes arrive rather than every byte before them.
    private var seekRun: (source: any PacketSource, start: Int64, parsed: Int64)?
    /// A seek run failed to parse, so later seeks wait for the bytes from the start.
    private var runsFail = false
    private static let pullLength = 256 << 10

    init(item: AudioItem, loader: StreamLoader, startAt: Double, announcesStart: Bool) {
        self.item = item
        loudnessGain = item.loudnessGain
        self.loader = loader
        self.startAt = startAt
        self.announcesStart = announcesStart
        // A warmed or kept loader may have followed another track's seek.
        loader.readPosition = 0
    }

    var sampleRate: Double? { decoder?.sampleRate }

    /// Where its sound heard is: its decoder's frame, or where its stretch has taken it, so a blend's tempo never
    /// moves its progress or its lyrics.
    var position: Int64 {
        guard let stretch else { return decoder?.position ?? 0 }
        return stretchOrigin + Int64(max(stretch.sourcePosition, 0).rounded())
    }

    /// Its sound re-timed through a blend, from the frame it was at then; nil until a blend moves its tempo.
    private(set) var stretch: Stretch?
    private var stretchOrigin: Int64 = 0

    /// Starts re-timing its sound from where it is, so its beat lands on the outgoing item's. Once it is, it keeps
    /// it to the end: the frames its stretch reads ahead of the sound heard are its own, and dropping it would skip
    /// them.
    func beginStretch() {
        guard stretch == nil, let rate = sampleRate else { return }
        stretchOrigin = decoder?.position ?? 0
        stretch = Stretch(rate: rate)
    }

    /// A kept item is played as it is: a stretch held over from a blend would skip what it read ahead.
    func dropStretch() {
        stretch = nil
        stretchOrigin = 0
    }

    /// The item's length in frames, once its file is complete.
    var length: Int64? { decoder?.length(of: state) }

    /// Its length in frames as its container states it, before every byte has arrived, so a song still streaming
    /// can be blended; nil where its container doesn't say, as a live one's.
    var declaredEnd: Int64? {
        if let length { return length }
        guard let rate = sampleRate, let duration = source?.format?.duration, duration > 0 else { return nil }
        return Int64((duration * rate).rounded())
    }

    /// Its length in seconds: exact once its file is complete, else as its container states.
    var duration: Double? {
        guard let rate = sampleRate, let length else { return source?.format?.duration }
        return Double(length) / rate
    }

    /// Where the bytes held from the read position run to, as a fraction of the file.
    var bufferedFraction: Double {
        loader.isComplete ? 1 : loader.total > 0 ? Double(loader.runEnd(from: loader.readPosition)) / Double(loader.total) : 0
    }

    func cancel() {
        isCancelled = true
        download?.cancel()
        download = nil
    }

    /// With no decoder yet nothing more can play; with one, it plays what it has and ends.
    func fail(_ failure: AudioFailure) {
        if self.failure == nil {
            self.failure = failure
        }
        if decoder == nil {
            finished = true
        }
    }

    func receive(_ data: Data) {
        guard failure == nil else { return }
        do {
            var bytes = data
            if source == nil {
                head.append(data)
                guard head.count >= PacketSources.sniffLength else { return }
                source = try head.withUnsafeBytes(PacketSources.make)
                bytes = head
                head = Data()
            }
            try bytes.withUnsafeBytes { try source?.parse($0) }
            parsed += Int64(bytes.count)
            // Left here rather than at the next supply, so a fade planned before it sees one timeline.
            if let run = seekRun, parsed >= run.parsed {
                leaveRun()
            }
            if decoder == nil, let format = source?.format {
                let decoder = try PacketDecoder(source: format, file: loader.reader)
                decoder.seek(to: Int64((startAt * format.sampleRate).rounded()))
                bufferFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2)
                self.decoder = decoder
            }
        } catch {
            fail(error as? AudioFailure ?? .damaged)
        }
    }

    /// Starts again at `seconds`, or there once the decoder opens.
    func seek(to seconds: Double) {
        finished = false
        // Its stretch held the frames it reads ahead of the sound heard, which a seek drops with it.
        stretch = nil
        guard let decoder else {
            startAt = seconds
            return
        }
        decoder.seek(to: Int64((seconds * decoder.sampleRate).rounded()))
    }

    /// A failed download ends the item where its bytes ran out.
    func supply() -> PacketDecoder.Supply {
        guard let decoder, !finished else { return .ended }
        aim()
        do {
            let supply = try decoder.supply(decodingState)
            if supply == .ended || (supply == .waiting && failure != nil) {
                finished = true
                return .ended
            }
            return supply
        } catch {
            fail(error as? AudioFailure ?? .damaged)
            finished = true
            return .ended
        }
    }

    var channels: Crossfade.Channels? {
        decoder.map { ($0.samples(0), $0.samples(1)) }
    }

    /// Cut so a blend brings in music rather than silence. False while waiting on the file.
    func trimLeadingSilence(limit: Int64) -> Bool {
        guard !leadTrimmed else { return true }
        guard let decoder else { return false }
        scan: while decoder.position < limit {
            switch supply() {
            case .waiting:
                return false
            case .ended:
                break scan
            case .frames(let count):
                let window = min(count, Int(limit - decoder.position))
                guard let channels else { break scan }
                let silent = Crossfade.leadingSilence(channels, count: window)
                decoder.consume(silent)
                if silent < window {
                    break scan
                }
            }
        }
        leadTrimmed = true
        return true
    }

    /// Cuts at most `limit` frames, so a long quiet passage or hidden track is not mistaken for the end, handing
    /// `measure` the `measured` frames before them too. Nil until the file is complete.
    func soundEnd(limit: Int64, measuring measured: Int64 = 0, _ measure: (Crossfade.Channels, Int) -> Void = { _, _ in }) -> Int64? {
        guard let length else { return nil }
        return soundEnd(end: length, limit: limit, measuring: measured, measure)?.end
    }

    /// As `soundEnd`, for an item whose file isn't complete, its `end` being the length its container states. False
    /// while its bytes are still coming, so an end is never taken for silence that merely hasn't downloaded.
    func soundEnd(
        end length: Int64, limit: Int64, measuring measured: Int64 = 0,
        _ measure: (Crossfade.Channels, Int) -> Void = { _, _ in }
    ) -> (end: Int64, complete: Bool)? {
        let cut = max(length - limit, 0)
        var stop = cut
        let scanned = scan(from: max(cut - measured, 0)) { channels, count, start in
            measure(channels, count)
            let found = Crossfade.soundEnd(channels, count: count)
            if found > 0 {
                stop = max(stop, start + Int64(found))
            }
            return true
        }
        return scanned ? (stop, true) : (length, false)
    }

    /// As `soundEnd`, with Automix's analysis from `frames` before the cut to the sound end. An unreadable end
    /// analyses as nothing, so it switches without a blend.
    func tail(limit: Int64, frames: Int64) -> (end: Int64, analysis: Automix.Analysis)? {
        guard let length else { return nil }
        return tail(end: length, limit: limit, frames: frames)
    }

    /// As `tail`, for an item whose file isn't complete, its `end` being the length its container states. Nil while
    /// its end's bytes are still coming, so the plan waits for them rather than being drawn from nothing.
    func tail(end: Int64, limit: Int64, frames: Int64) -> (end: Int64, analysis: Automix.Analysis)? {
        if let analysedTail, analysedTail.end == end { return analysedTail }
        guard let rate = sampleRate, end > 0 else { return nil }
        if !state.complete {
            // One scan an arrival: what waits on bytes waits for new ones, not for the next half second of sound.
            guard loader.available != scannedBytes else { return nil }
            scannedBytes = loader.available
        }
        var meter = Automix.Meter(rate: rate, frames: Int(limit + frames))
        guard let found = soundEnd(end: end, limit: limit, measuring: frames, { meter.add($0, count: $1) }),
              found.complete
        else { return nil }
        analysedTail = (found.end, meter.analysis(frames: Int(max(found.end - max(end - limit - frames, 0), 0))))
        return analysedTail
    }

    /// Asks its download for the end a blend will need, so a song still streaming is analysed as one on disk is.
    /// The bytes are estimated from its length and the file's, which a constant bitrate makes close enough.
    func prefetchTail(seconds: Double) {
        guard !loader.isComplete, loader.tailBytes == 0, item.contentLength > 0,
              let rate = sampleRate, let end = declaredEnd, end > 0
        else { return }
        let duration = Double(end) / rate
        guard duration > 0 else { return }
        let wanted = Int64((Double(item.contentLength) / duration * seconds).rounded())
        loader.tailBytes = min(max(wanted, StreamLoader.warmLength), item.contentLength)
    }

    /// Automix's analysis of its next `frames` from the lead trimmed; nil until their bytes have arrived.
    func intro(frames: Int64) -> Automix.Analysis? {
        if let analysedIntro { return analysedIntro }
        guard leadTrimmed, let rate = sampleRate, let source, let format = source.format else { return nil }
        // Each try decodes all that has arrived, so it waits until the decoder can reach the last packet: its bytes
        // on disk, and another listed after it, as the last listed waits for its padding.
        if !state.complete {
            let packets = source.packets
            guard let (last, _) = packets.packet(holding: position + frames + format.leadingFrames), last + 1 < packets.count,
                  Int64(packets[last].offset) + Int64(packets[last].size) <= loader.available else { return nil }
        }
        let wanted = Int(frames)
        var meter = Automix.Meter(rate: rate, frames: wanted)
        guard scan(from: position, { channels, count, _ in
            meter.add(channels, count: min(count, wanted - meter.frames))
            return meter.frames < wanted
        }) else { return nil }
        analysedIntro = meter.analysis(frames: meter.frames)
        return analysedIntro
    }

    /// Decodes from `frame` on a decoder of its own, so playback's stays put, handing `body` each run of frames and
    /// the frame it starts on until it returns false. False if that decoder can't open or waits on bytes.
    private func scan(from frame: Int64, _ body: (Crossfade.Channels, Int, Int64) -> Bool) -> Bool {
        guard let format = source?.format, let scanner = try? PacketDecoder(source: format, file: loader.reader) else { return false }
        scanner.seek(to: frame)
        while true {
            switch (try? scanner.supply(state)) ?? .ended {
            case .frames(let count):
                guard body((scanner.samples(0), scanner.samples(1)), count, scanner.position) else { return true }
                scanner.consume(count)
            case .waiting:
                return false
            case .ended:
                return true
            }
        }
    }

    /// Starts a seek run when the decoder seeks past the packets listed from the start and the file's index has a
    /// point before it, and reads what has arrived of the run. `receive` ends it once the bytes from the start catch
    /// up, so length, padding and sound end still wait for every byte.
    private func aim() {
        guard let source, let decoder else { return }
        if let from = decoder.seekingFrom {
            // The first point is the first packet's, which the bytes from the start reach first anyway.
            if from >= source.packets.frames, !runsFail, !loader.isComplete,
               let point = source.seekPoints.dropFirst().last(where: { $0.frame <= from }), point.offset > parsed,
               point.offset < loader.total {
                if seekRun?.start != point.offset {
                    seekRun = (source.resumed(at: point), point.offset, point.offset)
                    loader.readPosition = point.offset
                }
            } else {
                leaveRun()
            }
        }
        guard let run = seekRun else { return }
        let end = loader.runEnd(from: run.parsed)
        var at = run.parsed
        do {
            while at < end {
                guard let bytes = loader.bytes(at: at, count: Int(min(end - at, Int64(Self.pullLength)))) else {
                    throw AudioFailure.damaged
                }
                try bytes.withUnsafeBytes { try run.source.parse($0) }
                at += Int64(bytes.count)
            }
            seekRun?.parsed = at
        } catch {
            runsFail = true
            leaveRun()
        }
    }

    /// Hands the decoder back to the packets listed from the start.
    private func leaveRun() {
        guard let run = seekRun else { return }
        seekRun = nil
        loader.readPosition = 0
        if let source {
            decoder?.follow(source.packets, from: run.source.packets)
        }
    }

    /// A seek run's packets lie in the bytes held from its start, and its padding is never known.
    private var decodingState: PacketDecoder.SourceState {
        guard let run = seekRun else { return state }
        return PacketDecoder.SourceState(
            packets: run.source.packets, available: loader.runEnd(from: run.start), complete: false, trailingFrames: 0
        )
    }

    /// Complete once every byte has been both downloaded and read by the container.
    private var state: PacketDecoder.SourceState {
        PacketDecoder.SourceState(
            packets: source?.packets ?? PacketIndex(),
            available: loader.available,
            complete: loader.isComplete && parsed >= loader.total,
            trailingFrames: source?.trailingFrames ?? 0
        )
    }
}
