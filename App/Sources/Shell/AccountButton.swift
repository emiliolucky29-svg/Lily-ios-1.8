import SwiftUI

struct AccountButton: View {
    /// Its tap area outside a toolbar; a toolbar sizes its own.
    var edge: CGFloat?
    var size: CGFloat = 26

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        Button { app.sheet = .settings } label: {
            AccountPhoto(size: size)
                .overlay(alignment: .topTrailing) {
                    if app.hasUpdate {
                        // Ringed, so it shows against the accent fill of a photo still loading.
                        Circle()
                            .fill(theme.accent)
                            .stroke(theme.panel, lineWidth: 1.5)
                            .frame(width: 9, height: 9)
                            .offset(x: 2, y: -2)
                    }
                }
                .frame(width: edge, height: edge)
                .contentShape(Circle())
        }
        .accessibilityLabel("Settings")
        .accessibilityValue(app.hasUpdate ? "Update available" : "")
    }
}

struct AccountPhoto: View {
    let size: CGFloat

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            if app.isSignedIn, let photo = app.account?.photo {
                Circle().fill(theme.accent)
                ArtworkImage(url: photo, edge: size, placeholder: false)
                    .clipShape(Circle())
            } else if app.isSignedIn {
                // Its photo still loading: the accent with a white person on it, as Apple's own is.
                Circle().fill(theme.accent)
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(theme.onColour)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .frame(width: size, height: size)
                    .foregroundStyle(theme.ink.opacity(0.35))
            }
        }
        .frame(width: size, height: size)
    }
}
