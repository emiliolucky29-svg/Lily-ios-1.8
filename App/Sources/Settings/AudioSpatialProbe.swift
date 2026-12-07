import AVFoundation
import Foundation
import YTMAudio
import YTMPlayback

/// The three-route comparison. It lives beside the A–D test in `AudioDiagnosticSession`, so both share one report and
/// one store, and it owns the two alternative outputs: at most one of them plays at a time, and neither plays beside
/// the production engine.
///
/// Every answer is the user's impression. Nothing here reads a spatial mode, and no step claims to.
@MainActor @Observable final class AudioSpatialProbe {
    enum Route: String, CaseIterable, Identifiable, Sendable {
        case current
        case renderer
        case reference

        var id: String { rawValue }

        var title: String {
            switch self {
            case .current: "Current playback"
            case .renderer: "Native audio renderer"
            case .reference: "Apple reference player"
            }
        }

        var detail: String {
            switch self {
            case .current: "Lily's own AV Audio Engine, as you normally hear it."
            case .renderer: "AVSampleBufferAudioRenderer, given PCM, with stereo spatialisation allowed."
            case .reference: "AVPlayer, playing the same stereo reference from a file."
            }
        }

        var symbol: String {
            switch self {
            case .current: "waveform"
            case .renderer: "square.stack.3d.up"
            case .reference: "play.rectangle"
            }
        }

        /// The name the report uses: stable, and no device or song identity.
        var evidenceName: String { rawValue }
    }

    enum Step: Equatable, Sendable {
        case choose
        case test(route: Route, check: SpatialCheck)
        case results
    }

    var step = Step.choose
    /// Chosen but not yet confirmed: only `advance` writes it to the answers.
    var selection: SpatialAnswer?
    var warning: String?
    private(set) var active: Route?
    private(set) var answers: [Route: [SpatialCheck: SpatialAnswer]] = [:]
    /// Routes whose Off reference was acknowledged.
    private(set) var references: Set<Route> = []
    /// The line under the illustration: what the route being tested is doing right now.
    private(set) var live = ""
    /// What the production player was doing when a route took over, for the report.
    private(set) var productionNote = "not read"
    /// The lock screen's moving cover is stopped with the production engine, and given back after.
    private(set) var motionSuspended = false
    /// What each alternative route reported while it was playing, kept before it was stopped, as a stopped renderer
    /// reports nothing: a report captured afterwards showed `framesEnqueued=0` and `presentationSeconds=0` although
    /// the route had been heard.
    private(set) var captured: [Route: String] = [:]

    @ObservationIgnored let renderer = SpatialProbeRenderer()
    @ObservationIgnored let reference = SpatialProbeReferencePlayer()
    @ObservationIgnored private var resumeAfter: (track: String?, wasPlaying: Bool)?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private var lastRecord = ""

    var hasAnswers: Bool { !answers.isEmpty }

    var isInProgress: Bool {
        if case .choose = step { return active != nil || hasAnswers }
        return true
    }

    /// A moving cover is an AVPlayer of its own. It is stopped while a route other than current playback plays, so no
    /// second player decodes beside the one being measured.
    var pausesArtwork: Bool { active != nil && active != .current }

    func answer(_ check: SpatialCheck, for route: Route) -> SpatialAnswer? {
        answers[route]?[check]
    }

    /// Starts a route. The production player is paused first, and resumed by `end` or `finishRoute` if it was playing;
    /// its position is never touched, so resuming carries on where it was.
    @discardableResult
    func begin(_ route: Route, _ player: PlayerController) -> Bool {
        stopActive()
        guard player.current != nil else {
            warning = "Play a song in Lily first, then come back and start a route."
            return false
        }
        if route == .current {
            guard player.isPlaying else {
                warning = "Press play in Lily, then start the route again."
                return false
            }
            productionNote = "playing, as the route under test"
        } else {
            resumeAfter = (player.current?.id, player.isPlaying)
            if player.isPlaying { player.togglePlayPause() }
            // The engine stops with its own pause, and the lock screen's cover stops with it, so only one route
            // decodes audio while the comparison runs; both come back in `resumeProduction`.
            player.suspendMotionArtwork()
            motionSuspended = true
            productionNote = resumeAfter?.wasPlaying == true
                ? "engine paused, position kept, cover stopped; resumed after"
                : "already paused, cover stopped"
        }
        do {
            switch route {
            case .current:
                break
            case .renderer:
                try renderer.start()
            case .reference:
                try reference.start()
            }
        } catch {
            warning = "\(route.title) couldn't start: \(describe(error))"
            resumeProduction(player)
            return false
        }
        active = route
        warning = nil
        selection = nil
        step = .test(route: route, check: .off)
        record("route \(route.evidenceName) started; \(productionNote)")
        startLive(route, player)
        return true
    }

