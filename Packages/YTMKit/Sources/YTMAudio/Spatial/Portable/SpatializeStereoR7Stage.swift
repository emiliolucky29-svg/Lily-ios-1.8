import Foundation

/// R7: measured BRIR spatialization of the final stereo mix. The renderer is chosen by a listening candidate, all
/// prepared off the render thread; switching keeps the same latency and crossfades the wet branch without a restart.
/// The measured set is chosen by a profile (D1, D2 or IoSR) and its room by an acoustic configuration.
public final class SpatializeStereoR7Stage {
    public enum Candidate: String, CaseIterable, Sendable {
        /// Measured front-left and front-right BRIRs, with their cross-ear responses: true stereo.
        case trueStereo
        /// E: the measured front pair for the front scene, its phantom centre corrected towards the set's own measured
        /// centre direction, and the whole measured ambient around the listener through the measured sides.
        case externalizedStereo
        /// H: the measured front pair exactly as measured, with a conservative, band-dependent ambient field through
        /// the measured sides, scaled by how diffuse each band is.
        case hybrid
        /// The five measured BRIR directions, fed by the adaptive primary/ambient upmixer.
        case adaptiveSurround
        /// Hybrid Externalization Enhanced: H's own wet, then a redistributed late field (A) and a diffuse field from the
        /// input's ambient (B), combined under one energy budget (C). It has its own identifier and state; H is rendered
        /// inside it as its base and never runs on top of it.
        case hybridExternalizationEnhanced

        public var name: String {
            switch self {
            case .trueStereo: "True Stereo BRIR"
            case .externalizedStereo: "Externalized Stereo"
            case .hybrid: "Hybrid Externalization"
            case .adaptiveSurround: "Adaptive Surround BRIR"
            case .hybridExternalizationEnhanced: "Hybrid Externalization Enhanced"
            }
        }
    }

    static let block = 256
    static let crossfadeFrames = 4_800
    /// ±36 dB, symmetric: 0.0158…63.1. The IoSR payload is measured about 30 dB quieter than the SADIE sets, so its
    /// own calibration needs that much gain; a set that measures further away than any of these is still bounded.
    static let gainRange: ClosedRange<Float> = 0.0158...63.1

