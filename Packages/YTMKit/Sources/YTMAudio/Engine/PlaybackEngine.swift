import AVFoundation

/// Runs on its own serial queue, never the main actor, and keeps only a few seconds of sound in memory.
actor PlaybackEngine {
    /// Stamped with the `play` or `stop` it follows, so the player can drop stale events.
    struct Stamped: Sendable {
        let session: UInt64
        let event: AudioEvent
    }

    enum Output: Sendable {
        case device
        case offline(sampleRate: Double)
    }

    nonisolated let clock = PlaybackClock()
    nonisolated let queue = DispatchSerialQueue(label: "Lily.audio", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    static let bufferSeconds = 0.5
    static let aheadSeconds = 3.5
    /// Long enough for the mixer's volume ramp to reach silence.
    static let pauseRamp = DispatchTimeInterval.milliseconds(60)
    /// After this long with nothing playing, the output stops so the device can sleep.
    static let idleAfter = DispatchTimeInterval.seconds(30)
    /// The fade-in after a start, seek or stall: about one device callback.
    static let fadeInSeconds = 0.01

    /// Made on the engine's queue at first use, as both reach for the system.
    lazy var graph = makeGraph()
    lazy var cache = AudioCache(cacheLocation)
    private let output: Output
    var diagnosticMode = AudioDiagnosticGraph.standard
    private let cacheLocation: AudioCache.Location
    let source: any ByteSource
    let events: AsyncStream<Stamped>.Continuation
    private var observers: [any NSObjectProtocol] = []

    var session: UInt64 = 0
    var heard: Track?
    /// The one heard, or the next once it follows on the same player.
    var producing: Track?
    var next: Track?
    var warmed: Warmed?
    /// The level items are normalised to, a gain on YouTube's reference loudness (0.5 is 6 dB under); nil for none.
    var normalise: Float? = 1
    var pauseOnUnplug = true
    /// How `next` follows the item heard.
    var nextTransition = Transition.gapless
    var plan: FadePlan?
    var fade: Fade?
    /// The item heard has ended, and the next is still opening.
    var awaitingNext = false

    /// Oldest first.
    var scheduled: [Scheduled] = []
    var aheadFrames = 0
    /// Frames scheduled since the player last started, its timeline.
    var playerFrames: Int64 = 0
    /// Bumped as the player or the output stops, so completions of its old buffers are ignored.
    var generation = 0
    var playerRunning = false
    var fadeInNext = true
    var paused = false
    var buffering = false
    /// Bumped by every pause and resume, so a stale delayed stop does nothing.
    var pauseToken = 0

    struct Scheduled {
        let track: Track
        /// The item frame of its first frame.
        let first: Int64
        let frames: Int
        /// Frames of the item its sound moves on for each frame played: 1 but through a blended tempo.
        var tempo: Double = 1
        /// Its first frame on the player's timeline.
        var start: Int64 = 0
    }

    init(output: Output, source: any ByteSource, cache: AudioCache.Location, events: AsyncStream<Stamped>.Continuation) {
        self.output = output
        self.source = source
        cacheLocation = cache
        self.events = events
    }

    private func makeGraph() -> AudioGraph {
        guard case .offline(let rate) = output else { return AudioGraph(diagnosticMode: diagnosticMode) }
        return AudioGraph(offlineFormat: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2), diagnosticMode: diagnosticMode)
    }

    /// Runs `operation` on the engine's queue, in the order sent.
    nonisolated func send(_ operation: @escaping @Sendable (isolated PlaybackEngine) -> Void) {
        queue.async { self.assumeIsolated(operation) }
    }

    func emit(_ event: AudioEvent) {
        switch event {
        case .buffering(let waiting): AudioDiagnostics.record("buffering=\(waiting) generation=\(generation)")
        case .advanced: AudioDiagnostics.record("handover generation=\(generation)")
        case .started: AudioDiagnostics.record("started generation=\(generation)")
        case .failed: AudioDiagnostics.record("audio failure generation=\(generation)")
        case .finished: AudioDiagnostics.record("finished generation=\(generation)")
        default: break
        }
        events.yield(Stamped(session: session, event: event))
    }

    // MARK: Commands

    func play(_ item: AudioItem, from seconds: Double, paused: Bool, session: UInt64) {
        self.session = session
        observeOutputChanges()
        clear()
        self.paused = paused
        graph.setSilenced(paused)
        // As a pause does, so iOS stops counting a song loaded paused as playing.
        if paused { stopOutput() }
        guard let track = open(item, at: seconds, announcingStart: true) else { return }
        // Sent after the download's first job, so the output wakes while the first range is in flight, not after it.
        if !paused { send { _ = $0.graph.start() } }
        heard = track
        producing = track
        clock.pin(seconds, since: nil)
        describeHeard()
        // Said again for the new item, as the player drops what came before it.
        buffering = false
        updateBuffering()
    }

    func setNext(_ item: AudioItem?, _ transition: Transition, session: UInt64) {
        guard session == self.session, heard != nil else { return }
        dropNext()
        next = item.flatMap { open($0, at: 0, announcingStart: false) }
        nextTransition = transition
        // The item heard ended waiting for the next, which is gone.
        if next == nil, awaitingNext {
            awaitingNext = false
            finish()
        }
    }

    func seek(to seconds: Double, session: UInt64) {
        guard session == self.session, let heard else { return }
        // A seek lands in the item heard, so a next that already follows it is dropped; the controller queues it again.
        if let switched = producing, switched !== heard {
            keepWarm(switched)
            emit(.nextDropped)
        }
        producing = heard
        fade = nil
        plan = nil
        awaitingNext = false
        heard.seek(to: max(seconds, 0))
        clock.pin(max(seconds, 0), since: nil)
        restartPlayer()
    }

    func pause() {
        paused = true
        pauseToken += 1
        let token = pauseToken
        graph.setSilenced(true)
        queue.asyncAfter(deadline: .now() + Self.pauseRamp) { [self] in
            assumeIsolated { engine in
                guard engine.paused, engine.pauseToken == token else { return }
                // iOS counts a running output as playing, so a second AirPods squeeze would pause again. Between
                // songs it waits, as a stopped output lets iOS suspend the app mid-fetch.
                if engine.heard == nil { engine.stopOutputWhenIdle() } else { engine.stopOutput() }
            }
        }
        updateBuffering()
    }

    func resume() {
        paused = false
        pauseToken += 1
        graph.setSilenced(false)
        if heard != nil, !graph.engine.isRunning {
            // The output stopped while paused, idle or interrupted and took the player's schedule with it, so it is
            // remade from where the sound stopped.
            seek(to: clock.position(), session: session)
            // Awake while bytes not yet fetched arrive, as `play` does.
            _ = graph.start()
        } else if !scheduled.isEmpty, !playerRunning {
            startPlayer()
        }
        updateBuffering()
    }

    /// `keepingOutput` for a change of song: a stopped output lets iOS suspend the app in the background while it
    /// fetches that song.
    func stop(session: UInt64, keepingOutput: Bool = false) {
        self.session = session
        clear()
        clock.pin(0, since: nil)
        describeHeard()
        updateBuffering()
        if !keepingOutput { stopOutputWhenIdle() }
    }

    func setLevel(_ level: Float) {
        graph.setLevel(level)
    }

    func setEqualiser(enabled: Bool, gains: [Float]) {
        graph.setEqualiser(enabled: enabled, gains: gains)
    }

    func setStereo(crossfeed: Bool, widen: Bool, mono: Bool, balance: Float) {
        graph.setStereo(crossfeed: crossfeed, widen: widen, mono: mono, balance: balance)
    }

    /// Between two speeds other than 1x the change is live; to or from 1x the output is reconnected, so the sound
    /// carries on from where it was, as after a device change. Paused, `resume` does that.
    func setSpeed(_ speed: Double) {
        clock.setSpeed(speed)
        guard graph.setSpeed(speed) else { return }
        // The rewiring stopped the output, whose flushed schedule mustn't count as played.
        stopOutput()
        guard heard != nil, !paused else { return }
        seek(to: clock.position(), session: session)
    }

    /// The stage is built for the measured set, so a change restarts the output as a device change does: the sound
    /// carries on from the same position, after a short gap. A candidate change never restarts anything.
    func setSpatialProfile(_ profile: String) {
        graph.setSpatialProfile(profile)
        guard heard != nil, !paused else { return }
        let position = clock.position()
        AudioDiagnostics.record("spatialProfile=\(profile) restart at musicalPosition=\(position)")
        // Stopping is what lets the unit build the new set: it allocates its resources again when the output starts.
        graph.engine.stop()
        seek(to: position, session: session)
    }

    /// The room is prepared into the filters themselves, so a change restarts the output as a device change does: the
    /// sound carries on from the same position, after a short gap. A candidate change never restarts anything.
    func setSpatialAcoustic(_ acoustic: String) {
        graph.setSpatialAcoustic(acoustic)
        guard heard != nil, !paused else { return }
        let position = clock.position()
        AudioDiagnostics.record("spatialAcoustic=\(acoustic) restart at musicalPosition=\(position)")
        graph.engine.stop()
        seek(to: position, session: session)
    }

    /// Sound Lab only: which Enhanced pipeline runs. It is taken live, on the render thread's next block, so the
    /// comparison never restarts the song; the strategy's own state reset happens inside the stage.
    func setSpatialEnhanced(_ strategy: String) {
        graph.setSpatialEnhanced(strategy)
        AudioDiagnostics.record("spatialEnhanced=\(strategy) applied live")
    }

    /// Sound Lab only: the ablations are built into the stage, so a change restarts the output as a set change does
    /// and the song carries on from the same position.
    func setSpatialAblations(_ ablations: String) {
        graph.setSpatialAblations(ablations)
        guard heard != nil, !paused else { return }
        let position = clock.position()
        AudioDiagnostics.record("spatialEnhancedAblations=\(ablations) restart at musicalPosition=\(position)")
        graph.engine.stop()
        seek(to: position, session: session)
    }

    func cacheSize() -> Int64 {
        cache.size()
    }

    func clearCache() {
        cache.clear()
    }

    /// For after a media services reset, when the old graph no longer reaches the device. Drops anything playing; the
    /// mute, sound settings and speed carry over.
    func rebuildGraph() {
        AudioDiagnostics.record("rebuildGraph variant=\(diagnosticMode.rawValue)")
        clear()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        let old = graph
        old.engine.stop()
        graph = makeGraph()
        graph.adoptSettings(of: old)
    }

    func shutDown() {
        clear()
        warmed?.task.cancel()
        warmed = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        graph.engine.stop()
        events.finish()
    }

    // MARK: Output

    /// A device change stops the engine, so it reconnects at the new format and carries on.
    private func observeOutputChanges() {
        guard observers.isEmpty else { return }
        observers = [
            NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: graph.engine, queue: nil
            ) { [weak self] _ in
                self?.send { $0.outputChanged() }
            },
        ]
        #if os(iOS)
        // Straight to the engine's queue, not through the main actor's, so the pause lands before, or close
        // behind, a device change restarting the sound on the speaker.
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(), queue: nil
        ) { [weak self] notification in
            let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init)
            self?.send {
                $0.graph.updateSpatialRoute()
                if reason == .oldDeviceUnavailable { $0.unplugged() }
            }
        })
        #endif
    }

    /// Ahead of the controller, whose own pause still follows with the toast.
    private func unplugged() {
        guard pauseOnUnplug, !paused, heard != nil else { return }
        pause()
    }

    private func outputChanged() {
        AudioDiagnostics.record("engineConfigurationChange; reconnecting at musicalPosition=\(clock.position())")
        graph.connectOutput()
        guard heard != nil else { return }
        seek(to: clock.position(), session: session)
    }

    func stopOutputWhenIdle() {
        let generation = generation
        queue.asyncAfter(deadline: .now() + Self.idleAfter) { [self] in
            assumeIsolated { engine in
                let stopped = engine.heard == nil && engine.generation == generation
                guard engine.paused || stopped else { return }
                engine.stopOutput()
            }
        }
    }

    /// The stop reports the whole schedule as played, so its completions are ignored.
    private func stopOutput() {
        generation += 1
        playerRunning = false
        clock.hold()
        graph.engine.stop()
    }
}
