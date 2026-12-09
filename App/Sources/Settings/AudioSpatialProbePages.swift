import AVFoundation
import SwiftUI
import YTMAudio
import YTMCore

/// The three-route comparison, short by design: each route is Off, then Fixed, then Head Tracked, and none of the eight
/// A–D checks is repeated.
struct AudioSpatialProbeFlow: View {
    let close: () -> Void
    let leave: () -> Void
    let back: () -> Void

    @Environment(AppModel.self) private var app
    @State private var output = AudioDiagnosticRoute.output

    private var probe: AudioSpatialProbe { app.diagnostics.probe }

    var body: some View {
        Group {
            switch probe.step {
            case .choose:
                SpatialProbeChooserPage(
                    device: device,
                    lines: AudioSpatialProbe.Route.allCases.map {
                        SpatialProbeChooserPage.Line(route: $0, status: status($0))
                    },
                    resultsEnabled: probe.hasAnswers,
                    close: close,
                    leave: leave,
                    start: { route in probe.begin(route, app.player) },
                    results: { probe.showResults() }
                )
            case .test(let route, let check):
                SpatialProbeStepPage(
                    route: route,
                    check: check,
                    selection: probe.selection,
                    live: probe.live,
                    warning: probe.warning,
                    back: { probe.back(app.player) },
                    close: close,
                    select: { probe.select($0) },
                    referenceReady: { probe.referenceReady() },
                    advance: { probe.advance(app.player) }
                )
            case .results:
                SpatialProbeResultsPage(
                    rows: AudioSpatialProbe.Route.allCases.map {
                        SpatialProbeResultRow(
                            route: $0, fixed: probe.answer(.fixed, for: $0), tracked: probe.answer(.tracked, for: $0)
                        )
                    },
                    summary: probe.summary,
                    interpretation: probe.interpretation,
                    report: app.diagnostics.diagnosticReport,
                    close: close,
                    again: { probe.reset() },
                    routes: { probe.showRoutes() }
                )
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { output = AudioDiagnosticRoute.output }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            output = AudioDiagnosticRoute.output
        }
        .onDisappear { probe.end(app.player) }
    }

    private var device: DiagnosticDevice {
        guard let output else { return DiagnosticDevice(name: nil, connected: false) }
        return DiagnosticDevice(name: output.name, connected: AudioDiagnosticRoute.headphones(output))
    }

    private func status(_ route: AudioSpatialProbe.Route) -> String {
        let fixed = probe.answer(.fixed, for: route)
        let tracked = probe.answer(.tracked, for: route)
        if fixed != nil, tracked != nil { return "Compared" }
        if fixed != nil { return "Fixed answered · Head Tracked left" }
        return "Not started"
    }
}

struct SpatialProbeChooserPage: View {
    struct Line: Identifiable {
        let route: AudioSpatialProbe.Route
        let status: String
        var id: String { route.id }
    }

    let device: DiagnosticDevice
    let lines: [Line]
    let resultsEnabled: Bool
    let close: () -> Void
    let leave: () -> Void
    let start: (AudioSpatialProbe.Route) -> Void
    let results: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.diagnosticIllustrationsAnimate) private var animate

    var body: some View {
        DiagnosticScreen(close: close, label: "Compare routes") {
            SpatialFieldView(stage: .preparation, animated: animate).frame(height: 108)
            DiagnosticEditorialHeader(
                title: "Three routes, one reference",
                message: "Each route plays the same stereo reference. In Control Center, turn Spatialize Stereo off, "
                    + "then Fixed, then Head Tracked, listening for several seconds at each step."
            )
            DiagnosticStatusRow(
                symbol: device.symbol, title: device.title, message: device.message,
                state: device.connected ? .ready : .pending
            )
            .padding(.top, 14)
            VStack(spacing: 0) {
                ForEach(lines) { line in routeRow(line) }
            }
            .padding(.top, 6)
            Text("Off is the reference only: it is never recorded as a positive result.")
                .scaledFont(12)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DiagnosticActionDock {
                DiagnosticPrimaryButton(title: "See results", enabled: resultsEnabled, action: results)
                DiagnosticTextLink(title: "Return to Lily · keep my place", action: leave)
            }
        }
    }

    private func routeRow(_ line: Line) -> some View {
        Button {
            start(line.route)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Image(systemName: line.route.symbol)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(line.route.title)
                        .scaledFont(16, weight: .medium)
                        .foregroundStyle(theme.text)
                    Text(line.route.detail)
                        .scaledFont(13)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(line.status)
                        .scaledFont(12, weight: .medium)
                        .foregroundStyle(theme.textDim)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.textDim)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(DiagnosticPress())
        .disabled(!device.connected)
        .opacity(device.connected ? 1 : 0.45)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.ink.opacity(0.06)).frame(height: 0.5)
        }
    }
}