    public let profile: BRIRSetID
    let configuration: AcousticConfiguration
    let room: String
    let layout: String
    let rate: Double
    let latencyFrames: Int
    let filterLength: Int
    /// One common wet gain for both ears, from the combined front pair, weighted as music is rather than as white
    /// noise: an independent pink channel comes back at the level it went in at, so the three sets and every acoustic
    /// configuration sit at one music level. Clamped, and never per ear.
    let wetGain: Float
    /// The upmixer's own delay, given to every candidate so all of them have the same output latency.
    let wetDelayFrames: Int
    private let guardUnit: SpatialPeakGuard
    private let tonality: TonalityCorrection?
    private let front: UnsafeMutablePointer<Float>
    private let scene: UnsafeMutablePointer<Float>
    /// The externalized field, four sources: the front scene's two planes, then the ambient field's two.
    private let side: UnsafeMutablePointer<Float>
    private let wetA: UnsafeMutablePointer<Float>
    private let wetB: UnsafeMutablePointer<Float>
    private let wetC: UnsafeMutablePointer<Float>
    private let wetE: UnsafeMutablePointer<Float>
    /// Enhanced's wet: its base is H's wet (`wetC`), and it is written here by its own stage.
    private let wetF: UnsafeMutablePointer<Float>
    private let dry: UnsafeMutablePointer<Float>
    /// Input frames that do not yet make a whole block, so any count from the caller is processed identically.
    private let hold: UnsafeMutablePointer<Float>
    private let wetDelay: UnsafeMutablePointer<Float>
    /// One block of wet frames waiting for the frames they belong to, so the block's own latency is exact.
    private let wetLine: UnsafeMutablePointer<Float>
    private let lineCapacity: Int
    private let upmixer: PrimaryAmbientUpmixer
    private let trueStereo: PartitionedBRIRRenderer?
    private let surround: PartitionedBRIRRenderer?
    /// H: the measured front pair, then the measured sides the ambient field is sent through.
    private let hybrid: PartitionedBRIRRenderer?
    /// E: the same measured four directions, with its own field: the front scene and the whole ambient.
    private let external: PartitionedBRIRRenderer?
    /// Enhanced: its late-field redistribution (A), diffuse field from the input's ambient (B) and budget (C), on top of H's
    /// own wet. Its own state; nothing in it is shared with the candidates above.
    private let enhanced: HybridEnhancedStage?
    /// Enhanced V3: its own pipeline, built from the same measured pairs. When it is built, the laboratory's own
    /// strategy decides between it and the version 2 reference above, both live; the candidate itself is unchanged.
    private let enhancedV3: HybridEnhancedV3Stage?
    /// The two externalizing fields, prepared off the render thread: one per mode, so a switch between them crossfades
    /// instead of stopping one field and starting the other.
    private let hybridizer: SpatialExternalizer?
    private let externalizer: SpatialExternalizer?
    private let lock = RenderHandoff()
    private let step: Float
    private let balanceStep: Float
    private var requested: Candidate
    private var active: Candidate
    private var previous: Candidate
    /// The Enhanced variant the laboratory asked for, and the one the stage is running.
    private var requestedVariant: HybridEnhancedV3Configuration.Strategy
    private var activeVariant: HybridEnhancedV3Configuration.Strategy
    private var fading = 0
    private var held = 0
    private var cursor = 0
    private var delayCursor = 0
    private var wetHead = 0
    private var wetCount = 0
    private var primed = 0
    private var balance: Float = 0
    private var blend: Float = 0
    private(set) var wetFrames: UInt64 = 0
    private(set) var dryFrames: UInt64 = 0
    private(set) var rejected: UInt64 = 0
    private(set) var peak: Float = 0

