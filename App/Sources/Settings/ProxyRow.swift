import SwiftUI
import YTMCore

/// The user's own proxy. Every session takes the one saved as it is made, so a change applies from Lily's next start.
struct ProxyRow: View {
    @Environment(\.theme) private var theme
    /// Nil while the Keychain is read.
    @State private var saved: (address: String?, pending: Bool)?
    @State private var text = ""
    /// Why the address typed won't do, kept until it is edited.
    @State private var failure = ""

    var body: some View {
        SettingRow(label: "Proxy", detail: failure, stacked: true) {
            HStack(spacing: 10) {
                TextField("Proxy address", text: $text, prompt: Text(saved?.address ?? "http://host:port").foregroundStyle(theme.textDim))
                    .keyboardType(.URL)
                    .settingField()
                    // A mistyped address stays to be corrected. Done on an empty field only puts the keyboard
                    // away, as the field looks filled in by the saved address: clearing is the Clear button's.
                    .onSubmit {
                        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        Task { if await save(text) { text = "" } }
                    }
                if saved?.address != nil {
                    RowAction(title: "Clear") { Task { await save("") } }
                }
            }
        }
        .task { saved = await Proxy.saved() }
        .onChange(of: text) { failure = "" }
    }

    private func save(_ address: String) async -> Bool {
        do {
            saved = try await Proxy.save(address)
            failure = ""
            return true
        } catch {
            failure = error.message
            return false
        }
    }
}
