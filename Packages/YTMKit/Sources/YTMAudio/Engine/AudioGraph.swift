import AVFoundation

/// Sample-exact gains and fades are applied to the buffers before scheduling, so one player is enough.
/// The mixer smooths every volume change over about 25 ms, so pausing and muting never click.
final class AudioGraph {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    private let mixer = AVAudioMixerNode()
    private lazy var varispeed = AVAudioUnitVarispeed()
    private lazy var sound = AVAudioUnitEffect(audioComponentDescription: SoundUnit.component)
    private(set) var playerFormat: AVAudioFormat?
    private var level: Float = 1
    private var silenced = false
    private var speed = 1.0
    let diagnosticMode: AudioDiagnosticGraph

    /// Renders into `offlineFormat` on demand rather than to the device, for tests.
    init(offlineFormat: AVAudioFormat? = nil, diagnosticMode: AudioDiagnosticGraph = .standard) {
        self.diagnosticMode = diagnosticMode
        if let offlineFormat {
            try? engine.enableManualRenderingMode(.offline, format: offlineFormat, maximumFrameCount: 4_096)
        }
        engine.attach(player)
        if diagnosticMode != .minimal {
            engine.attach(mixer)
            engine.attach(varispeed)
            if diagnosticMode != .withoutSound { engine.attach(sound) }
        }
        connectOutput()
    }