    public init?(candidate: Candidate, profile: BRIRSetID = .d1, configuration: AcousticConfiguration = AcousticConfiguration(),
                 rate: Double, maximumFrames: Int, calibration: Bool = true,
                 enhancedConfiguration: HybridEnhancedConfiguration = HybridEnhancedConfiguration(),
                 enhancedV3Configuration: HybridEnhancedV3Configuration? = nil) {
        let set = BRIRProfiles.profile(profile)
        guard let filters = set.filters, maximumFrames > 0 else { return nil }
        var taps = set.taps
        var measured: [[Float]] = []
        for source in 0..<set.sourceNames.count {
            let start = source * 2 * taps
            measured.append(Array(filters[start..<start + taps]) + Array(filters[start + taps..<start + 2 * taps]))
        }
        // The room is chosen before the set is resampled: one combined filter per source and ear, so the renderer still
        // runs one convolution per source and ear whatever the configuration asks for.
        var pairs = BRIRStructure.combine(pairs: measured, taps: taps, configuration: configuration, rate: set.rate)
        // The externalizing fields are corrected from the set as it was measured, at the rate the stage renders: the
        // acoustic room and the tail are the front pair's own business, not the correction's, which is the set's.
        var measuredPairs = measured
        var measuredTaps = taps
        if rate != set.rate {
            let measuredConverted = HRIRResampler.convert(
                measured.map { HRIRPair(left: Array($0.prefix(taps)), right: Array($0.suffix(taps))) }, to: rate
            )
            measuredPairs = measuredConverted.map { $0.left + $0.right }
            measuredTaps = measuredConverted.first?.left.count ?? taps
        }
        if rate != set.rate {
            let converted = HRIRResampler.convert(
                pairs.map { HRIRPair(left: Array($0.prefix(taps)), right: Array($0.suffix(taps))) }, to: rate
            )
            pairs = converted.map { $0.left + $0.right }
            taps = converted.first?.left.count ?? taps
        }
        trueStereo = PartitionedBRIRRenderer(filters: [pairs[0], pairs[1]], taps: taps, block: Self.block)
        surround = PartitionedBRIRRenderer(filters: pairs, taps: taps, block: Self.block)
        hybrid = PartitionedBRIRRenderer(filters: [pairs[0], pairs[1], pairs[3], pairs[4]], taps: taps, block: Self.block)
        external = PartitionedBRIRRenderer(filters: [pairs[0], pairs[1], pairs[3], pairs[4]], taps: taps, block: Self.block)
        guard trueStereo != nil, surround != nil, hybrid != nil, external != nil else { return nil }
        hybridizer = SpatialExternalizer(mode: .hybrid, pairs: measuredPairs, taps: measuredTaps, sampleRate: rate)
        externalizer = SpatialExternalizer(mode: .externalizedStereo, pairs: measuredPairs, taps: measuredTaps, sampleRate: rate)
        // Enhanced is built from the same measured pairs as H, at the rate the stage renders, so its base is H's own response.
        enhanced = HybridEnhancedStage(pairs: pairs, taps: taps, rate: rate, block: Self.block,
                                       configuration: enhancedConfiguration)
        // Enhanced V3 is built from the same pairs, at the same rate and block, with its own identifier: the set and
        // the hash of its kernels, so a report names the measured data a snapshot came from. A strategy of
        // `.reference` selects version 2, which is built above and is never re-entered by version 3.
        let variant = enhancedV3Configuration
        enhancedV3 = variant.flatMap { settings in
            settings.strategy == .reference
                ? nil
                : HybridEnhancedV3Stage(pairs: pairs, taps: taps, rate: rate, block: Self.block,
                                        identifier: "\(profile.rawValue)-\(String(set.rawSHA256.prefix(12)))",
                                        configuration: settings)
        }
        wetGain = Self.calibratedGain(pairs: pairs, taps: taps, rate: rate)
        self.profile = profile
        self.configuration = configuration
        self.rate = rate
        room = profile.room
        layout = set.layout
        self.requested = candidate
        active = candidate
        previous = candidate
        // Version 3 runs when it was built; otherwise the version 2 reference is the pipeline, exactly as before.
        let variant = enhancedV3Configuration?.strategy ?? .reference
        requestedVariant = variant
        activeVariant = variant
        guardUnit = SpatialPeakGuard(rate: rate)
        tonality = calibration ? TonalityCorrection.make(for: set, rate: rate) : nil
        upmixer = PrimaryAmbientUpmixer(sampleRate: rate)
        // The upmixer and the externalizing field are built on the same 2048-point STFT, so their own delays are one:
        // a candidate switch moves neither the wet against the dry nor the declared output latency.
        let fieldDelay = max(upmixer.latencyFrames, externalizer?.latencyFrames ?? 0)
        wetDelayFrames = fieldDelay
        // Gathering a block costs `block - 1` frames for the first sample, then the field's own delay, the guard's
        // lookahead and the tonality correction: one declared output latency for every candidate and every set.
        latencyFrames = Self.block - 1 + (tonality?.delayFrames ?? 0) + guardUnit.latencyFrames + fieldDelay
        filterLength = taps
        front = .allocate(capacity: 2 * Self.block)
        front.initialize(repeating: 0, count: 2 * Self.block)
        // Six planes, as the upmixer writes them: FL, FR, C, LFE, SL and SR, with the LFE always silent.
        scene = .allocate(capacity: 6 * Self.block)
        scene.initialize(repeating: 0, count: 6 * Self.block)
        side = .allocate(capacity: 4 * Self.block)
        side.initialize(repeating: 0, count: 4 * Self.block)
        wetA = .allocate(capacity: 2 * Self.block)
        wetA.initialize(repeating: 0, count: 2 * Self.block)
        wetB = .allocate(capacity: 2 * Self.block)
        wetB.initialize(repeating: 0, count: 2 * Self.block)
        wetC = .allocate(capacity: 2 * Self.block)
        wetC.initialize(repeating: 0, count: 2 * Self.block)
        wetE = .allocate(capacity: 2 * Self.block)
        wetE.initialize(repeating: 0, count: 2 * Self.block)
        wetF = .allocate(capacity: 2 * Self.block)
        wetF.initialize(repeating: 0, count: 2 * Self.block)
        dry = .allocate(capacity: 2 * max(latencyFrames, 1))
        dry.initialize(repeating: 0, count: 2 * max(latencyFrames, 1))
        hold = .allocate(capacity: 2 * Self.block)
        hold.initialize(repeating: 0, count: 2 * Self.block)
        wetDelay = .allocate(capacity: 2 * max(wetDelayFrames, 1))
        wetDelay.initialize(repeating: 0, count: 2 * max(wetDelayFrames, 1))
        lineCapacity = 2 * Self.block
        wetLine = .allocate(capacity: 2 * lineCapacity)
        wetLine.initialize(repeating: 0, count: 2 * lineCapacity)
        step = Float(1 / (0.1 * rate))
        balanceStep = Float(1 / (0.05 * rate))
        _ = maximumFrames
    }

