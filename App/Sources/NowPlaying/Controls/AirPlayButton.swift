import AVKit
import SwiftUI

/// The app's own glyph under an invisible system route picker, as iOS offers no other way to open it.
struct AirPlayButton: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Image(systemName: "airplay.audio")
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(theme.text)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .overlay { RoutePicker() }
            // The picker speaks for itself; the picture is only the look of it.
            .accessibilityHidden(true)
    }
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .clear
        picker.activeTintColor = .clear
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {}

    /// Fills the button, not just the picker's glyph.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: AVRoutePickerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
