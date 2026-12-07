import AVFoundation
import SwiftUI
import YTMAudio
import YTMCore
import YTMPlayback

/// Hidden entry from a long press on Sound. Available in the unsigned Release IPA too, never a spatial toggle.
/// A welcome of its own, not a page of Settings: one illustration, one state, one action, and two quiet ways on.
struct AudioDiagnosticsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var showingFlow = false
    @State private var showingProbe = false
    @State private var showingAdvanced = false
    @State private var showingReport = false
    @State private var output = AudioDiagnosticRoute.output

    private var session: AudioDiagnosticSession { app.diagnostics }

    var body: some View {
        NavigationStack {
            DiagnosticWelcomePage(
                device: DiagnosticDevice(name: output?.name, connected: output.map(AudioDiagnosticRoute.headphones) ?? false),
                close: finish,
                begin: {
                    session.remember(app.player)
                    showingProbe = true
                },
                advanced: { showingAdvanced = true }, report: { showingReport = true },
                resuming: session.step != .ready || session.probe.hasAnswers
            )
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showingProbe) {
                AudioSpatialProbeFlow(close: finish, leave: leave, back: { showingProbe = false })
            }
            .navigationDestination(isPresented: $showingFlow) {
                AudioDiagnosticFlow(close: finish, leave: leave, back: { showingFlow = false })
            }
            .navigationDestination(isPresented: $showingAdvanced) {
                AudioDiagnosticAdvanced(session: session, openVariants: { showingFlow = true })
            }
            .navigationDestination(isPresented: $showingReport) { AudioDiagnosticReport() }
        }
        .onAppear {
            output = AudioDiagnosticRoute.output
            begin()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            output = AudioDiagnosticRoute.output
        }
        .onChange(of: app.player.current?.id) { _, _ in
            session.remember(app.player)
            Task { await session.snapshot(app.player) }
        }
        // A swipe dismissal is a temporary departure, not an implicit loss of answers.
        .onDisappear {
            session.probe.end(app.player)
            session.restoreStandard(app.player)
            AudioDiagnostics.stop()
            session.captureStarted = false
        }
    }

    /// Capture starts once, not each time a page is popped back to.
    private func begin() {
        guard !session.captureStarted else { return }
        session.captureStarted = true
        AudioDiagnostics.start()
        session.remember(app.player)
        Task { await session.snapshot(app.player) }
    }

    /// Leaving to play a song stops capture but keeps the test's own step and every answer.
    private func leave() {
        session.restoreStandard(app.player)
        AudioDiagnostics.stop()
        session.captureStarted = false
        dismiss()
    }

    /// Closing ends the test, restoring the production graph and the user's own settings.
    private func finish() {
        session.probe.end(app.player)
        session.end(app.player)
        AudioDiagnostics.stop()
        session.captureStarted = false
        dismiss()
    }
}

/// The test's own state, kept with the app rather than a page: closing Control Center to change a setting, opening
/// another page or leaving to play a song loses neither the step nor an answer.
@MainActor @Observable final class AudioDiagnosticSession {
    enum Step: Equatable, Sendable {
        case ready
        case check(variant: Int, index: Int)
        case results
    }

    var step = Step.ready
    var warning: String?
    var mode = AudioDiagnosticGraph.standard
    var bookmark = 0.0
    var bookmarkedTrack: String?
    var report = ""
    var busy = false
    var captureStarted = false
    private(set) var answers: [AudioDiagnosticGraph: [SpatialCheck: SpatialAnswer]] = [:]
    /// The three-route comparison, kept here so both tests share one store and one exported report.
    let probe = AudioSpatialProbe()

    /// The song's own position now, which a comparison reopens at, even while paused.
    func remember(_ player: PlayerController) {
        bookmark = player.currentTime
        bookmarkedTrack = player.current?.id
    }

    /// Read only, on demand: never from the render callback, and never shared.
    func snapshot(_ player: PlayerController) async {
        guard !busy else { return }
        busy = true
        report = await player.audioDiagnosticReport()
        busy = false
    }

    /// A comparison, explicit only: it reopens the song at the bookmark, interrupting playback briefly, and
    /// refuses a song that has changed under the test or while Automix runs.
    @discardableResult
    func apply(_ mode: AudioDiagnosticGraph, _ player: PlayerController) -> Bool {
        guard player.current?.id == bookmarkedTrack else {
            remember(player)
            return false
        }
        guard player.replayAudioDiagnostic(mode, at: bookmark) else { return false }
        self.mode = mode
        return true
    }

    /// Every page that leaves the test restores the production graph and the user's own settings.
    func restoreStandard(_ player: PlayerController) {
        guard mode != .standard else { return }
        if player.replayAudioDiagnostic(.standard, at: player.currentTime) { mode = .standard }
    }

    func answer(
        _ answer: SpatialAnswer, _ check: SpatialCheck, for mode: AudioDiagnosticGraph, _ player: PlayerController
    ) {
        var checks = answers[mode] ?? [:]
        checks[check] = answer
        answers[mode] = checks
        AudioDiagnostics.record(
            "User listening mark: \(mode.configuration) · \(check.title): \(answer.title); not a programmatic spatial reading"
        )
        Task { await snapshot(player) }
    }

    func answer(_ check: SpatialCheck, for mode: AudioDiagnosticGraph) -> SpatialAnswer? {
        answers[mode]?[check]
    }

    /// A manual mark, as the old list's buttons made one.
    func record(_ marker: String, _ player: PlayerController) {
        AudioDiagnostics.record("User listening marker: \(marker); not a programmatic mode reading")
        Task { await snapshot(player) }
    }

    func reset() {
        answers = [:]
        step = .ready
        warning = nil
    }