    deinit {
        front.deallocate(); scene.deallocate(); side.deallocate()
        wetA.deallocate(); wetB.deallocate(); wetC.deallocate(); wetE.deallocate(); dry.deallocate()
        wetF.deallocate()
        hold.deallocate(); wetDelay.deallocate(); wetLine.deallocate()
    }

    func reset() {
        lock.enterControl()
        let candidate = requested
        let variant = requestedVariant
        lock.leave()
        active = candidate
        previous = candidate
        fading = 0
        // The variant follows what was asked for, and version 3 is reset for its own reasons; a reset never changes
        // which pipeline the laboratory selected.
        activeVariant = variant
        trueStereo?.reset(); surround?.reset(); hybrid?.reset(); external?.reset()
        enhanced?.reset(); enhancedV3?.reset()
        externalizer?.reset(); hybridizer?.reset()
        upmixer.reset(); guardUnit.reset(); tonality?.reset()
        front.update(repeating: 0, count: 2 * Self.block)
        scene.update(repeating: 0, count: 6 * Self.block)
        side.update(repeating: 0, count: 4 * Self.block)
        wetA.update(repeating: 0, count: 2 * Self.block)
        wetB.update(repeating: 0, count: 2 * Self.block)
        wetC.update(repeating: 0, count: 2 * Self.block)
        wetE.update(repeating: 0, count: 2 * Self.block)
        wetF.update(repeating: 0, count: 2 * Self.block)
        dry.update(repeating: 0, count: 2 * max(latencyFrames, 1))
        wetDelay.update(repeating: 0, count: 2 * max(wetDelayFrames, 1))
        hold.update(repeating: 0, count: 2 * Self.block)
        wetLine.update(repeating: 0, count: 2 * lineCapacity)
        cursor = 0; delayCursor = 0; held = 0; wetHead = 0; wetCount = 0; primed = 0; blend = 0
    }

    func setCandidate(_ candidate: Candidate) {
        lock.enterControl()
        requested = candidate
        lock.leave()
    }

    /// Sound Lab only: which Enhanced pipeline runs. Version 3 takes the change live, on its next block, and resets the
    /// branches the old strategy left behind; the version 2 reference and the other candidates never read it.
    func setEnhancedStrategy(_ strategy: HybridEnhancedV3Configuration.Strategy) {
        lock.enterControl()
        requestedVariant = strategy
        lock.leave()
    }

    /// Whether the stage that is built can run `strategy` at all: version 2 and version 3 are both built when the
    /// laboratory asks for version 3, so a change between them needs no new stage.
    var canRunEnhanced: Bool { enhanced != nil || enhancedV3 != nil }

    /// The most recent Enhanced V3 snapshot, read off the audio thread: what the laboratory and its tests see.
    func enhancedSnapshot() -> HybridEnhancedV3Snapshot? { enhancedV3?.snapshot() }

