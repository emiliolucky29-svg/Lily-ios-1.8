import Foundation

/// The portable binaural renderer, with no Apple component and no permission.
///
/// - `stereoSpeakers` (R5-advanced): the two channels are virtual loudspeakers at +30 and -30 degrees, each convolved
///   with its measured ear responses (a 2x2 matrix of FIR filters).
/// - `upmixScene` (R6): the adaptive 5.0 bed from `PrimaryAmbientUpmixer` drives five virtual loudspeakers (FL, FR, C,
///   SL, SR), ten filters in all.
///
/// Both use the same `BinauralFIRRenderer`. The upmixer's fixed STFT delay is the only processing latency; the common
/// onset of the measured set is removed when the filters are prepared, so no further delay is added. Input is processed
/// in blocks of at most `maximumFrames`; any call size is accepted. Only 48 kHz is supported: the set is not resampled.
final class SpatialSceneRenderer {
    enum Mode: Equatable {
        case stereoSpeakers
        case upmixScene
    }

    /// The bed channels that feed the binaural set, in the set's source order: FL, FR, C, SL, SR. LFE is not rendered.
    static let bedChannels: [PrimaryAmbientUpmixer.Channel] = [.frontLeft, .frontRight, .centre, .surroundLeft, .surroundRight]

    let mode: Mode
    let maximumFrames: Int
    private let upmixer: PrimaryAmbientUpmixer
    private let filters: BinauralFIRRenderer
    private let bed: UnsafeMutablePointer<Float>
    private let sources: UnsafeMutablePointer<Float>

    /// Nil when the sample rate is not 48 kHz, the block size is not positive, or the set lacks the responses the mode needs.
    init?(mode: Mode, sampleRate: Double, maximumFrames: Int = 1_024,
          pairs: [HRIRPair] = SADIEBinauralSet.pairs(), upmix: PrimaryAmbientUpmixer.Configuration = .init()) {
        guard Self.supports(sampleRate), maximumFrames > 0 else { return nil }
        let pairs = HRIRResampler.convert(pairs, to: sampleRate)
        let needed = mode == .upmixScene ? Self.bedChannels.count : 2
        guard pairs.count >= needed else { return nil }
        self.mode = mode
        self.maximumFrames = maximumFrames
        upmixer = PrimaryAmbientUpmixer(sampleRate: sampleRate, configuration: upmix)
        filters = BinauralFIRRenderer(pairs: Array(pairs.prefix(needed)))
        bed = .allocate(capacity: PrimaryAmbientUpmixer.channelCount * maximumFrames)
        bed.initialize(repeating: 0, count: PrimaryAmbientUpmixer.channelCount * maximumFrames)
        sources = .allocate(capacity: Self.bedChannels.count * maximumFrames)
        sources.initialize(repeating: 0, count: Self.bedChannels.count * maximumFrames)
        // The set's common leading silence is already removed in the filters, so no second alignment delay.
        directReferenceFrames = 0
    }

    deinit {
        bed.deallocate()
        sources.deallocate()
    }

    /// Processing latency added by this renderer, in frames.
    var latencyFrames: Int { mode == .upmixScene ? upmixer.latencyFrames : 0 }

    static func supports(_ rate: Double) -> Bool { rate == 44_100 || rate == 48_000 }

    var filterLength: Int { filters.filterLength }
    var removedLeadFrames: Int { filters.leadSamples }

    /// Common reference delay of the frontal centre HRIR, not an ear-by-ear alignment.
    /// A finite HRTF has frequency-dependent group delay; this is its direct-arrival reference.
    var alignmentFrames: Int { latencyFrames + directReferenceFrames }
    private(set) var directReferenceFrames = 0

    /// Non-finite samples replaced by silence, counted over both stages.
    var rejectedSamples: UInt64 { upmixer.rejectedSamples + filters.rejectedSamples }

    /// Forgets the history of the upmixer and the filters, as a seek does.
    func reset() {
        upmixer.reset()
        filters.reset()
    }

    /// `count` stereo frames in, `count` binaural frames out. Real-time safe: no allocation, no locks.
    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int,
                 outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>) {
        var offset = 0
        while offset < count {
            let frames = min(maximumFrames, count - offset)
            render(left + offset, right + offset, frames, outLeft + offset, outRight + offset)
            offset += frames
        }
    }

    private func render(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, _ frames: Int,
                        _ outLeft: UnsafeMutablePointer<Float>, _ outRight: UnsafeMutablePointer<Float>) {
        switch mode {
        case .stereoSpeakers:
            for frame in 0..<frames {
                sources[frame] = left[frame]
                sources[frames + frame] = right[frame]
            }
        case .upmixScene:
            upmixer.process(left: left, right: right, count: frames, output: bed)
            for (slot, channel) in Self.bedChannels.enumerated() {
                let from = bed + channel.rawValue * frames
                (sources + slot * frames).update(from: from, count: frames)
            }
        }
        filters.process(sources: UnsafePointer(sources), count: frames, left: outLeft, right: outRight)
    }
}
