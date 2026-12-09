import SwiftUI
import YTMAudio

/// Value-only screen inputs. Production supplies the real route/player state; previews never instantiate a player.
struct DiagnosticDevice {
    var name: String?
    var connected: Bool
    var symbol: String { DiagnosticSymbol.device(connected ? name : nil) }
    var title: String { connected ? (name ?? "Audio device") : "Connect your AirPods" }
    var message: String {
        guard connected else { return "Waiting for connection" }
        return name?.localizedCaseInsensitiveContains("airpods") == true
            ? "Ready to listen" : "Connected · check Spatial Audio in Control Center"
    }
}

struct DiagnosticWelcomePage: View {
    let device: DiagnosticDevice
    let close: () -> Void
    let begin: () -> Void
    let advanced: () -> Void
    let report: () -> Void
    var resuming = false

    var body: some View {
        DiagnosticScreen(close: close) {
            DiagnosticWelcomeContent(device: device)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DiagnosticActionDock {
                DiagnosticPrimaryButton(title: resuming ? "Resume listening test" : "Begin listening test", action: begin)
                HStack(spacing: 24) {
                    DiagnosticTextLink(title: "Advanced", action: advanced)
                    DiagnosticTextLink(title: "Technical report", action: report)
                }
            }
        }
    }
}

private struct DiagnosticWelcomeContent: View {
    let device: DiagnosticDevice
    @Environment(\.diagnosticHeroHeight) private var heroHeight
    @Environment(\.diagnosticIllustrationsAnimate) private var animate

    var body: some View {
        SpatialFieldView(stage: .introduction, animated: animate).frame(height: heroHeight)
        DiagnosticEditorialHeader(
            title: "Sound, in every dimension.",
            message: "Find out how Spatial Audio works with your AirPods through a guided listening test.", editorial: true
        )
        .padding(.top, 8)
        DiagnosticStatusRow(symbol: device.symbol, title: device.title, message: device.message,
                            state: device.connected ? .ready : .pending)
            .padding(.top, 16)
    }
}

struct DiagnosticRequirement: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let message: String
    let ready: Bool
}

struct DiagnosticPreparationPage: View {
    let requirements: [DiagnosticRequirement]
    let simulator: Bool
    let warning: String?
    let back: () -> Void
    let close: () -> Void
    let leave: () -> Void
    let start: () -> Void
    @Environment(\.diagnosticIllustrationsAnimate) private var animate

    var body: some View {
        DiagnosticScreen(close: close, back: back, label: "Before you begin") {
            SpatialFieldView(stage: .preparation, animated: animate).frame(height: 124)
            DiagnosticEditorialHeader(title: "Ready to listen?", message: "Make sure everything is set before we begin.")
                .padding(.top, 4)
            VStack(spacing: 8) {
                ForEach(requirements) { check in
                    DiagnosticStatusRow(symbol: check.symbol, title: check.title, message: check.message,
                                        state: check.ready ? .ready : .pending)
                }
            }
            .padding(.top, 20)
            if simulator {
                DiagnosticNotice(text: "Listening tests require a physical iPhone and compatible AirPods.")
                    .padding(.top, 16)
            }
            if let warning { DiagnosticNotice(text: warning).padding(.top, 16) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DiagnosticActionDock {
                DiagnosticPrimaryButton(title: "Start listening", enabled: requirements.allSatisfy(\.ready) && !simulator,
                                        action: start)
                DiagnosticTextLink(title: "Return to Lily · keep my place", action: leave)
            }
        }
    }
}

struct DiagnosticListeningPage: View {
    let mode: AudioDiagnosticGraph
    let variant: Int
    let check: SpatialCheck
    let index: Int
    let answer: SpatialAnswer?
    let warning: String?
    let back: () -> Void
    let close: () -> Void
    let select: (SpatialAnswer) -> Void
    let advance: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.diagnosticIllustrationsAnimate) private var animate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var illustration: SpatialIllustration {
        switch check {
        case .off: .stereo
        case .fixed: .fixed
        case .tracked: .tracked
        }
    }

