import SwiftUI
import YTMCore
import YTMPlayback

/// One expanded player with three states on it: the artwork, the lyrics, or the queue. The lyrics can give up the
/// controls for the words, and the same session carries on whichever is in view. iPhone Duo keeps its own layouts.
///
/// Lyrics use the safe area and a fixed header; their viewport takes only the space the existing controls leave.
/// The artwork keeps its independent layout, and the queue shares the player's surface and its lower controls.
struct NowPlayingScreen: View {
    /// 7.5% of a 430 pt phone, as the references measure it.
    static let padding: CGFloat = 32

    private typealias Stage = PlayerPresentationMode

    private enum Layout {
        case phone, sideBySide, stand
    }

    private nonisolated struct Shape: Equatable {
        var isWide = false
        var isStood = false
        /// Until measured, a regular width may yet turn out side by side or stood.
        var measured = false
    }

    /// The screen's own size, which the heights the references give are a share of.
    private nonisolated struct Space: Equatable {
        var width: CGFloat = 0
        var height: CGFloat = 0
        /// The status bar's own room: where the art begins, with its blurred fill above it.
        var top: CGFloat = 0
    }

    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var stage = Stage.artwork
    /// The side panel's tab beside the player, on iPhone Duo open.
    @State private var panel = PanelTab.upNext
    /// Lyrics alone, the controls given up for the words.
    @State private var immersive = false
    @State private var shape = Shape()
    @State private var space = Space()

    private var playerTheme: Theme {
        // The player always uses Black, including its accent contrast, independently of page appearance.
        var settings = app.settings.value
        settings.look = .black
        return Theme(settings: settings, artworkAccent: app.artwork?.vivid, system: .dark)
    }

    var body: some View {
        let theme = playerTheme
        Group {
            if let track = app.player.current {
                if #available(iOS 27.1, *), layout == .stand {
                    stand(track)
                } else if #available(iOS 27.1, *), layout == .sideBySide {
                    sideBySide(track)
                } else {
                    phone(track)
                }
            }
        }
        // The artwork colours sit above this floor, so uncovered edges never show the window's black.
        .background { PlayerBackdrop(calmed: true, lyrics: lyricsShown) }
        .background { theme.panel.ignoresSafeArea() }
        // The screen's whole height, status bar and home indicator included, which the heights are a share of.
        .background {
            Color.clear
                .ignoresSafeArea()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { space.height = $0 }
        }
        .onGeometryChange(for: Shape.self) { proxy in
            Shape(isWide: proxy.size.width > proxy.size.height, isStood: Fold.isStood(proxy), measured: true)
        } action: { shape = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { space.width = $0 }
        // The status bar's room, which the art begins under rather than running up to the physical edge.
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { space.top = $0 }
        // Override both our palette and native controls, only inside this presentation.
        .environment(\.theme, theme)
        .environment(\.colorScheme, .dark)
        .tint(theme.accent)
        .preferredColorScheme(.dark)
        .sheet(item: Binding { app.nowPlayingPicker } set: { app.nowPlayingPicker = $0 }) {
            // Library sheets still follow the page appearance, not the player's fixed palette.
            PlaylistPickerSheet(track: $0)
                .environment(\.theme, app.theme)
                .environment(\.colorScheme, app.theme.colorScheme)
                .tint(app.theme.accent)
                .preferredColorScheme(app.theme.colorScheme)
                .cappedTypeSize()
        }
        .onAppear { app.nowPlayingShown = true }
        .onDisappear {
            app.nowPlayingShown = false
            app.player.showsLyrics = false
        }
        // Set here, not as the lyrics appear, as opening or closing the phone swaps lyrics views in no set order.
        .onChange(of: lyricsShown, initial: true) { app.player.showsLyrics = $1 }
        // The same as the tap on the space around the phrases, for VoiceOver.
        .accessibilityAction(named: immersive ? "Show controls" : "Hide controls") {
            if stage == .lyrics { toggleImmersive() }
        }
        .modifier(FoldToScrub(isSideBySide: layout == .sideBySide))
    }

    private var layout: Layout {
        if Fold.isSplit(sizeClass, isWide: shape.isWide) { return .sideBySide }
        return sizeClass == .regular && shape.isStood ? .stand : .phone
    }

    private var lyricsShown: Bool {
        stage == .lyrics || (layout == .sideBySide && panel == .lyrics)
    }

    /// The handle's box, so its capsule centres where the references put it: 7.2% of the screen's height.
    private var handleTop: CGFloat {
        guard space.height > 0 else { return 30 }
        return max(6, space.height * 0.072 - 22)
    }

    // MARK: - The phone

    @ViewBuilder private func phone(_ track: Track) -> some View {
        PlayerPhonePresentation(
            track: track, mode: $stage, immersive: $immersive,
            safeTop: space.top, handleTop: handleTop, close: { dismiss() }
        )
    }

    private func show(_ next: Stage) {
        guard stage != next else { return }
        // Each presentation channel owns its animation; no global spring reaches controls or the lyrics engine.
        stage = next
        if next != .lyrics { immersive = false }
    }

    private func toggleImmersive() {
        guard stage == .lyrics else { return }
        withAnimation(reduceMotion ? nil : Theme.normal) { immersive.toggle() }
    }

    // MARK: - iPhone Duo

    @available(iOS 27.1, *)
    private func sideBySide(_ track: Track) -> some View {
        ArrangementView {
            VStack(spacing: 0) {
                LargeArtwork(track: track, moves: true)
                    .padding(Self.padding)
                PlayerControls(
                    track: track, bottom: 4,
                    lyricsActive: panel == .lyrics, queueActive: panel == .upNext,
                    onLyrics: { panel = .lyrics }, onQueue: { panel = .upNext }
                )
            }
        } secondary: {
            SidePanel(tab: panel, isShown: true, select: { panel = $0 }, close: nil)
        }
        .arrangementViewStyle(.split)
    }

    /// Stood, the upright half is out of reach, so every control is on the flat one.
    @available(iOS 27.1, *)
    private func stand(_ track: Track) -> some View {
        ArrangementView {
            if stage == .lyrics {
                LyricsPanel(close: { show(.artwork) })
            } else {
                LargeArtwork(track: track, moves: true)
                    .padding(Self.padding)
            }
        } secondary: {
            VStack(spacing: 0) {
                if stage == .queue {
                    UpNextPanel(isShown: true, actionsBelow: false) { show(.artwork) }
                        .equatable()
                } else {
                    PlayerHandle { dismiss() }
                        .frame(maxWidth: .infinity, alignment: .center)
                    PlayerControls(
                        track: track, bottom: 4,
                        lyricsActive: stage == .lyrics, queueActive: false,
                        onLyrics: { show(stage == .lyrics ? .artwork : .lyrics) },
                        onQueue: { show(.queue) }
                    )
                }
            }
        }
        .arrangementViewStyle(.split)
    }
}