    /// Call again after the output device changes.
    func connectOutput() {
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 48_000, channels: 2)
        // Plain nodes at a standard format: the engine has no reason to refuse. At 1x the varispeed stays out of the
        // path, so the sound is exactly the decoder's.
        if diagnosticMode == .minimal {
            _ = connect(engine.mainMixerNode, to: engine.outputNode, format: format)
            return
        }
        let destination: AVAudioNode = diagnosticMode == .withoutSound ? engine.outputNode : sound
        if speed == 1 {
            _ = connect(mixer, to: destination, format: format)
        } else {
            _ = connect(mixer, to: varispeed, format: format)
            _ = connect(varispeed, to: destination, format: format)
        }
        if diagnosticMode != .withoutSound { _ = connect(sound, to: engine.outputNode, format: format) }
    }

    /// The player must be stopped, so a change of rate leaves a short gap. False if the engine refused.
    func connectPlayer(_ format: AVAudioFormat) -> Bool {
        let destination = diagnosticMode == .minimal ? engine.mainMixerNode : mixer
        guard connect(player, to: destination, format: format) else { return false }
        playerFormat = format
        return true
    }

    /// iOS 26 has only the raising form. It is safe with what arrives here, standard float stereo at a positive rate,
    /// but raises if anything other than a mixer input changes while the engine runs.
    private func connect(_ node: AVAudioNode, to next: AVAudioNode, format: AVAudioFormat?) -> Bool {
        guard #available(iOS 27, *) else {
            // After a device change the engine may already have been restarted; the seek that follows starts it again.
            if engine.isRunning, !(next is AVAudioMixerNode) { engine.stop() }
            engine.connect(node, to: next, fromBus: 0, toBus: 0, format: format)
            return true
        }
        return (try? engine.connectNode(node, to: next, fromBus: 0, toBus: 0, format: format)) != nil
    }

    /// False if the player refused. On iOS 26, play() raises unless the player is connected and the engine running;
    /// the engine can stop between `start` and here when the system takes the output.
    func play() -> Bool {
        guard #available(iOS 27, *) else {
            guard engine.isRunning else { return false }
            player.play()
            return true
        }
        return (try? player.playAudio()) != nil
    }

    func start() -> Bool {
        guard !engine.isRunning else { return true }
        engine.prepare()
        do {
            try engine.start()
            return true
        } catch {
            let failure = error as NSError
            AudioDiagnostics.record("Engine start failed domain=\(failure.domain) code=\(failure.code)")
            return false
        }
    }

    /// 0 muted, 1 otherwise.
    func setLevel(_ level: Float) {
        self.level = level
        applyVolume()
    }

    func setSilenced(_ silenced: Bool) {
        self.silenced = silenced
        applyVolume()
    }

    /// Glides to the new gains; off, it glides to flat and rings out before resting.
    func setEqualiser(enabled: Bool, gains: [Float]) {
        let gains = enabled && diagnosticMode != .neutral ? EqualiserBands.clamped(gains) : EqualiserBands.Gains(repeating: 0)
        unit?.change { $0.equaliser = gains }
    }

    /// Balance from -1, the left side alone, to 1, the right. Each change ramps in over 50 ms.
    func setStereo(crossfeed: Bool, widen: Bool, mono: Bool, balance: Float) {
        let balance = min(max(balance, -1), 1)
        if diagnosticMode == .neutral {
            unit?.change { ($0.crossfeed, $0.widen, $0.mono, $0.balance) = (false, false, false, 0) }
        } else {
            unit?.change { ($0.crossfeed, $0.widen, $0.mono, $0.balance) = (crossfeed, widen, mono, balance) }
        }
    }

    /// True if the varispeed joined or left the path, which stops the engine to reconnect it.
    func setSpeed(_ speed: Double) -> Bool {
        // The minimal comparison is offered only at 1x; it has no temporal-processing node.
        guard diagnosticMode != .minimal else { return false }
        let rewired = (speed == 1) != (self.speed == 1)
        self.speed = speed
        varispeed.rate = Float(speed)
        guard rewired else { return false }
        engine.stop()
        connectOutput()
        return true
    }

    func setSpatializeStereo(_ requested: Bool) {
        unit?.change { $0.spatialRequested = requested && diagnosticMode == .standard }
        updateSpatialRoute()
    }

    func setSpatialCandidate(_ candidate: String) {
        unit?.change { $0.spatialCandidate = candidate }
    }

    /// The unit builds its stage for the set when it next allocates its render resources, so the caller stops the
    /// engine around this and starts it again; nothing is allocated or freed in the render callback.
    func setSpatialProfile(_ profile: String) {
        unit?.change { $0.spatialProfile = profile }
    }

    /// The same for the acoustic room, whose filters are prepared before the stage is built.
    func setSpatialAcoustic(_ acoustic: String) {
        unit?.change { $0.spatialAcoustic = acoustic }
    }

    /// The Enhanced pipeline, only from Sound Lab: version 3, or the version 2 reference it is compared with. It is
    /// taken on the render thread's next block, with no rebuild; the candidate is unchanged.
    func setSpatialEnhanced(_ strategy: String) {
        unit?.change { $0.spatialEnhanced = strategy }
    }

    /// The laboratory's ablations of Enhanced's protections and mechanisms, comma-separated. Only Sound Lab writes it;
    /// it rebuilds the stage, as a set change does, because the protections are built with it.
    func setSpatialAblations(_ ablations: String) {
        unit?.change { $0.spatialAblations = ablations }
    }

    /// Output types, never device names or isSpatialAudioEnabled. Unknown/USB routes are conservatively bypassed.
    func updateSpatialRoute() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        let eligible = !outputs.isEmpty && session.outputNumberOfChannels == 2 && outputs.allSatisfy {
            $0.portType == .headphones || $0.portType == .bluetoothA2DP
        }
        unit?.change { $0.spatialRouteEligible = eligible && diagnosticMode == .standard }
        #else
        // Only the explicit offline graph can opt into this laboratory route on macOS.
        unit?.change { $0.spatialRouteEligible = engine.isInManualRenderingMode && diagnosticMode == .standard }
        #endif
    }

    var spatialDescription: String { unit?.spatialDescription ?? "spatial.state=bypassed (diagnostic graph)" }
    var spatialProcessingLatency: TimeInterval { unit?.latency ?? 0 }
    var spatialProcessingTail: TimeInterval { unit?.tailTime ?? 0 }
    /// SoundUnit's one common DSP delay. Hardware latency is not included or subtracted again here.
    var processingLatency: TimeInterval { unit?.latency ?? 0 }
    var processingTail: TimeInterval { unit?.tailTime ?? 0 }

    /// For a seek or a load.
    func resetSound() {
        unit?.change { $0.resets &+= 1 }
    }

    func adoptSettings(of old: AudioGraph) {
        setLevel(old.level)
        if let wanted = old.unit?.wanted { unit?.change { $0 = wanted } }
        _ = setSpeed(old.speed)
    }

    /// The host time is nil when the device gives none.
    func renderedSample() -> (sample: Int64, hostTime: UInt64?)? {
        guard let nodeTime = player.lastRenderTime, let time = player.playerTime(forNodeTime: nodeTime) else { return nil }
        // playerTime is the upstream render timeline, not the output's delayed musical arrival.
        let delay = Int64((processingLatency * time.sampleRate * speed).rounded())
        return (max(0, time.sampleTime - delay), nodeTime.isHostTimeValid ? nodeTime.hostTime : nil)
    }

    /// Always ours, as the component is registered to it.
    private var unit: SoundUnit? {
        guard diagnosticMode != .minimal, diagnosticMode != .withoutSound else { return nil }
        guard #available(iOS 27, macOS 27, *) else { return sound.auAudioUnit as? SoundUnit }
        return sound.withAUAudioUnit { copy $0 } as? SoundUnit
    }

    private func applyVolume() {
        let destination = diagnosticMode == .minimal ? engine.mainMixerNode : mixer
        destination.outputVolume = silenced ? 0 : level
    }
}