    /// Post-EQ stereo is raw; dryLeft/dryRight have already passed the existing Stereo effect. Any count: the input is
    /// gathered into whole blocks, so the same music gives the same output whatever the caller's buffer sizes are.
    func process(rawLeft: UnsafePointer<Float>, rawRight: UnsafePointer<Float>,
                 dryLeft: UnsafeMutablePointer<Float>, dryRight: UnsafeMutablePointer<Float>, count: Int,
                 enabled: Bool, targetBalance: Float) {
        for index in 0..<count {
            let l = rawLeft[index]
            let r = rawRight[index]
            if !l.isFinite { rejected &+= 1 }
            if !r.isFinite { rejected &+= 1 }
            hold[held] = l.isFinite ? l : 0
            hold[Self.block + held] = r.isFinite ? r : 0
            held += 1
            if held == Self.block {
                render(UnsafePointer(hold), UnsafePointer(hold + Self.block), Self.block)
                // The block's wet frames wait for the frames they belong to, in order, so the block's own latency is
                // the same whether a caller passes 1 frame or 4096.
                var slot = wetHead + wetCount
                for frame in 0..<Self.block {
                    let position = slot % lineCapacity
                    wetLine[position] = wetA[frame]
                    wetLine[lineCapacity + position] = wetA[Self.block + frame]
                    slot += 1
                }
                wetCount += Self.block
                held = 0
            }
            var wetL: Float = 0
            var wetR: Float = 0
            if wetCount > 0 {
                let position = wetHead
                wetL = wetLine[position]
                wetR = wetLine[lineCapacity + position]
                wetHead = position + 1 == lineCapacity ? 0 : position + 1
                wetCount -= 1
            }
            mixOne(dryLeft + index, dryRight + index, wetL, wetR, enabled: enabled, targetBalance: targetBalance)
        }
    }