    var body: some View {
        DiagnosticScreen(close: close, back: back, label: "Test \(variant + 1) of 4") {
            DiagnosticProgressIndicator(completed: variant * 3 + index, total: 12, label: mode.short)
            ZStack {
                SpatialFieldView(stage: illustration, animated: animate)
                    .id(illustration)
                    .transition(.opacity)
            }
            .frame(height: 176)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: illustration)
            DiagnosticEditorialHeader(title: check.title, message: check.instruction)
            if let note = check.note {
                Text(note).scaledFont(14).foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            if index == 0, let caution = mode.caution {
                DiagnosticNotice(text: caution, symbol: "speaker.wave.1").padding(.top, 16)
            }
            VStack(spacing: 8) {
                ForEach(SpatialAnswer.allCases) { choice in
                    DiagnosticAnswerRow(title: responseTitle(choice), selected: answer == choice) { select(choice) }
                }
            }
            .padding(.top, 20)
            Text("Illustration, not a live measurement.")
                .scaledFont(12).foregroundStyle(theme.textSecondary).padding(.top, 12)
            if let warning { DiagnosticNotice(text: warning).padding(.top, 16) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DiagnosticActionDock {
                DiagnosticPrimaryButton(title: nextTitle, enabled: answer != nil, action: advance)
            }
        }
    }

    private var nextTitle: String {
        index < 2 ? "Continue" : (variant < 3 ? "Next test" : "See results")
    }

    private func responseTitle(_ choice: SpatialAnswer) -> String {
        guard check == .off else { return choice.title }
        switch choice {
        case .works: return "I can hear the stereo reference"
        case .noDifference: return "I can’t hear the music"
        case .unsure: return "I’m not sure"
        }
    }
}

struct DiagnosticResultRow: Identifiable {
    let mode: AudioDiagnosticGraph
    let fixed: SpatialAnswer?
    let tracked: SpatialAnswer?
    var id: AudioDiagnosticGraph { mode }
}

struct DiagnosticResultsPage: View {
    let rows: [DiagnosticResultRow]
    let summary: String
    let interpretation: String
    let report: String
    let close: () -> Void
    let again: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.diagnosticIllustrationsAnimate) private var animate

    var body: some View {
        DiagnosticScreen(close: close, label: "Your listening report") {
            SpatialFieldView(stage: .complete, animated: animate).frame(height: 112)
            DiagnosticEditorialHeader(title: "Listening test complete", message: summary)
            DiagnosticResultsMatrix(rows: rows).padding(.top, 24)
            VStack(alignment: .leading, spacing: 8) {
                Text("What you heard").scaledFont(14, weight: .semibold).foregroundStyle(theme.text)
                Text(interpretation).scaledFont(16).foregroundStyle(theme.textSecondary)
                Text("Based on your answers, not an acoustic measurement or a confirmed technical cause.")
                    .scaledFont(14).foregroundStyle(theme.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DiagnosticActionDock {
                ShareLink(item: report) {
                    DiagnosticPrimaryLabel(title: "Share results", symbol: "square.and.arrow.up")
                }
                .buttonStyle(DiagnosticPress())
                HStack(spacing: 32) {
                    DiagnosticTextLink(title: "Repeat test", action: again)
                    DiagnosticTextLink(title: "Done", action: close)
                }
            }
        }
    }
}

struct DiagnosticResultsMatrix: View {
    let rows: [DiagnosticResultRow]
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 12) {
                    Text("Playback").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Fixed").frame(width: 48)
                    Text("Head\nTracked").frame(width: 64)
                }
                .scaledFont(12, weight: .medium).foregroundStyle(theme.textSecondary)
                .padding(.bottom, 8)
            }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 0) {
                    Rectangle().fill(theme.ink.opacity(0.08)).frame(height: 0.5)
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 12) {
                            configuration(row.mode)
                            Text("Fixed: \(row.fixed?.title ?? "Not tested")")
                            Text("Head Tracked: \(row.tracked?.title ?? "Not tested")")
                        }
                        .scaledFont(14).foregroundStyle(theme.textSecondary).padding(.vertical, 16)
                    } else {
                        HStack(spacing: 12) {
                            configuration(row.mode).frame(maxWidth: .infinity, alignment: .leading)
                            mark(row.fixed).frame(width: 48)
                            mark(row.tracked).frame(width: 64)
                        }
                        .padding(.vertical, 12)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.mode.configuration). Fixed: \(row.fixed?.title ?? "Not tested"). Head Tracked: \(row.tracked?.title ?? "Not tested").")
            }
            Text("✓ Difference   − No difference   ? Unsure   … Not tested")
                .scaledFont(12).foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
    }

    private func configuration(_ mode: AudioDiagnosticGraph) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(mode.letter).font(.system(.caption, design: .monospaced)).foregroundStyle(theme.textSecondary)
            Text(mode.short).scaledFont(15, weight: .medium).foregroundStyle(theme.text)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func mark(_ answer: SpatialAnswer?) -> some View {
        let symbol: String = switch answer {
        case .works?: "checkmark"
        case .noDifference?: "minus"
        case .unsure?: "questionmark"
        case nil: "ellipsis"
        }
        return Image(systemName: symbol).font(.system(size: 14, weight: .medium))
            .foregroundStyle(answer == .works ? theme.accent : theme.textSecondary)
    }
}
