import AVFoundation
import SwiftUI
import UIKit
import YTMAudio
import YTMCore
import YTMPlayback

/// Everything the audio session and the running engine report, with the manual comparisons and captures. This page
/// only presents them: nothing here is read by the render callback or changes a setting.
struct AudioDiagnosticAdvanced: View {
    let session: AudioDiagnosticSession
    /// The eight A–D checks live here now: the new comparison leads, and the variants stay for a closer look.
    let openVariants: () -> Void

    /// Bundled technical notes, read offline in the same screen as the rest of Advanced Diagnostics.
    private struct Document: Identifiable {
        let id: String
        let title: String
        let label: String
        let symbol: String
    }

    private static let documents: [Document] = [
        Document(id: "audio-diagnostics-spatial-design", title: "Design notes", label: "Design notes", symbol: "doc.text"),
        Document(
            id: "spatialize-stereo-audit", title: "R7.1 Acoustic Audit", label: "R7.1 acoustic audit",
            symbol: "waveform.path.ecg.rectangle"
        ),
        Document(
            id: "spatialize-stereo-implementation", title: "R7.1 Implementation", label: "R7.1 implementation",
            symbol: "list.bullet.rectangle"
        ),
    ]

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var expanded: Set<String> = []
    @State private var warning: String?
    @State private var toolsExpanded = false
    @State private var r6Report = ""
    @State private var r6Busy = false