    private func render(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, _ frames: Int) {
        if lock.tryEnter() {
            let wanted = requested
            let wantedVariant = requestedVariant
            lock.leave()
            if wanted != active, wanted != previous {
                previous = active
                active = wanted
                fading = Self.crossfadeFrames
                renderer(wanted)?.reset()
            }
            if fading == 0 && wanted != active { active = wanted }
            // The Enhanced variant is taken on the next block: version 3 resets the branches its new strategy did not
            // run, and the version 2 reference keeps its own state untouched.
            if wantedVariant != activeVariant {
                activeVariant = wantedVariant
                enhancedV3?.setStrategy(wantedVariant)
            }
        }
        let current = active
        let fadingFrom = fading > 0 ? previous : current

        // The front pair is the raw music; the cross-ear responses come from the measured BRIR itself.
        for frame in 0..<frames {
            front[frame] = left[frame].isFinite ? left[frame] : 0
            front[Self.block + frame] = right[frame].isFinite ? right[frame] : 0
        }
        if current == .trueStereo || fadingFrom == .trueStereo {
            renderer(.trueStereo)?.process(sources: UnsafePointer(front), count: frames, left: wetA, right: wetA + Self.block)
        }
        // The adaptive scene is the only candidate that needs the five-source upmixer: E and H read the same scene from
        // their own field, with the same latency, so the upmixer is not run for a candidate that does not use it.
        if current == .adaptiveSurround || fadingFrom == .adaptiveSurround {
            upmixer.process(left: left, right: right, count: frames, output: scene)
            // The upmixer writes FL, FR, C, LFE, SL and SR in six planes and never writes the silent LFE, while the
            // renderer reads the five measured directions: the two sides are moved down over the LFE plane in place,
            // so the renderer is fed FL, FR, C, SL and SR rather than the LFE in a side's place.
            for frame in 0..<frames {
                scene[3 * Self.block + frame] = scene[4 * Self.block + frame]
                scene[4 * Self.block + frame] = scene[5 * Self.block + frame]
            }
            renderer(.adaptiveSurround)?.process(sources: UnsafePointer(scene), count: frames, left: wetB, right: wetB + Self.block)
        }
        // E and H each fill the four-source field with their own front scene and ambient field, and the renderer reads it
        // immediately: the same buffer is reused because each one consumes it inside its own call.
        if current == .externalizedStereo || fadingFrom == .externalizedStereo {
            externalizer?.process(left: left, right: right, count: frames, output: side)
            renderer(.externalizedStereo)?.process(sources: UnsafePointer(side), count: frames, left: wetE, right: wetE + Self.block)
        }
        let enhancedOn = current == .hybridExternalizationEnhanced || fadingFrom == .hybridExternalizationEnhanced
        if current == .hybrid || fadingFrom == .hybrid || enhancedOn {
            hybridizer?.process(left: left, right: right, count: frames, output: side)
            renderer(.hybrid)?.process(sources: UnsafePointer(side), count: frames, left: wetC, right: wetC + Self.block)
        }
        // Enhanced takes H's wet as its base, unchanged, and its own four-source field from the same buses: its late field
        // and diffuse field are added to H's wet under one budget. Version 3 runs when it was built and the laboratory
        // selects it; otherwise the version 2 reference runs, on the same buses, exactly as it did.
        if enhancedOn {
            if let enhancedV3, activeVariant != .reference {
                enhancedV3.process(left: left, right: right, sides: UnsafePointer(side),
                                   base: UnsafePointer(wetC), output: wetF)
            } else if let enhanced {
                enhanced.process(left: left, right: right, sides: UnsafePointer(side), base: UnsafePointer(wetC),
                                 output: wetF)
            }
        }
        let a = wetBuffer(current)
        let b = wetBuffer(fadingFrom)
        if fading > 0 {
            for frame in 0..<frames {
                let mix = min(Float(fading) / Float(Self.crossfadeFrames), 1)
                let outL = b[frame] * mix + a[frame] * (1 - mix)
                let outR = b[Self.block + frame] * mix + a[Self.block + frame] * (1 - mix)
                wetA[frame] = outL; wetA[Self.block + frame] = outR
            }
            fading = max(fading - frames, 0)
        } else if current != .trueStereo {
            for frame in 0..<frames {
                wetA[frame] = a[frame]; wetA[Self.block + frame] = a[Self.block + frame]
            }
        }
        let gain = wetGain
        for frame in 0..<frames {
            wetA[frame] *= gain
            wetA[Self.block + frame] *= gain
        }
        // The upmixer's own delay is given to every candidate, so a candidate switch neither moves the wet against the
        // dry nor changes the declared output latency. Read before the write: the ring holds exactly `wetDelayFrames`.
        if wetDelayFrames > 0 {
            for frame in 0..<frames {
                let delayedL = wetDelay[delayCursor]
                let delayedR = wetDelay[wetDelayFrames + delayCursor]
                wetDelay[delayCursor] = wetA[frame]
                wetDelay[wetDelayFrames + delayCursor] = wetA[Self.block + frame]
                wetA[frame] = delayedL
                wetA[Self.block + frame] = delayedR
                delayCursor += 1
                if delayCursor == wetDelayFrames { delayCursor = 0 }
            }
        }
        // The correction comes before the guard, so the guard bounds what actually leaves the stage: a +3 dB tonal
        // correction after it could push the wet above the ceiling it had just enforced.
        tonality?.process(wetA, wetA + Self.block, count: frames)
        guardUnit.process(wetA, wetA + Self.block, count: frames)
        peak = max(peak, guardUnit.detectedPeak)
    }

    /// One frame out of the wet the block left and the dry delayed by the declared latency.
    private func mixOne(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>,
                        _ wetL: Float, _ wetR: Float, enabled: Bool, targetBalance: Float) {
        let delayedL = dry[cursor]
        let delayedR = dry[latencyFrames + cursor]
        let inputL = left.pointee
        let inputR = right.pointee
        dry[cursor] = inputL.isFinite ? inputL : 0
        dry[latencyFrames + cursor] = inputR.isFinite ? inputR : 0
        cursor += 1
        if cursor == latencyFrames { cursor = 0 }
        primed = min(primed + 1, latencyFrames + filterLength)
        let target: Float = enabled && primed >= latencyFrames ? 1 : 0
        let wet = wetL * (balance > 0 ? 1 - balance : 1)
        let wetRight = wetR * (balance < 0 ? 1 + balance : 1)
        balance += min(max(targetBalance - balance, -balanceStep), balanceStep)
        let mix: Float = blend
        blend += min(max(target - blend, -step), step)
        left.pointee = delayedL * (1 - mix) + wet * mix
        right.pointee = delayedR * (1 - mix) + wetRight * mix
        if target > 0 { wetFrames &+= 1 } else { dryFrames &+= 1 }
    }

