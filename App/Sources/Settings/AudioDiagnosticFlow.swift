import AVFoundation
import SwiftUI
import YTMAudio
import YTMCore
import YTMPlayback

/// The session still owns the test and its marks. The page views only receive values and explicit actions.
struct AudioDiagnosticFlow: View {
    let close: () -> Void
    let leave: () -> Void
    let back: () -> Void

    @Environment(AppModel.self) private var app
    @State private var output = AudioDiagnosticRoute.output
    private var session: AudioDiagnosticSession { app.diagnostics }

    var body: some View {
        Group {
            switch session.step {
            case .ready:
                DiagnosticPreparationPage(
                    requirements: checks, simulator: simulator, warning: session.warning,
                    back: back, close: close, leave: leave, start: start
                )
            case .check(let variant, let index):
                checkStep(variant, index)
            case .results:
                DiagnosticResultsPage(
                    rows: AudioDiagnosticGraph.allCases.map {
                        DiagnosticResultRow(mode: $0, fixed: session.answer(.fixed, for: $0),
                                            tracked: session.answer(.tracked, for: $0))
                    },
                    summary: session.summary, interpretation: session.interpretation,
                    report: session.diagnosticReport, close: close, again: again
                )
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            output = AudioDiagnosticRoute.output
            resumeConfiguration()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            output = AudioDiagnosticRoute.output
        }
        .onDisappear { session.restoreStandard(app.player) }
    }

    private var simulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    private var checks: [DiagnosticRequirement] {
        let headphones = output.map(AudioDiagnosticRoute.headphones) ?? false
        let playing = app.player.current != nil && app.player.isPlaying
        let loaded = app.player.current != nil && !app.player.isBuffering
        let compareReady = loaded && !app.player.isMixing && app.settings.value.speed == 1
        let playbackMessage: String
        if app.player.current == nil {
            playbackMessage = "Choose a song in Lily."
        } else if app.player.isBuffering {
            playbackMessage = "Wait for the song to finish loading."
        } else if app.player.isMixing {
            playbackMessage = "Wait for the current transition to finish."
        } else if app.settings.value.speed != 1 {
            playbackMessage = "Set playback speed to 1× in Lily."
        } else {
            playbackMessage = ""
        }
        let airpods = output?.name.localizedCaseInsensitiveContains("airpods") == true
        return [
            DiagnosticRequirement(
                id: "route", title: headphones && !airpods ? "Audio device connected" : "AirPods connected",
                symbol: DiagnosticSymbol.device(output?.name),
                message: headphones ? (output?.name ?? "") : "Connect your AirPods in Control Center.",
                ready: headphones
            ),
            DiagnosticRequirement(
                id: "music", title: "Music playing", symbol: "music.note",
                message: playing ? "" : "Play a song in Lily.", ready: playing
            ),
            DiagnosticRequirement(
                id: "playback", title: "Playback ready", symbol: "waveform",
                message: playbackMessage, ready: compareReady
            ),
        ]
    }

    private func start() {
        session.remember(app.player)
        if session.mode != .standard {
            guard session.apply(.standard, app.player) else {
                session.warning = "Wait for playback to be ready, then try again."
                return
            }
        }
        session.warning = nil
        session.step = .check(variant: 0, index: 0)
    }

    private func checkStep(_ variant: Int, _ index: Int) -> some View {
        let mode = AudioDiagnosticGraph.allCases[variant]
        let check = SpatialCheck.allCases[index]
        return DiagnosticListeningPage(
            mode: mode, variant: variant, check: check, index: index,
            answer: session.answer(check, for: mode), warning: session.warning,
            back: { stepBack(variant, index) }, close: close,
            select: { answer in
                guard ensureConfiguration(mode) else { return }
                session.answer(answer, check, for: mode, app.player)
            },
            advance: { advance(variant, index) }
        )
    }

    /// Returning from another page uses the existing comparison action before accepting another listening mark.
    private func resumeConfiguration() {
        if case .check(let variant, _) = session.step {
            _ = ensureConfiguration(AudioDiagnosticGraph.allCases[variant])
        }
    }

    private func ensureConfiguration(_ mode: AudioDiagnosticGraph) -> Bool {
        guard session.mode != mode else { return true }
        guard session.apply(mode, app.player) else {
            session.warning = "Wait for the song to load and any transition to finish, with speed at 1×. Then select your answer again."
            return false
        }
        session.warning = nil
        return true
    }

    private func advance(_ variant: Int, _ index: Int) {
        let mode = AudioDiagnosticGraph.allCases[variant]
        guard session.answer(SpatialCheck.allCases[index], for: mode) != nil,
              ensureConfiguration(mode) else { return }
        if index < 2 {
            session.step = .check(variant: variant, index: index + 1)
        } else if variant < 3 {
            enter(variant + 1)
        } else {
            session.restoreStandard(app.player)
            session.step = .results
        }
    }

    /// A–D and their replay semantics are unchanged; these are the same explicit diagnostic actions.
    private func enter(_ variant: Int) {
        let mode = AudioDiagnosticGraph.allCases[variant]
        if mode != .standard || session.mode != .standard {
            guard session.apply(mode, app.player) else {
                session.warning = "The comparison couldn’t start. Wait for the song to load and the current transition to finish. Keep playback speed at 1×, then try again."
                return
            }
        }
        session.warning = nil
        session.step = .check(variant: variant, index: 0)
    }

    private func stepBack(_ variant: Int, _ index: Int) {
        if index > 0 {
            session.step = .check(variant: variant, index: index - 1)
        } else if variant > 0 {
            enter(variant - 1)
        } else {
            session.restoreStandard(app.player)
            session.warning = nil
            session.step = .ready
        }
    }

    private func again() {
        session.restoreStandard(app.player)
        session.reset()
    }
}