    /// Off is the reference only: acknowledging it records nothing spatial.
    func referenceReady() {
        guard case .test(let route, .off) = step else { return }
        references.insert(route)
        selection = nil
        step = .test(route: route, check: .fixed)
        record("route \(route.evidenceName) stereo reference acknowledged; answering Fixed next")
    }

    /// Provisional until `advance` confirms it: a mistaken tap is not an answer.
    func select(_ answer: SpatialAnswer) {
        guard case .test(let route, let check) = step, check != .off else { return }
        selection = answer
        record("provisional selection \(route.evidenceName) \(check.answerTitle): \(answer.title); not yet confirmed")
    }

    func advance(_ player: PlayerController) {
        guard case .test(let route, let check) = step, check != .off, let answer = selection else { return }
        answers[route, default: [:]][check] = answer
        record("confirmed answer \(route.evidenceName) \(check.answerTitle): \(answer.title)")
        warning = nil
        if check == .fixed {
            selection = nil
            step = .test(route: route, check: .tracked)
        } else {
            finishRoute(player)
        }
    }

    /// Back keeps the answers already confirmed; the step before shows the Fixed answer it stored.
    func back(_ player: PlayerController) {
        guard case .test(let route, let check) = step else {
            step = .choose
            return
        }
        switch check {
        case .off:
            finishRoute(player)
        case .fixed:
            selection = nil
            step = .test(route: route, check: .off)
        case .tracked:
            selection = answers[route]?[.fixed]
            step = .test(route: route, check: .fixed)
        }
        warning = nil
    }

    func showResults() {
        stopActive()
        selection = nil
        step = .results
    }

    func showRoutes() {
        step = .choose
    }

    /// Ends everything: the route stops, and production playback returns as it was.
    func end(_ player: PlayerController) {
        stopActive()
        resumeProduction(player)
        selection = nil
        step = .choose
        warning = nil
    }

    func reset() {
        answers = [:]
        references = []
        selection = nil
        warning = nil
        step = .choose
        record("route comparison reset")
    }

    // MARK: - The report

    /// Rows the technical pages group, all under `probe.`: what each route was given and what it reported. The
    /// answers are the user's, and say so.
    var reportSection: String {
        var lines = [
            "Spatial renderer comparison, schema 1",
            "probe.routes completed=\(answers.count) of \(Route.allCases.count) "
                + "references=\(references.count) artworkStoppedWhileComparing=\(pausesArtwork) "
                + "productionPlayer=\(productionNote)",
        ]
        for route in Route.allCases {
            let fixed = answer(.fixed, for: route)?.reportName ?? "not tested"
            let tracked = answer(.tracked, for: route)?.reportName ?? "not tested"
            lines.append("probe.answers route=\(route.evidenceName) fixed=\(fixed) headTracked=\(tracked)")
        }
        lines.append(captured[.renderer] ?? renderer.evidence())
        lines.append(captured[.reference] ?? reference.evidence())
        for route in Route.allCases where captured[route] != nil {
            lines.append("probe.capture route=\(route.evidenceName) read while it played, before it stopped")
        }
        lines.append(
            "probe.isolation productionEngine=paused by its own engine, position and song kept "
                + "nowPlayingCoverStopped=\(motionSuspended) movingCoverViewStopped=\(pausesArtwork)"
        )
        lines.append(
            "probe.interference nowPlaying=MPNowPlayingCenter left as the app publishes it; an MPNowPlayingSession "
                + "would register a second player beside it, so the probe never makes one; movingCovers=stopped while a "
                + "route plays; extraPlayers=none created by the probe"
        )
        return lines.joined(separator: "\n")
    }