    /// The level the set leaves at: its own measured gain, so a pink programme comes back at the level it entered at
    /// whichever set and room is chosen. The model in `BRIRStructure.musicGain` is the fallback for a set the renderer
    /// cannot measure, and both are clamped to the declared range.
    private static func calibratedGain(pairs: [[Float]], taps: Int, rate: Double) -> Float {
        // Both front sources reach both ears, so the measured gain is taken on the pair the stage actually renders.
        if let measured = MeasuredGain.gain(pairs: Array(pairs.prefix(2)), taps: taps, rate: rate),
           measured.isFinite, measured > 0 {
            return Float(min(max(measured, Double(gainRange.lowerBound)), Double(gainRange.upperBound)))
        }
        return BRIRStructure.musicGain(pairs: pairs, taps: taps, rate: rate)
    }

    private func renderer(_ candidate: Candidate) -> PartitionedBRIRRenderer? {
        switch candidate {
        case .trueStereo: trueStereo
        case .externalizedStereo: external
        case .hybrid: hybrid
        case .adaptiveSurround: surround
        case .hybridExternalizationEnhanced: nil
        }
    }

    /// The buffer each candidate leaves its wet in: one per candidate, so a switch crossfades two rendered wets
    /// rather than stopping one field and starting the other.
    private func wetBuffer(_ candidate: Candidate) -> UnsafeMutablePointer<Float> {
        switch candidate {
        case .trueStereo: wetA
        case .externalizedStereo: wetE
        case .hybrid: wetC
        case .adaptiveSurround: wetB
        case .hybridExternalizationEnhanced: wetF
        }
    }

    var description: String {
        lock.enterControl()
        let wanted = requested
        lock.leave()
        let set = BRIRProfiles.profile(profile)
        return """
        spatial.state=\(wanted == active ? "processed" : "preparing") candidate=\(active.rawValue) requested=\(wanted.rawValue)
        spatial.backend=R7 profile=\(profile.rawValue) room=\(room)
        spatial.acoustic=\(configuration.description) gD=\(configuration.depth.gains.direct) gE=\(configuration.depth.gains.early) gL=\(configuration.depth.gains.late)
        spatial.late=\(configuration.late.rawValue) measured=\(configuration.isMeasured)
        spatial.brir=\(set.dataset) taps=\(filterLength) sha256=\(set.rawSHA256)
        spatial.calibration wetGain=\(wetGain) reference=music-weighted front pair, one gain both ears, clamped \(Self.gainRange.lowerBound)...\(Self.gainRange.upperBound)
        spatial.format=Float32 planar stereo rate=\(rate) block=\(Self.block) latencyFrames=\(latencyFrames) lookaheadFrames=\(guardUnit.latencyFrames) wetDelayFrames=\(wetDelayFrames)
        spatial.frames wet=\(wetFrames) dry=\(dryFrames) nonfinite=\(rejected) peak=\(peak)
        spatial.tonality=\(tonality == nil ? "off" : "own set, \(tonality?.delayFrames ?? 0) frames")
        spatial.layout=\(layout)
        \(externalizer?.description ?? "spatial.field=unavailable")
        \(hybridizer?.description ?? "spatial.field=unavailable")
        \(enhanced?.description ?? "spatial.enhanced=unavailable")
        \(enhanced?.diagnostics ?? "spatial.enhanced.snapshot=unavailable")
        \(enhancedV3?.description ?? "spatial.enhanced.v3=unavailable")
        spatial.validation=physical timing, allocation instrumentation, microphone measurement and Apple comparison pending
        """
    }
}