    var body: some View {
        DiagnosticScreen(topInset: 24) {
            DiagnosticAdvancedContent(
                sections: AudioDiagnosticReadout.sections(session), loading: session.report.isEmpty,
                warning: warning, expanded: $expanded, toolsExpanded: $toolsExpanded
            ) { tools }
            Button(String(localized: r6Busy ? "spatial.running" : "spatial.probe", table: "Spatial")) {
                r6Busy = true
                Task {
                    r6Report = await Task.detached(priority: .utility) { SpatialProductionProbe.summary() }.value
                    r6Busy = false
                }
            }
            .disabled(r6Busy)
            if !r6Report.isEmpty {
                Text(r6Report).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                ShareLink(item: r6Report) { Text(String(localized: "spatial.share", table: "Spatial")) }
            }
            NavigationLink("Spatial Sound Lab", destination: SpatialSoundLabScreen())
                .padding(.top, 20)
            NavigationLink("AUSpatialMixer PCM test") {
                AppleSpatialDiagnosticScreen()
            }
            .padding(.top, 20)
            identity
                .padding(.top, 26)
            ForEach(Self.documents) { document in
                NavigationLink {
                    AudioDiagnosticReport(resource: document.id, title: document.title)
                } label: {
                    Label(document.label, systemImage: document.symbol)
                        .scaledFont(14, weight: .medium)
                        .foregroundStyle(theme.textSecondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DiagnosticPress())
            }
            .padding(.top, 16)
        }
        .navigationTitle("Advanced Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onDisappear { session.restoreStandard(app.player) }
        .toolbar {
            if !session.report.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: session.report) {
                        Label("Share report", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .task { await session.snapshot(app.player) }
    }

    private var comparisonsEnabled: Bool {
        app.player.current != nil && !app.player.isMixing && !app.player.isBuffering
            && app.settings.value.speed == 1
    }

    /// The app the sound is coming out of: what its bundle and Info.plist say, and whether the identifier this
    /// install runs as is the one it was built as.
    private var identity: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("App Identity & Signing")
                .scaledFont(DiagnosticLayout.body, weight: .medium)
                .foregroundStyle(theme.text)
                .padding(.bottom, 8)
            ForEach(AudioDiagnosticIdentity.fields) { field in
                DiagnosticKeyValueRow(label: field.label, value: field.value)
                    .padding(.vertical, 4)
            }
            AudioDiagnosticBuildSumRow()
                .padding(.top, 16)
            Text("The signature's team, App ID and entitlements can't be read from inside an app; scripts/validate-signed-ipa.sh reads them on a Mac.")
                .scaledFont(DiagnosticLayout.caption)
                .foregroundStyle(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Manual tools")
                .scaledFont(DiagnosticLayout.label, weight: .medium)
                .foregroundStyle(theme.textDim)
                .padding(.bottom, 6)
            DiagnosticActionRow(
                symbol: "camera", title: "Capture snapshot", value: session.busy ? "Reading" : ""
            ) {
                Task { await session.snapshot(app.player) }
            }
            .disabled(session.busy)
            .opacity(session.busy ? 0.4 : 1)
            DiagnosticActionRow(
                symbol: "bookmark", title: "Bookmark current position",
                value: String(format: "%.1f s", session.bookmark)
            ) {
                session.remember(app.player)
            }
            DiagnosticActionRow(symbol: "doc.on.doc", title: "Copy report") {
                UIPasteboard.general.string = session.report
            }
            .disabled(session.report.isEmpty)
            .opacity(session.report.isEmpty ? 0.4 : 1)
            DiagnosticActionRow(symbol: "square.stack.3d.up", title: "Spatial variants A–D", value: "listening test") {
                openVariants()
            }
            ForEach(AudioDiagnosticGraph.allCases, id: \.self) { mode in
                DiagnosticActionRow(
                    symbol: "arrow.left.arrow.right", title: "Compare \(mode.letter)", value: mode.short
                ) {
                    compare(mode)
                }
                .disabled(!comparisonsEnabled)
                .opacity(comparisonsEnabled ? 1 : 0.4)
            }
            ForEach(["Off", "Fixed", "Head Tracked"], id: \.self) { title in
                DiagnosticActionRow(symbol: "checkmark.circle", title: "Mark \(title)") {
                    mark(title)
                }
            }
            Text("A comparison reopens the song at the bookmark and stops playback briefly. Never compare during Automix; C and D omit the limiter.")
                .scaledFont(DiagnosticLayout.caption)
                .foregroundStyle(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DiagnosticLayout.itemGap)
        }
    }

    private func compare(_ mode: AudioDiagnosticGraph) {
        guard session.apply(mode, app.player) else {
            warning = "The comparison couldn't start. Wait for the song to load, stop Automix and keep Speed at 1×, then try again."
            return
        }
        warning = nil
        Task { await session.snapshot(app.player) }
    }

    private func mark(_ title: String) {
        session.record("listening test \(title)", app.player)
    }
}

/// Shared with the preview gallery; the tools closure is the only part that carries live actions.
struct DiagnosticAdvancedContent<Tools: View>: View {
    let sections: [AudioDiagnosticReadout.Section]
    let loading: Bool
    let warning: String?
    @Binding var expanded: Set<String>
    @Binding var toolsExpanded: Bool
    @ViewBuilder let tools: Tools
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            DiagnosticEditorialHeader(title: "Behind the sound", message: "A read-only view of the current session, with manual tools for a closer look.")
            DisclosureGroup(isExpanded: $toolsExpanded) {
                tools.padding(.top, 16)
            } label: {
                Label("Manual tools", systemImage: "slider.horizontal.3")
                    .scaledFont(16, weight: .medium)
                    .foregroundStyle(theme.text)
                    .padding(.vertical, 12)
            }
            .tint(theme.textSecondary)
            if let warning { DiagnosticNotice(text: warning) }
            if loading {
                ProgressView("Reading session…").frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                VStack(spacing: 8) {
                    ForEach(sections) { section in
                        AdvancedSection(section: section, expanded: $expanded)
                    }
                }
            }
        }
    }
}

/// One collapsible group of the report: its title and how many values it holds, opened in place.
private struct AdvancedSection: View {
    let section: AudioDiagnosticReadout.Section
    @Binding var expanded: Set<String>

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isExpanded: Bool { expanded.contains(section.title) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    Text(section.title)
                        .scaledFont(DiagnosticLayout.body, weight: .medium)
                        .foregroundStyle(theme.text)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text("\(section.rows.count)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(theme.textDim)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.textDim)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
                .frame(minHeight: DiagnosticLayout.touch)
                .contentShape(Rectangle())
            }
            .buttonStyle(DiagnosticPress())
            .accessibilityLabel(section.title)
            .accessibilityValue("\(section.rows.count) values")
            .accessibilityAddTraits(isExpanded ? .isSelected : [])
            if isExpanded {
                VStack(alignment: .leading, spacing: DiagnosticLayout.itemGap) {
                    ForEach(section.rows) { row in
                        DiagnosticKeyValueRow(label: row.label, value: row.value)
                    }
                    if let footer = section.footer {
                        Text(footer)
                            .scaledFont(DiagnosticLayout.caption)
                            .foregroundStyle(theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                    }
                }
                .padding(.bottom, 16)
                .padding(.top, 2)
            }
            Rectangle()
                .fill(theme.ink.opacity(0.06))
                .frame(height: 0.5)
        }
    }

