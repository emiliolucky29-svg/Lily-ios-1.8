import AVFoundation
import os

/// After the mixer, as Windows runs them in the device callback, so a change is heard at once rather than after
/// the few seconds already scheduled. In-process, so offline renders in tests run it too.
final class SoundUnit: AUAudioUnit {
    /// Registered once, before the first unit is made.
    static let component: AudioComponentDescription = {
        // 'lsnd' by 'Lily'.
        let description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: 0x6c73_6e64, componentManufacturer: 0x4c69_6c79,
            componentFlags: 0, componentFlagsMask: 0
        )
        AUAudioUnit.registerSubclass(SoundUnit.self, as: description, name: "Lily: Sound", version: 1)
        return description
    }()

    /// Allocated once for the unit's life, as the engine stops and starts again around it and the filters' state
    /// carries on through that, as on Windows.
    private let render = UnsafeMutablePointer<Render>.allocate(capacity: 1)
    /// What the engine last asked for, taken up by the render thread whenever the lock is free, so it never waits.
    private let pending = UnsafeMutablePointer<Pending>.allocate(capacity: 1)
    private let lock = RenderHandoff()
    private let published = UnsafeMutablePointer<SpatialSnapshot>.allocate(capacity: 1)
    private struct SpatialSnapshot {
        var rate = 0.0
        var wet: UInt64 = 0
        var dry: UInt64 = 0
        var invalid: UInt64 = 0
        var mix: Float = 0
        var peak: Float = 0
        var taps = 0
        var latencyFrames = 0
        var callbacks: UInt64 = 0
        var elapsedTicks: UInt64 = 0
        var worstTicks: UInt64 = 0
        var frames = 0
        var deferredSettings: UInt64 = 0
        var limiting: Float = 0
    }

    /// Why the stage is or is not rendering, kept as a case so the render thread never builds a string.
    enum SpatialBypass: Sendable {
        case processed, off, mono, route, unavailable
    }

    /// Copied using the pre-existing nonwaiting render handoff; no strings or logging on the render thread.
    var spatialDescription: String {
        guard let spatial = render.pointee.spatial else { return "spatial.gate=bypassed-profile (no measured BRIR set)" }
        let gate: String = switch render.pointee.spatialBypass {
        case .processed: "processed"
        case .off: "bypassed-request"
        case .mono: "bypassed-mono"
        case .route: "bypassed-route"
        case .unavailable: "bypassed-profile (no measured BRIR set: a resource that fails its checksum or a stage that could not be built)"
        }
        return "spatial.gate=\(gate) nonfinite=\(render.pointee.invalid + spatial.rejected)\n" + spatial.description
    }
    private let input: AUAudioUnitBus
    private let output: AUAudioUnitBus
    private lazy var inputArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [input])
    private lazy var outputArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [output])

    struct Pending: Sendable {
        /// Clamped, and flat while off.
        var equaliser = EqualiserBands.Gains(repeating: 0)
        var crossfeed = false
        var widen = false
        var mono = false
        var spatialRequested = false
        var spatialRouteEligible = false
        /// The listening candidate; only Sound Lab changes it, and the Spatialize stereo switch turns on E.
        var spatialCandidate = "externalizedStereo"
        /// The measured BRIR set the stage is built for; only Sound Lab changes it.
        var spatialProfile = "d1"
        /// The acoustic room the stage is built for, as `depth+late`; only Sound Lab changes it.
        var spatialAcoustic = "measured+full"
        /// The Enhanced pipeline: version 3 by default, or the version 2 reference the laboratory compares it with.
        /// Only Sound Lab changes it, and it never selects another candidate.
        var spatialEnhanced = "v3"
        /// Laboratory-only ablations of Enhanced V3's protections and mechanisms, comma-separated. Empty in the
        /// shipped profile, and nothing in the app writes it outside Sound Lab.
        var spatialAblations = ""
        /// From -1, the left side alone, to 1, the right.
        var balance: Float = 0
        /// Bumped by a seek or a load, as Windows resets its output then.
        var resets: UInt64 = 0
    }

    /// The render thread's own: written elsewhere only while the unit is not rendering.
    private struct Render {
        var rate = 0.0
        var resets: UInt64 = 0
        var equaliser = Equaliser()
        var stereo = Stereo()
        var limiter = Limiter()
        var spatial: SpatializeStereoR7Stage?
        var invalid: UInt64 = 0
        var callbacks: UInt64 = 0
        var elapsedTicks: UInt64 = 0
        var worstTicks: UInt64 = 0
        var lastFrames = 0
        var deferredSettings: UInt64 = 0
        var spatialEnabled = false
        var spatialBypass = SpatialBypass.off
        var spatialBalance: Float = 0
        /// The Enhanced pipeline the stage was built for, and the laboratory's ablations, so a change rebuilds it.
        var enhanced = "v3"
        var ablations = ""
        /// The input is pulled into these, one channel after the other, `capacity` frames each.
        var samples: UnsafeMutablePointer<Float>?
        var capacity = 0
        let pulled = AudioBufferList.allocate(maximumBuffers: 2)

        mutating func take(_ wanted: Pending) {
            equaliser.target = wanted.equaliser
            spatialEnabled = wanted.spatialRequested && wanted.spatialRouteEligible && !wanted.mono && spatial != nil
            spatialBypass = if !wanted.spatialRequested {
                .off
            } else if wanted.mono {
                .mono
            } else if !wanted.spatialRouteEligible {
                .route
            } else {
                // The gate is the stage itself: no measured set that fails its checksum, and no stage that could not
                // be built, is ever reported as processing. The set's own name is not a reason to bypass it.
                spatial == nil ? .unavailable : .processed
            }
            spatial?.setCandidate(SpatializeStereoR7Stage.Candidate(rawValue: wanted.spatialCandidate) ?? .trueStereo)
            // Version 3 takes the laboratory's strategy live, on its next block; a switch between it and the version 2
            // reference needs no new stage, and neither changes which candidate is heard.
            spatial?.setEnhancedStrategy(
                HybridEnhancedV3Configuration.Strategy(rawValue: wanted.spatialEnhanced) ?? .reference
            )
            spatialBalance = wanted.balance
            // Alternative headphone effects are suspended, not overwritten, while the fixed scene renders.
            if spatialEnabled {
                (stereo.crossfeed, stereo.widen, stereo.mono, stereo.balance) = (false, false, false, 0)
            } else {
                (stereo.crossfeed, stereo.widen, stereo.mono, stereo.balance) = (wanted.crossfeed, wanted.widen, wanted.mono, wanted.balance)
            }
            if wanted.resets != resets {
                resets = wanted.resets
                // What follows a seek or load starts from no limiting, and with no lows of what came before.
                limiter.limiting = 0
                stereo.reset()
                spatial?.reset()
            }
        }

        mutating func process(_ left: UnsafeMutableBufferPointer<Float>, _ right: UnsafeMutableBufferPointer<Float>) {
            // Sanitize before any recursive filter, including the OFF path. Valid input remains bit-identical.
            for i in 0..<left.count {
                if !left[i].isFinite { left[i] = 0; invalid &+= 1 }
                if !right[i].isFinite { right[i] = 0; invalid &+= 1 }
            }
            equaliser.process(left, right, rate: rate)
            for i in 0..<left.count {
                if !left[i].isFinite { left[i] = 0; invalid &+= 1 }
                if !right[i].isFinite { right[i] = 0; invalid &+= 1 }
            }
            if let samples, let spatial {
                let rawL = samples + capacity * 2
                let rawR = samples + capacity * 3
                for frame in 0..<left.count { rawL[frame] = left[frame]; rawR[frame] = right[frame] }
                stereo.process(left, right, rate: rate)
                if let l = left.baseAddress, let r = right.baseAddress {
                    spatial.process(rawLeft: rawL, rawRight: rawR, dryLeft: l, dryRight: r,
                                    count: left.count, enabled: spatialEnabled, targetBalance: spatialBalance)
                }
            } else {
                stereo.process(left, right, rate: rate)
            }
            // One existing stereo-linked limiter, never two in series. No new transport/lookahead latency.
            limiter.process(left, right, rate: rate)
        }
    }

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        input = try AUAudioUnitBus(format: format)
        output = try AUAudioUnitBus(format: format)
        render.initialize(to: Render())
        pending.initialize(to: Pending())
        published.initialize(to: SpatialSnapshot())
        try super.init(componentDescription: componentDescription, options: options)
    }

    deinit {
        render.pointee.samples?.deallocate()
        free(render.pointee.pulled.unsafeMutablePointer)
        render.deinitialize(count: 1)
        render.deallocate()
        pending.deinitialize(count: 1)
        pending.deallocate()
        published.deinitialize(count: 1)
        published.deallocate()
    }

    var wanted: Pending {
        lock.enterControl()
        defer { lock.leave() }
        return pending.pointee
    }

    func change(_ body: (inout Pending) -> Void) {
        lock.enterControl()
        defer { lock.leave() }
        body(&pending.pointee)
    }

    // Only changed while resources are allocated off the render thread; constant across ON/OFF.
    private var declaredLatency: TimeInterval = 0
    override var latency: TimeInterval { declaredLatency }
    override var tailTime: TimeInterval { latency + 0.15 }

    override var inputBusses: AUAudioUnitBusArray { inputArray }
    override var outputBusses: AUAudioUnitBusArray { outputArray }

    override func allocateRenderResources() throws {
        // The render block works on two independent Float32 planes, never an interleaved or mono list.
        // Refuse an incompatible negotiation rather than silently copying only one channel.
        guard input.format.commonFormat == .pcmFormatFloat32, output.format.commonFormat == .pcmFormatFloat32,
              !input.format.isInterleaved, !output.format.isInterleaved,
              input.format.channelCount == 2, output.format.channelCount == 2,
              input.format.sampleRate > 0, input.format.sampleRate == output.format.sampleRate else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        try super.allocateRenderResources()
        let frames = Int(maximumFramesToRender)
        if frames > render.pointee.capacity {
            render.pointee.samples?.deallocate()
            render.pointee.samples = .allocate(capacity: frames * 4)
            render.pointee.capacity = frames
        }
        // A new set and room are built here, on the control thread that allocates these resources, never in the render
        // callback: the engine is stopped while that happens and starts again after.
        let profile = BRIRSetID(rawValue: pending.pointee.spatialProfile) ?? .d1
        let acoustic = AcousticConfiguration(rawValue: pending.pointee.spatialAcoustic)
        if render.pointee.rate != output.format.sampleRate || render.pointee.spatial?.profile != profile
            || render.pointee.spatial?.configuration != acoustic
            || render.pointee.enhanced != pending.pointee.spatialEnhanced
            || render.pointee.ablations != pending.pointee.spatialAblations {
            let candidate = SpatializeStereoR7Stage.Candidate(rawValue: pending.pointee.spatialCandidate) ?? .trueStereo
            // Enhanced V3's configuration is built here, on the thread that allocates these resources: its kernels,
            // its bank, its backends and its FFT plans are all prepared before the first render block.
            var enhancedConfiguration = HybridEnhancedV3Configuration()
            enhancedConfiguration.strategy = HybridEnhancedV3Configuration.Strategy(
                rawValue: pending.pointee.spatialEnhanced
            ) ?? .full
            enhancedConfiguration.ablation = HybridEnhancedV3Configuration.Ablation.set(
                pending.pointee.spatialAblations
            )
            render.pointee.spatial = SpatializeStereoR7Stage(
                candidate: candidate, profile: profile, configuration: acoustic, rate: output.format.sampleRate,
                maximumFrames: frames, enhancedV3Configuration: enhancedConfiguration
            )
            render.pointee.enhanced = pending.pointee.spatialEnhanced
            render.pointee.ablations = pending.pointee.spatialAblations
        }
        declaredLatency = Double(render.pointee.spatial?.latencyFrames ?? 0) / output.format.sampleRate
        render.pointee.rate = output.format.sampleRate
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let (render, pending, lock, published) = (render, pending, lock, published)
        return { _, timestamp, frameCount, _, outputData, _, pullInput in
            guard let pullInput else { return kAudioUnitErr_NoConnection }
            let frames = Int(frameCount)
            let capacity = render.pointee.capacity
            guard frames <= capacity, let samples = render.pointee.samples else { return kAudioUnitErr_TooManyFramesToProcess }
            let out = UnsafeMutableAudioBufferListPointer(outputData)
            guard out.count == 2, out[0].mNumberChannels == 1, out[1].mNumberChannels == 1 else { return kAudioUnitErr_FormatNotSupported }
            let pulled = render.pointee.pulled
            for index in pulled.indices {
                pulled[index] = AudioBuffer(mNumberChannels: 1, mDataByteSize: frameCount * 4, mData: samples + index * capacity)
            }
            var flags = AudioUnitRenderActionFlags()
            let status = pullInput(&flags, timestamp, frameCount, 0, pulled.unsafeMutablePointer)
            guard status == noErr else { return status }
            // Into the output's own buffers, or, where it has none, handed ours.
            for index in out.indices where index < pulled.count {
                if let into = out[index].mData, let from = pulled[index].mData, into != from {
                    into.copyMemory(from: from, byteCount: Int(pulled[index].mDataByteSize))
                } else if out[index].mData == nil {
                    out[index].mData = pulled[index].mData
                }
                out[index].mDataByteSize = pulled[index].mDataByteSize
            }
            if lock.tryEnter() {
                let wanted = pending.pointee
                lock.leave()
                render.pointee.take(wanted)
            } else {
                render.pointee.deferredSettings &+= 1
            }
            guard out.count == 2, let left = out[0].mData, let right = out[1].mData else { return noErr }
            let began = mach_absolute_time()
            render.pointee.process(
                UnsafeMutableBufferPointer(start: left.assumingMemoryBound(to: Float.self), count: frames),
                UnsafeMutableBufferPointer(start: right.assumingMemoryBound(to: Float.self), count: frames)
            )
            let ticks = mach_absolute_time() - began
            render.pointee.callbacks &+= 1
            render.pointee.elapsedTicks &+= ticks
            render.pointee.worstTicks = max(render.pointee.worstTicks, ticks)
            if lock.tryEnter() {
                let spatial = render.pointee.spatial
                published.pointee = SpatialSnapshot(rate: render.pointee.rate, wet: spatial?.wetFrames ?? 0,
                    dry: spatial?.dryFrames ?? 0, invalid: render.pointee.invalid + (spatial?.rejected ?? 0),
                    mix: render.pointee.spatialEnabled ? 1 : 0, peak: spatial?.peak ?? 0, taps: spatial?.filterLength ?? 0,
                    latencyFrames: spatial?.latencyFrames ?? 0, callbacks: render.pointee.callbacks,
                    elapsedTicks: render.pointee.elapsedTicks, worstTicks: render.pointee.worstTicks, frames: frames,
                    deferredSettings: render.pointee.deferredSettings, limiting: render.pointee.limiter.limiting)
                lock.leave()
            }
            return noErr
        }
    }
}
