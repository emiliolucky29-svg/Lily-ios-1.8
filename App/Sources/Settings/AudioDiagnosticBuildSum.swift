import CryptoKit
import Foundation
import SwiftUI
import Synchronization
import UIKit

/// The running app's own binary checksum, so this install can be told apart from another build even with no commit to
/// point at. Read once, off the main actor, from the app's own file; an .ipa can't hold the hash of itself.
enum AudioDiagnosticBuildSum {
    private static let cached = Mutex<String?>(nil)

    static var value: String? { cached.withLock { $0 } }

    /// A megabyte at a time, so nothing holds the whole 9 MB bundle in memory at once.
    static func hash() async -> String? {
        if let value = cached.withLock({ $0 }) { return value }
        guard let url = Bundle.main.executableURL else { return nil }
        let value = await Task.detached(priority: .utility) { () -> String? in
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
        if let value { cached.withLock { $0 = value } }
        return value
    }
}

/// Shown with the app's identity: its own checksum, copied or shared, and why the .ipa's lives beside the file.
struct AudioDiagnosticBuildSumRow: View {
    @Environment(\.theme) private var theme
    @State private var value: String?
    @State private var unreadable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DiagnosticKeyValueRow(
                label: "App binary SHA-256",
                value: value ?? (unreadable ? "unavailable" : "reading…")
            )
            if let value {
                HStack(spacing: 20) {
                    Button {
                        UIPasteboard.general.string = value
                    } label: {
                        Label("Copy checksum", systemImage: "doc.on.doc")
                            .scaledFont(14, weight: .medium)
                            .frame(minHeight: 44)
                    }
                    ShareLink(item: "Lily \(AudioDiagnosticIdentity.fields.first?.value ?? "") build, app binary SHA-256 \(value)") {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .scaledFont(14, weight: .medium)
                            .frame(minHeight: 44)
                    }
                }
                .foregroundStyle(theme.textSecondary)
                .buttonStyle(DiagnosticPress())
            }
            Text("A file can't hold the hash of the .ipa it is inside. The .ipa's own SHA-256 is written beside it, as artifacts/Lily.ipa.sha256, and checked on the Mac before it is installed.")
                .scaledFont(DiagnosticLayout.caption)
                .foregroundStyle(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            guard AudioDiagnosticBuildSum.value == nil else { return }
            value = await AudioDiagnosticBuildSum.hash()
            unreadable = value == nil
        }
    }
}
