import SwiftUI
import YTMAudio

/// The probe runs on this device, off the UI thread, without opening another audio output.
struct AppleSpatialDiagnosticScreen: View {
    @State private var report = "Run a stereo and 5.1 PCM render test on this device. This is an offline test: it does not play sound or change Lily’s production engine."
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Button(busy ? "Rendering…" : "Run PCM test") {
                    busy = true
                    Task {
                        report = await Task.detached(priority: .userInitiated) {
                            AppleSpatialCandidate.diagnosticReport()
                        }.value
                        busy = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
                Text(report)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
            .padding()
        }
        .navigationTitle("AUSpatialMixer PCM")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: report) {
                Label("Share PCM report", systemImage: "square.and.arrow.up")
            }
        }
    }
}