    private func toggle() {
        withAnimation(reduceMotion ? nil : Theme.fast) {
            if isExpanded {
                expanded.remove(section.title)
            } else {
                expanded.insert(section.title)
            }
        }
    }
}

/// Splits the existing report into the sections it already names, so nothing technical is dropped or read twice by
/// the engine: only its lines are grouped, and the live route is added beside them.
enum AudioDiagnosticReadout {
    struct Row: Identifiable {
        let id = UUID()
        let label: String
        let value: String
    }

    struct Section: Identifiable {
        let id = UUID()
        let title: String
        let symbol: String
        var rows: [Row]
        var footer: String?
    }

    static func sections(_ session: AudioDiagnosticSession) -> [Section] {
        let report = session.report
        guard !report.isEmpty else { return [] }
        var audioSession: [String] = []
        var route: [String] = []
        var spatial: [String] = []
        var engine: [String] = []
        var format: [String] = []
        var nowPlaying: [String] = []
        var playback: [String] = []
        var probeLines: [String] = []
        var events: [String] = []
        var other: [String] = []

        var inEvents = false
        for line in report.components(separatedBy: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("Recent events") {
                inEvents = true
                continue
            }
            if inEvents {
                events.append(line)
            } else if line.hasPrefix("session ") || line.hasPrefix("rate=") || line.hasPrefix("channels=")
                        || line.hasPrefix("outputLatency=") {
                audioSession.append(line)
            } else if line.hasPrefix("route [") {
                route.append(line)
            } else if line.hasPrefix("backend=") || line.hasPrefix("outputAU ")
                        || line.hasPrefix("player.renderedSample=")
                        || line.hasPrefix("allowedAudioSpatializationFormats=") {
                engine.append(line)
            } else if line.hasPrefix("player ") || line.hasPrefix("output.input ")
                        || line.hasPrefix("output.hardware ") {
                format.append(line)
            } else if line.hasPrefix("NowPlaying ") || line.hasPrefix("remote ") {
                nowPlaying.append(line)
            } else if line.hasPrefix("controller ") || line.hasPrefix("source=") || line.hasPrefix("generation=")
                        || line.hasPrefix("musicalPosition=") || line.hasPrefix("Note:") {
                playback.append(line)
            } else if line.hasPrefix("probe.") || line.hasPrefix("spatial.") || line.hasPrefix("Spatial renderer comparison") {
                probeLines.append(line)
            } else if line.hasPrefix("Acoustic validation") {
                spatial.append(line)
            } else {
                other.append(line)
            }
        }

        return [
            lines("Audio Session", "waveform", audioSession),
            lines("Output Route", "airplay.audio", route),
            Section(
                title: "Spatial Audio Capabilities", symbol: "headphones",
                rows: capabilities + spatial.map { Row(label: label($0), value: $0) },
                footer: "A route flag and renderingMode don't prove an audible effect, and Fixed and Head Tracked can't be told apart programmatically."
            ),
            lines("Renderer Probe", "square.stack.3d.up", probeLines),
            lines("Audio Engine", "gearshape", engine),
            lines("PCM Format", "waveform.path", format),
            lines("Now Playing", "music.note", nowPlaying),
            lines("Playback State", "play.fill", playback),
            Section(
                title: "Graph Comparison", symbol: "slider.horizontal.3",
                rows: [
                    Row(label: "Comparing", value: session.mode.configuration),
                    Row(label: "Bookmark", value: String(format: "%.1f s", session.bookmark)),
                ],
                footer: "Comparisons are the manual tools above; each reopens the song at the bookmark, or the start if it has changed."
            ),
            lines("Event Log", "list.bullet", events),
            lines("Report", "info.circle", other),
        ].filter { !$0.rows.isEmpty }
    }