    var summary: String {
        let checks = answers.values.flatMap(\.values)
        guard !checks.isEmpty else { return "No route has been compared yet." }
        let heard = checks.filter { $0 == .works }.count
        return "You heard a difference in \(heard) of \(checks.count) checks, across \(answers.count) route(s)."
    }

    /// Never a cause: only what the answers suggest about where the effect was heard.
    var interpretation: String {
        guard !answers.isEmpty else {
            return "Compare a route and answer its two checks to see what your answers suggest."
        }
        let heard = Route.allCases.filter { route in
            answer(.fixed, for: route) == .works || answer(.tracked, for: route) == .works
        }
        if heard.isEmpty {
            return "No route produced a difference you could hear. That doesn't establish a fault: check that Spatialize "
                + "Stereo is on for these AirPods, and that each step was heard in the mode Control Center shows."
        }
        let names = heard.map(\.title).joined(separator: ", ")
        if heard.contains(.renderer) || heard.contains(.reference) {
            return "You heard a difference on \(names). Your answers suggest the phone and these AirPods can spatialize "
                + "stereo, and don't yet say what the other routes lack."
        }
        return "You heard a difference only on \(names). Repeat the comparison before drawing a conclusion from it."
    }

    // MARK: - Private

    private func finishRoute(_ player: PlayerController) {
        stopActive()
        resumeProduction(player)
        selection = nil
        step = .choose
    }

    private func stopActive() {
        liveTask?.cancel()
        liveTask = nil
        live = ""
        guard let route = active else { return }
        // Read while the route still plays: a stopped renderer reports zero frames and a zero clock.
        capture(route)
        switch route {
        case .current:
            break
        case .renderer:
            renderer.stop()
        case .reference:
            reference.stop()
        }
        record("route \(route.evidenceName) stopped")
        active = nil
    }

    /// The route's own numbers, read while it plays, so a report made after it stopped still says what it delivered.
    private func capture(_ route: Route) {
        switch route {
        case .current:
            return
        case .renderer:
            captured[route] = renderer.evidence()
        case .reference:
            captured[route] = reference.evidence()
        }
        record("route \(route.evidenceName) evidence captured while playing")
    }

    private func resumeProduction(_ player: PlayerController) {
        if motionSuspended {
            player.restoreMotionArtwork()
            motionSuspended = false
        }
        guard let resumeAfter else { return }
        self.resumeAfter = nil
        guard resumeAfter.wasPlaying, player.current?.id == resumeAfter.track, !player.isPlaying else { return }
        player.togglePlayPause()
        record("production playback resumed by the probe")
    }

    private func startLive(_ route: Route, _ player: PlayerController) {
        liveTask?.cancel()
        liveTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.active == route else { return }
                self.live = self.describeLive(route, player)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func describeLive(_ route: Route, _ player: PlayerController) -> String {
        let session = AVAudioSession.sharedInstance()
        let port = session.currentRoute.outputs.first?.portName ?? "no output"
        switch route {
        case .current:
            return "\(port) · playing \(String(format: "%.1f s", player.currentTime))"
        case .renderer:
            return "\(port) · \(String(format: "%.1f s", renderer.presentationSeconds)) · "
                + "48 kHz stereo float · allowed \(renderer.allowedFormats.rawValue)"
        case .reference:
            return "\(port) · \(String(format: "%.1f s", reference.positionSeconds)) · "
                + "allowed \(reference.allowedFormats.rawValue)"
        }
    }

    /// One line per event, and never the same line twice: an unchanged snapshot adds nothing to the log.
    private func record(_ line: String) {
        guard line != lastRecord else { return }
        lastRecord = line
        AudioDiagnostics.record(line)
    }

    private func describe(_ error: any Error) -> String {
        if let failure = error as? SpatialProbeFailure {
            switch failure {
            case .pcmFormat: return "the stereo PCM format was refused"
            case .referenceFile: return "the reference file couldn't be written"
            }
        }
        return error.localizedDescription
    }
}

extension SpatialAnswer {
    /// The report's word for it, without the sentence the page shows.
    var reportName: String {
        switch self {
        case .works: "difference"
        case .noDifference: "noDifference"
        case .unsure: "unsure"
        }
    }
}
