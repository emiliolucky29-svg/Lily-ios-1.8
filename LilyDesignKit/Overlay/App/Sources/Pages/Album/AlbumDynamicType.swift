import SwiftUI

/// The rest of the app caps text sizes for its older fixed-height rows. Album rows grow, so restore the system's
/// full accessibility range locally rather than changing the player or other screens.
struct AlbumDynamicType: ViewModifier {
    @State private var category = UIApplication.shared.preferredContentSizeCategory

    func body(content: Content) -> some View {
        content
            .environment(\.dynamicTypeSize, size)
            .onReceive(NotificationCenter.default.publisher(for: UIContentSizeCategory.didChangeNotification)) { _ in
                category = UIApplication.shared.preferredContentSizeCategory
            }
    }

    private var size: DynamicTypeSize {
        switch category {
        case .extraSmall: .xSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .extraLarge: .xLarge
        case .extraExtraLarge: .xxLarge
        case .extraExtraExtraLarge: .xxxLarge
        case .accessibilityMedium: .accessibility1
        case .accessibilityLarge: .accessibility2
        case .accessibilityExtraLarge: .accessibility3
        case .accessibilityExtraExtraLarge: .accessibility4
        case .accessibilityExtraExtraExtraLarge: .accessibility5
        default: .large
        }
    }
}