    func end(_ player: PlayerController) {
        probe.end(player)
        restoreStandard(player)
        reset()
    }

    /// Presentation only: Off remains in the report but never counts as evidence of spatialization.
    private var spatialAnswers: [SpatialAnswer] {
        AudioDiagnosticGraph.allCases.flatMap { mode in
            [SpatialCheck.fixed, .tracked].compactMap { answer($0, for: mode) }
        }
    }

    var summary: String {
        let completed = spatialAnswers
        guard !completed.isEmpty else { return "No spatial listening answers were recorded." }
        let heard = completed.filter { $0 == .works }.count
        return "You reported a difference in \(heard) of \(completed.count) spatial listening checks."
    }

    var interpretation: String {
        let completed = spatialAnswers
        guard !completed.isEmpty else { return "Complete the Fixed and Head Tracked checks to compare your impressions." }
        if completed.allSatisfy({ $0 == .unsure }) {
            return "Your answers were uncertain. Try the test again with a familiar song at a comfortable volume."
        }
        let heard = AudioDiagnosticGraph.allCases.filter { mode in
            answer(.fixed, for: mode) == .works || answer(.tracked, for: mode) == .works
        }
        if heard.isEmpty {
            return "You did not report a clear difference. This does not establish a fault. Check the selected mode in Control Center before repeating the test."
        }
        let names = heard.map(\.short).joined(separator: ", ")
        let uncertain = completed.contains(.unsure) ? " Some answers were uncertain." : ""
        return "You reported a difference with: \(names). These impressions do not identify a technical cause.\(uncertain)"
    }

    /// Everything a developer can read, with only the answers, the variant and the technical report.
    var diagnosticReport: String {
        var lines = ["Spatial Audio listening test", "", summary, ""]
        for mode in AudioDiagnosticGraph.allCases {
            let checks = SpatialCheck.allCases.map { check in
                "\(check.answerTitle): \(answer(check, for: mode)?.title ?? "Not tested")"
            }
            lines.append("\(mode.configuration): \(checks.joined(separator: " · "))")
        }
        lines.append("")
        lines.append("Off is a reference, not a positive test.")
        lines.append(probe.reportSection)
        lines.append("")
        lines.append(contentsOf: AudioDiagnosticIdentity.reportLines)
        lines.append("")
        lines.append(report)
        return lines.joined(separator: "\n")
    }
}

extension AudioDiagnosticGraph {
    /// Its letter, as the technical pages name it.
    var letter: String {
        switch self {
        case .standard: "A"
        case .neutral: "B"
        case .withoutSound: "C"
        case .minimal: "D"
        }
    }

    /// What it is, in two or three plain words: no truncation, as the test names it.
    var short: String {
        switch self {
        case .standard: "Standard playback"
        case .neutral: "Neutral sound"
        case .withoutSound: "Effects bypassed"
        case .minimal: "Basic playback"
        }
    }

    /// Its full name, for the report and the technical pages.
    var configuration: String {
        "\(letter) — \(short)"
    }

    var explanation: String {
        switch self {
        case .standard: "The normal Lily listening experience."
        case .neutral: "Playback with neutral sound effects."
        case .withoutSound: "Playback temporarily bypassing custom audio effects."
        case .minimal: "A simplified audio configuration used to isolate the issue."
        }
    }

    var caution: String? {
        switch self {
        case .withoutSound, .minimal: "The limiter is omitted. Use a quiet passage, keep the volume modest and don’t raise the gain."
        default: nil
        }
    }
}

enum SpatialCheck: String, CaseIterable, Identifiable, Sendable {
    case off, fixed, tracked

    var id: String { rawValue }

    /// The title a listening step leads with.
    var title: String {
        switch self {
        case .off: "Listen in stereo"
        case .fixed: "Does the sound feel more spacious?"
        case .tracked: "Does the sound stay in place as you move?"
        }
    }

    /// What the user does in Control Center, in one sentence.
    var instruction: String {
        switch self {
        case .off: "Turn off Spatialize Stereo in Control Center and listen to the music."
        case .fixed: "Select Fixed in Control Center and listen for a difference."
        case .tracked: "Select Head Tracked in Control Center. Gently turn your head while keeping your iPhone still."
        }
    }

    /// The setting's own name, for the report only.
    var answerTitle: String {
        switch self {
        case .off: "Off"
        case .fixed: "Fixed"
        case .tracked: "Head Tracked"
        }
    }

    var note: String? {
        switch self {
        case .off: "This is your reference, not a positive test."
        default: nil
        }
    }
}

enum SpatialAnswer: String, CaseIterable, Identifiable, Sendable {
    case works, noDifference, unsure

    var id: String { rawValue }

    var title: String {
        switch self {
        case .works: "I hear a difference"
        case .noDifference: "No difference"
        case .unsure: "I’m not sure"
        }
    }
}

/// The route the phone reports, read only: its name for the page, never exported with the report.
enum AudioDiagnosticRoute {
    struct Output {
        let name: String
        let portType: AVAudioSession.Port
        let spatial: Bool
    }

    static var output: Output? {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return nil }
        return Output(name: port.portName, portType: port.portType, spatial: port.isSpatialAudioEnabled)
    }

    static func describe(_ output: Output) -> String {
        switch output.portType {
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: "Bluetooth"
        case .airPlay: "AirPlay"
        case .headphones: "Headphones"
        case .builtInSpeaker: "iPhone speaker"
        case .builtInReceiver: "iPhone receiver"
        default: output.portType.rawValue
        }
    }

    static func headphones(_ output: Output) -> Bool {
        switch output.portType {
        case .builtInSpeaker, .builtInReceiver: false
        default: true
        }
    }

    static func bluetooth(_ output: Output) -> Bool {
        switch output.portType {
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: true
        default: false
        }
    }
}
