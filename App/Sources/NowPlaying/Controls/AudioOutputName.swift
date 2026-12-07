import AVFoundation
import Combine
import SwiftUI

/// The device the sound is going to, named under the player's buttons as Apple Music names it. The phone's own
/// speaker needs no naming, so it shows nothing and takes no room.
struct AudioOutputName: View {
    @Environment(\.theme) private var theme
    @State private var name: String?

    var body: some View {
        Group {
            if let name {
                Text(name)
                    .scaledFont(12)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .transition(.opacity)
            }
        }
        .task { update() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            update()
        }
    }

    private func update() {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first
        let name = output.flatMap { output -> String? in
            switch output.portType {
            case .builtInSpeaker, .builtInReceiver: nil
            default: output.portName
            }
        }
        guard name != self.name else { return }
        withAnimation(Theme.normal) { self.name = name }
    }
}
