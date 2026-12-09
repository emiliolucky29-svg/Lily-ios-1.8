#if DEBUG
import SwiftUI
import YTMAudio

/// Fixtures are isolated from production: no AppModel, AVAudioSession, player, diagnostic recording or exports.
/// Every preview uses the same page components as the real guided test.
private enum DiagnosticPreviewPage {
    case disconnected, connected, preparing, ready, stereo, fixed, tracked, results, advanced
}

private struct DiagnosticPreview: View {
    let page: DiagnosticPreviewPage
    var dark = false
    @State private var selected: SpatialAnswer? = .works
    @State private var expanded: Set<String> = ["Output Route"]
    @State private var toolsExpanded = false

    var body: some View {
        content
            .environment(\.theme, Theme(look: dark ? .dark : .light, accent: Theme.lily))
            .environment(\.diagnosticIllustrationsAnimate, false)
            .preferredColorScheme(dark ? .dark : .light)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .disconnected, .connected:
            DiagnosticWelcomePage(
                device: DiagnosticDevice(name: page == .connected ? "AirPods Pro" : nil, connected: page == .connected),
                close: {}, begin: {}, advanced: {}, report: {}
            )
        case .preparing, .ready:
            DiagnosticPreparationPage(
                requirements: requirements(ready: page == .ready), simulator: page == .preparing, warning: nil,
                back: {}, close: {}, leave: {}, start: {}
            )
        case .stereo, .fixed, .tracked:
            let check: SpatialCheck = page == .stereo ? .off : (page == .fixed ? .fixed : .tracked)
            DiagnosticListeningPage(
                mode: .standard, variant: 0, check: check,
                index: page == .stereo ? 0 : (page == .fixed ? 1 : 2),
                answer: selected, warning: nil, back: {}, close: {}, select: { selected = $0 }, advance: {}
            )
        case .results:
            DiagnosticResultsPage(
                rows: [
                    DiagnosticResultRow(mode: .standard, fixed: .works, tracked: .unsure),
                    DiagnosticResultRow(mode: .neutral, fixed: .works, tracked: .works),
                    DiagnosticResultRow(mode: .withoutSound, fixed: .noDifference, tracked: .noDifference),
                    DiagnosticResultRow(mode: .minimal, fixed: .unsure, tracked: .works),
                ],
                summary: "You reported a difference in 4 of 8 spatial listening checks.",
                interpretation: "You reported a difference with: Standard playback, Neutral sound, Basic playback. Some answers were uncertain.",
                report: "PREVIEW FIXTURE — not a diagnostic report.", close: {}, again: {}
            )
        case .advanced:
            NavigationStack {
                DiagnosticScreen(topInset: 24) {
                    DiagnosticAdvancedContent(
                        sections: sections, loading: false, warning: nil,
                        expanded: $expanded, toolsExpanded: $toolsExpanded
                    ) {
                        DiagnosticActionRow(symbol: "camera", title: "Capture snapshot") {}
                        DiagnosticActionRow(symbol: "bookmark", title: "Bookmark current position", value: "42.0 s") {}
                        DiagnosticActionRow(symbol: "doc.on.doc", title: "Copy report") {}
                    }
                }
                .navigationTitle("Advanced Diagnostics")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Share report", systemImage: "square.and.arrow.up") {}
                    }
                }
            }
        }
    }

    private func requirements(ready: Bool) -> [DiagnosticRequirement] {
        [
            DiagnosticRequirement(id: "route", title: "AirPods connected", symbol: "headphones",
                                  message: ready ? "AirPods Pro" : "Connect your AirPods in Control Center.", ready: ready),
            DiagnosticRequirement(id: "music", title: "Music playing", symbol: "music.note",
                                  message: ready ? "" : "Play a song in Lily.", ready: ready),
            DiagnosticRequirement(id: "playback", title: "Playback ready", symbol: "waveform",
                                  message: ready ? "" : "Choose a song in Lily.", ready: ready),
        ]
    }

    private var sections: [AudioDiagnosticReadout.Section] {
        [
            .init(title: "Audio Session", symbol: "waveform", rows: [
                .init(label: "Session", value: "PREVIEW · playback / default"),
            ]),
            .init(title: "Output Route", symbol: "airplay.audio", rows: [
                .init(label: "Device", value: "PREVIEW · AirPods Pro"),
                .init(label: "Connection", value: "Bluetooth A2DP"),
            ], footer: "Example values for visual review only."),
            .init(title: "Spatial Audio Capabilities", symbol: "headphones", rows: [
                .init(label: "Rendering mode", value: "PREVIEW · not a headphone test"),
            ]),
            .init(title: "Audio Engine", symbol: "waveform", rows: [
                .init(label: "Backend", value: "PREVIEW · no engine attached"),
            ]),
            .init(title: "Event Log", symbol: "list.bullet", rows: [
                .init(label: "Events", value: "PREVIEW · no events recorded"),
            ]),
        ]
    }
}

#Preview("01 Welcome · disconnected · light") { DiagnosticPreview(page: .disconnected) }
#Preview("01 Welcome · disconnected · dark") { DiagnosticPreview(page: .disconnected, dark: true) }
#Preview("02 Welcome · connected · light") { DiagnosticPreview(page: .connected) }
#Preview("02 Welcome · connected · dark") { DiagnosticPreview(page: .connected, dark: true) }
#Preview("03 Preparation · incomplete · light") { DiagnosticPreview(page: .preparing) }
#Preview("03 Preparation · incomplete · dark") { DiagnosticPreview(page: .preparing, dark: true) }
#Preview("04 Preparation · complete · light") { DiagnosticPreview(page: .ready) }
#Preview("04 Preparation · complete · dark") { DiagnosticPreview(page: .ready, dark: true) }
#Preview("05 Stereo · light") { DiagnosticPreview(page: .stereo) }
#Preview("05 Stereo · dark") { DiagnosticPreview(page: .stereo, dark: true) }
#Preview("06 Fixed · light") { DiagnosticPreview(page: .fixed) }
#Preview("06 Fixed · dark") { DiagnosticPreview(page: .fixed, dark: true) }
#Preview("07 Head Tracked · light") { DiagnosticPreview(page: .tracked) }
#Preview("07 Head Tracked · dark") { DiagnosticPreview(page: .tracked, dark: true) }
#Preview("08 Results · light") { DiagnosticPreview(page: .results) }
#Preview("08 Results · dark") { DiagnosticPreview(page: .results, dark: true) }
#Preview("09 Advanced · light") { DiagnosticPreview(page: .advanced) }
#Preview("09 Advanced · dark") { DiagnosticPreview(page: .advanced, dark: true) }
#Preview("10 Results · accessibility") {
    DiagnosticPreview(page: .results).environment(\.dynamicTypeSize, .accessibility3)
}
#Preview("11 Head Tracked · accessibility") {
    DiagnosticPreview(page: .tracked, dark: true).environment(\.dynamicTypeSize, .accessibility3)
}
#Preview("12 Welcome · compact") {
    DiagnosticPreview(page: .disconnected).frame(width: 320, height: 568)
}
#endif