    private static func lines(_ title: String, _ symbol: String, _ values: [String]) -> Section {
        Section(title: title, symbol: symbol, rows: values.map { Row(label: label($0), value: $0) })
    }

    private static func label(_ line: String) -> String {
        if line.hasPrefix("session ") { return "Session" }
        if line.hasPrefix("rate=") { return "Rates" }
        if line.hasPrefix("channels=") { return "Channels" }
        if line.hasPrefix("outputLatency=") { return "Latency" }
        if line.hasPrefix("route [") { return "Route" }
        if line.hasPrefix("backend=") { return "Backend" }
        if line.hasPrefix("outputAU ") { return "Output audio unit" }
        if line.hasPrefix("player.renderedSample=") { return "Rendered sample" }
        if line.hasPrefix("allowedAudioSpatializationFormats=") { return "Allowed formats" }
        if line.hasPrefix("player ") { return "Player" }
        if line.hasPrefix("output.input ") { return "Engine input" }
        if line.hasPrefix("output.hardware ") { return "Hardware output" }
        if line.hasPrefix("NowPlaying ") { return "Now Playing" }
        if line.hasPrefix("remote ") { return "Remote commands" }
        if line.hasPrefix("controller ") { return "Controller" }
        if line.hasPrefix("source=") { return "Source" }
        if line.hasPrefix("generation=") { return "Generation" }
        if line.hasPrefix("musicalPosition=") { return "Musical position" }
        if line.hasPrefix("Note:") { return "Note" }
        if line.hasPrefix("Acoustic validation") { return "Acoustic validation" }
        if line.hasPrefix("Spatial renderer comparison") { return "Comparison" }
        if line.hasPrefix("probe.renderer") { return "AVSampleBufferAudioRenderer" }
        if line.hasPrefix("probe.pcm") { return "PCM delivered" }
        if line.hasPrefix("probe.queue") { return "Queue and timebase" }
        if line.hasPrefix("probe.reference") { return "AVPlayer" }
        if line.hasPrefix("probe.answers") { return "Answer" }
        if line.hasPrefix("probe.routes") { return "Routes" }
        if line.hasPrefix("probe.interference") { return "Interference" }
        if line.hasPrefix("probe.note") { return "Note" }
        if line.hasPrefix("OS:") { return "System" }
        if line.hasPrefix("Recent events") { return "Events" }
        return "Report"
    }

    /// The route's own public capabilities, read live: a flag, not proof of an audible effect.
    private static var capabilities: [Row] {
        let session = AVAudioSession.sharedInstance()
        guard let port = session.currentRoute.outputs.first else {
            return [Row(label: "Output route", value: "No audio output")]
        }
        return [
            Row(label: "Port", value: port.portName),
            Row(label: "Port type", value: port.portType.rawValue),
            Row(label: "Channels", value: "\(port.channels?.count ?? 0)"),
            Row(label: "Spatial Audio enabled", value: port.isSpatialAudioEnabled ? "Yes" : "No"),
            Row(label: "Supports multichannel content", value: session.supportsMultichannelContent ? "Yes" : "No"),
            Row(label: "Rendering mode", value: "\(session.renderingMode.rawValue) (not a headphone test)"),
        ]
    }
}
