import SwiftUI

/// A brief word over the content, as Apple Music gives one: a small glass capsule, centred, with the sentence inside it
/// and nothing else. No plate, no accent bar, no glyph and no buttons.
struct ToastView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        // The container lets one note turn into the next as a single piece of glass, rather than two crossing over.
        GlassEffectContainer(spacing: 12) {
            ZStack {
                if let toast = app.toast {
                    Text(toast.message)
                        .scaledFont(14, weight: .medium)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 18)
                        // The capsule hugs the sentence: a minimum height for one line, and air around it either way.
                        .frame(minHeight: 38)
                        .glassEffect(.regular, in: Capsule())
                        .frame(maxWidth: 480)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 12)
                        .id(toast.id)
                        // It arrives from just under its own place, so it reads as a note handed up rather than a panel
                        // sliding in.
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                        .accessibilityAddTraits(.isStaticText)
                }
            }
        }
        .animation(.smooth(duration: 0.32), value: app.toast)
        .allowsHitTesting(false)
    }
}