struct SpatialProbeStepPage: View {
    let route: AudioSpatialProbe.Route
    let check: SpatialCheck
    let selection: SpatialAnswer?
    let live: String
    let warning: String?
    let back: () -> Void
    let close: () -> Void
    let select: (SpatialAnswer) -> Void
    let referenceReady: () -> Void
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

    private var index: Int { SpatialCheck.allCases.firstIndex(of: check) ?? 0 }

    var body: some View {
        DiagnosticScreen(close: close, back: back, label: route.title) {
            DiagnosticProgressIndicator(completed: index, total: 3, label: route.title)
            ZStack {
                SpatialFieldView(stage: illustration, animated: animate)
                    .id(illustration)
                    .transition(.opacity)
            }
            .frame(height: 156)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: illustration)
            DiagnosticEditorialHeader(title: check.title, message: instruction)
            if check == .off {
                Text(check.note ?? "")
                    .scaledFont(15)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            } else {
                VStack(spacing: 8) {
                    ForEach(SpatialAnswer.allCases) { choice in
                        DiagnosticAnswerRow(title: choice.title, selected: selection == choice) { select(choice) }
                    }
                }
                .padding(.top, 20)
            }
            DiagnosticKeyValueRow(label: "Route state", value: live)
                .padding(.top, 20)
            if let warning { DiagnosticNotice(text: warning).padding(.top, 14) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DiagnosticActionDock {
                if check == .off {
                    DiagnosticPrimaryButton(title: "Stereo reference ready", action: referenceReady)
                } else {
                    DiagnosticPrimaryButton(
                        title: check == .fixed ? "Continue" : "Next route",
                        enabled: selection != nil,
                        action: advance
                    )
                }
            }
        }
    }

    /// The mode is switched by hand: no page can select it, and none pretends to.
    private var instruction: String {
        switch check {
        case .off: "In Control Center, turn Spatialize Stereo off, then listen for several seconds."
        case .fixed: "Select Fixed in Control Center, then listen for several seconds before answering."
        case .tracked: "Select Head Tracked, then turn your head slowly while keeping the iPhone still."
        }
    }
}

struct SpatialProbeResultRow: Identifiable {
    let route: AudioSpatialProbe.Route
    let fixed: SpatialAnswer?
    let tracked: SpatialAnswer?
    var id: String { route.id }
}

struct SpatialProbeResultsPage: View {
    let rows: [SpatialProbeResultRow]
    let summary: String
    let interpretation: String
    let report: String
    let close: () -> Void
    let again: () -> Void
    let routes: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.diagnosticIllustrationsAnimate) private var animate

    var body: some View {
        DiagnosticScreen(close: close, back: routes, label: "Your listening report") {
            SpatialFieldView(stage: .complete, animated: animate).frame(height: 104)
            DiagnosticEditorialHeader(title: "Route comparison", message: summary)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    Rectangle().fill(theme.ink.opacity(0.08)).frame(height: 0.5)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(row.route.title)
                            .scaledFont(15, weight: .medium)
                            .foregroundStyle(theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        mark(row.fixed, label: "Fixed").frame(width: 52)
                        mark(row.tracked, label: "Head Tracked").frame(width: 56)
                    }
                    .padding(.vertical, 14)
                }
                Rectangle().fill(theme.ink.opacity(0.08)).frame(height: 0.5)
                Text("✓ Difference   − No difference   ? Unsure   … Not tested")
                    .scaledFont(12)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            .padding(.top, 20)
            VStack(alignment: .leading, spacing: 8) {
                Text("What you heard")
                    .scaledFont(14, weight: .semibold)
                    .foregroundStyle(theme.text)
                Text(interpretation)
                    .scaledFont(16)
                    .foregroundStyle(theme.textSecondary)
                Text("Your impressions, not an acoustic measurement. No step can read the mode Control Center has selected.")
                    .scaledFont(13)
                    .foregroundStyle(theme.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 22)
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

    private func mark(_ answer: SpatialAnswer?, label: String) -> some View {
        let symbol: String = switch answer {
        case .works?: "checkmark"
        case .noDifference?: "minus"
        case .unsure?: "questionmark"
        case nil: "ellipsis"
        }
        return Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(answer == .works ? theme.accent : theme.textSecondary)
            .accessibilityLabel("\(label): \(answer?.title ?? "Not tested")")
    }
}
