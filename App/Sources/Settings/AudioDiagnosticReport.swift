import SwiftUI

/// Bundled with the app, so the complete report and device protocol remain available in airplane mode. Nothing of
/// its content is changed here, only its presentation.
struct AudioDiagnosticReport: View {
    private let resource: String
    private let title: String
    @Environment(\.theme) private var theme
    @State private var content: String?
    @State private var unavailable = false

    init(resource: String = "native-spatial-audio", title: String = "Technical report") {
        self.resource = resource
        self.title = title
    }

    var body: some View {
        Group {
            if let content {
                DiagnosticScreen(topInset: 26) {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(Self.blocks(content).enumerated()), id: \.offset) { _, block in
                            paragraph(block)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ZStack {
                    DiagnosticPalette(theme: theme).surface.ignoresSafeArea()
                    if unavailable {
                        ContentUnavailableView(
                            "Report unavailable", systemImage: "doc.text",
                            description: Text("The bundled diagnostic report could not be read.")
                        )
                    } else {
                        ProgressView()
                    }
                }
            }
        }
        .navigationTitle(title)
        .toolbar(.visible, for: .navigationBar)
        .textSelection(.enabled)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let content {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: content) {
                        Label("Share report", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .task { load() }
    }

    private func load() {
        guard content == nil else { return }
        guard let url = Bundle.main.url(forResource: resource, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            unavailable = true
            return
        }
        content = text
    }

    /// One block of the report, drawn as the report already writes it: its headings, its tables, its code and its
    /// paragraphs, with no content added or dropped.
    @ViewBuilder private func paragraph(_ block: String) -> some View {
        if block.hasPrefix("## ") {
            Text(String(block.dropFirst(3)))
                .scaledFont(22, weight: .semibold)
                .foregroundStyle(theme.text)
                .padding(.top, 10)
                .fixedSize(horizontal: false, vertical: true)
        } else if block.hasPrefix("### ") {
            Text(String(block.dropFirst(4)))
                .scaledFont(17, weight: .semibold)
                .foregroundStyle(theme.text)
                .padding(.top, 2)
                .fixedSize(horizontal: false, vertical: true)
        } else if block.hasPrefix("#### ") {
            Text(String(block.dropFirst(5)))
                .scaledFont(DiagnosticLayout.body, weight: .medium)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if block.hasPrefix("> ") {
            Text(.init(Self.quote(block)))
                .scaledFont(DiagnosticLayout.body)
                .foregroundStyle(theme.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        } else if block.hasPrefix("```") || block.hasPrefix("|") {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(Self.code(block))
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(theme.text)
                    .lineSpacing(2)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(14)
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.ink.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(theme.ink.opacity(0.06), lineWidth: 0.5)
                    )
            )
        } else {
            Text(.init(block))
                .scaledFont(DiagnosticLayout.body)
                .foregroundStyle(theme.text)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A quote keeps its own lines.
    private static func quote(_ block: String) -> String {
        block
            .components(separatedBy: "\n")
            .map { $0.hasPrefix("> ") ? String($0.dropFirst(2)) : $0 }
            .joined(separator: "\n")
    }

    /// A fenced block without its own fence, as its ticks are the report's markup, not its words.
    private static func code(_ block: String) -> String {
        var lines = block.components(separatedBy: "\n")
        if let first = lines.first, first.hasPrefix("```") {
            lines.removeFirst()
        }
        if let last = lines.last, last.hasPrefix("```") {
            lines.removeLast()
        }
        // A table keeps its own pipes, and each row its own line.
        return lines.joined(separator: "\n")
    }

    /// Split where the report starts a new paragraph, as it already does, without its own title, which the page names.
    private static func blocks(_ content: String) -> [String] {
        var blocks = content.components(separatedBy: "\n\n").filter { !$0.isEmpty }
        if let first = blocks.first, first.hasPrefix("# ") || first.hasPrefix("Title:") {
            blocks.removeFirst()
        }
        return blocks
    }
}
