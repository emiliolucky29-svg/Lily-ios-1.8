import SwiftUI
import YTMCore

/// The expanded player's controls, laid out as Apple Music's: the song and its two buttons, the position, the
/// transport, the volume, and three utilities. Everything else the player can do is in More's menu.
///
/// The gaps are fixed rather than spread, so the rows land where the references put them and the art above takes
/// whatever is left. On the 393 × 852 pt canvas they are calibrated to:
/// title 56.4% H, star 58.7%, progress 65.7%, times 68.1%, transport 76.8%, volume 87.3%, utilities 92.3%.
struct PlayerControls: View {
    let track: Track
    /// Left out where the header already names the song, as the lyrics page's does.
    var showsMeta = true
    /// Under the cover the song's block sits a little higher above the screen's edge than under the lyrics' header.
    var bottom: CGFloat = 12
    var lyricsActive = false
    var queueActive = false
    /// Whether the bar may report a blend between two songs under way, which only the queue's screen's references show.
    var showsMixing = false
    /// Whether the device the sound is going to is named under the buttons, as the queue's second reference has it.
    var showsOutput = false
    /// On the shared phone surface, the route label occupies the space below utilities, never pushes them up.
    var outputOverlaid = false
    var reportsGeometry = false
    /// Reserves the metadata's exact height without drawing it, so the deck never changes height between modes.
    var metaLayoutOnly = false
    let onLyrics: () -> Void
    let onQueue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if showsMeta {
                PlayerMetaRow(track: track, layoutOnly: metaLayoutOnly)
                Color.clear.frame(height: 16)
            }
            PlayerProgress(showsMixing: showsMixing)
                .playerHeroAnchor(.progress, enabled: reportsGeometry)
            Color.clear.frame(height: 36)
            PlayerTransport()
                .playerHeroAnchor(.transport, enabled: reportsGeometry)
            Color.clear.frame(height: 38)
            PlayerVolume()
                .playerHeroAnchor(.volume, enabled: reportsGeometry)
            Color.clear.frame(height: 1)
            PlayerUtilities(lyricsActive: lyricsActive, queueActive: queueActive, onLyrics: onLyrics, onQueue: onQueue)
                .playerHeroAnchor(.utilities, enabled: reportsGeometry)
                .overlay(alignment: .bottom) {
                    if showsOutput && outputOverlaid {
                        AudioOutputName().alignmentGuide(.bottom) { $0[.top] }
                    }
                }
            if showsOutput && !outputOverlaid { AudioOutputName() }
        }
        .padding(.horizontal, NowPlayingScreen.padding)
        .padding(.bottom, bottom)
    }
}

/// Title over artist, with Favourite and More alongside, in that order and no further apart than their own targets.
struct PlayerMetaRow: View {
    let track: Track
    /// The cover the lyrics' and the queue's header puts beside the song.
    var thumbnail: CGFloat?
    /// A weightless measurement of the existing layout for the persistent shared-element layer.
    var layoutOnly = false

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: PlayerCircle.gap) {
            if let thumbnail {
                ArtworkView(url: track.thumbnail, size: thumbnail, radius: thumbnail / 8, shadow: (theme.shadowSoft, 12, 5))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Button { app.openAlbum(of: track) } label: {
                    PlayerHeaderTitle(track: track, layoutOnly: layoutOnly)
                        .scaledFont(21, weight: .semibold)
                        .foregroundStyle(theme.text)
                        .playerHeroAnchor(.largeTitle, enabled: layoutOnly)
                }
                .disabled(track.album == nil)
                Button { app.openArtist(of: track) } label: {
                    Text(track.artistNames)
                        .scaledFont(18)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .playerHeroAnchor(.largeArtist, enabled: layoutOnly)
                }
                .disabled(track.firstArtistId == nil)
            }
            .buttonStyle(PressScale(scale: 0.98))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, PlayerCircle.textGap)
            // The account's own rating, which every surface showing it follows.
            if app.settings.value.ratingButtons {
                FavouriteButton(track: track)
                    .playerHeroAnchor(.largeFavourite, enabled: layoutOnly)
            }
            PlayerMoreButton(track: track)
                .playerHeroAnchor(.largeMore, enabled: layoutOnly)
        }
        // The symbols' own edge sits on the text's margin, as the reference sets them.
        .frame(minHeight: PlayerCircle.target)
        .opacity(layoutOnly ? 0 : 1)
        .allowsHitTesting(!layoutOnly)
        .accessibilityHidden(layoutOnly)
    }
}

/// Lyrics-only metadata and bare symbols; artwork-page metadata and lower controls stay unchanged.
struct LyricsHeaderRow: View {
    let track: Track
    let width: CGFloat
    var layoutOnly = false

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let scale = LyricsLayout.scale(for: width)
        HStack(spacing: 0) {
            Group {
                if layoutOnly { Color.clear }
                else { ArtworkImage(url: track.thumbnail, edge: LyricsLayout.artwork(for: width)) }
            }
                .frame(width: LyricsLayout.artwork(for: width), height: LyricsLayout.artwork(for: width))
                .playerHeroAnchor(.smallArtwork, enabled: layoutOnly)
                .background(theme.highlight)
                .clipShape(RoundedRectangle(cornerRadius: LyricsLayout.artworkRadius * scale, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: LyricsLayout.metadataSpacing * scale) {
                Button { app.openAlbum(of: track) } label: {
                    PlayerHeaderTitle(track: track, layoutOnly: layoutOnly)
                        .scaledFont(LyricsLayout.titleSize * scale, weight: LyricsLayout.titleWeight)
                        .tracking(LyricsLayout.titleTracking * scale)
                        .foregroundStyle(theme.onColour)
                        .playerHeroAnchor(.smallTitle, enabled: layoutOnly)
                }
                .disabled(track.album == nil)
                Button { app.openArtist(of: track) } label: {
                    Text(track.artistNames)
                        .scaledFont(LyricsLayout.artistSize * scale, weight: LyricsLayout.artistWeight)
                        .foregroundStyle(theme.onColour.opacity(LyricsLayout.artistOpacity))
                        .playerHeroAnchor(.smallArtist, enabled: layoutOnly)
                }
                .disabled(track.firstArtistId == nil)
            }
            .buttonStyle(.plain)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, LyricsLayout.metadataGap * scale)
            HStack(spacing: LyricsLayout.buttonGap * scale) {
                if app.settings.value.ratingButtons {
                    FavouriteButton(track: track, compact: true, scale: scale)
                        .playerHeroAnchor(.smallFavourite, enabled: layoutOnly)
                }
                PlayerMoreButton(track: track, compact: true, scale: scale)
                    .playerHeroAnchor(.smallMore, enabled: layoutOnly)
            }
        }
        // Targets extend past the visual margin. At 393 pt their centres are 297 and 345, not the hitbox edges.
        .padding(.trailing, -(LyricsLayout.buttonTarget(scale: scale) / 2 - LyricsLayout.buttonTrailingInset * scale))
        .opacity(layoutOnly ? 0 : 1)
        .allowsHitTesting(!layoutOnly)
        .accessibilityHidden(layoutOnly)
    }
}

/// Placeholder typography matches the marquee's sizing Text, without creating an invisible animation clock.
private struct PlayerHeaderTitle: View {
    let track: Track
    let layoutOnly: Bool

    var body: some View {
        if layoutOnly { Text(verbatim: track.title).lineLimit(1) }
        else { PlayerMarqueeTitle(title: track.title, songID: track.id) }
    }
}

/// The bare symbols Favourite and More draw over the artwork, inside targets large enough to hit.
private enum PlayerCircle {
    static let target: CGFloat = 44
    /// The symbols' own size, as the reference draws them: larger than the old circles' 17 pt glyphs.
    static let glyph: CGFloat = 22
    /// Their centres, close enough to read as one pair and far enough not to merge.
    static let gap: CGFloat = 4
    /// From the song's title and artist to the star.
    static let textGap: CGFloat = 8
}

/// The song's like, as Lily's rating: the star filled once it is the account's liked song.
struct FavouriteButton: View {
    let track: Track
    var compact = false
    var scale: CGFloat = 1

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let liked = app.rating(of: track) == .like
        Button { app.rate(track, liked ? .none : .like) } label: {
            PlayerCircleLabel(compact: compact, scale: scale) {
                if compact {
                    Image(systemName: liked ? "star.fill" : "star")
                        .font(.system(size: LyricsLayout.starSize * scale, weight: .semibold))
                        .foregroundStyle(theme.onColour)
                } else {
                    Image(systemName: liked ? "star.fill" : "star")
                        .font(.system(size: PlayerCircle.glyph, weight: .semibold))
                        .foregroundStyle(theme.text)
                }
            }
        }
        .buttonStyle(PressScale(scale: 0.9))
        .disabled(!app.isSignedIn)
        // Dimmed rather than hidden: liking needs the account it counts towards.
        .opacity(compact || app.isSignedIn ? 1 : 0.55)
        .accessibilityLabel(liked ? "Remove from liked songs" : "Like")
        .accessibilityAddTraits(liked ? .isSelected : [])
    }
}

/// The symbol Favourite and More wear, inside a target large enough to hit: no plate over the artwork.
private struct PlayerCircleLabel<Content: View>: View {
    var compact = false
    var scale: CGFloat = 1
    @ViewBuilder let content: Content

    var body: some View {
        if compact {
            content
                .frame(width: LyricsLayout.buttonTarget(scale: scale), height: LyricsLayout.buttonTarget(scale: scale))
                .contentShape(Rectangle())
        } else {
            content
                .frame(width: PlayerCircle.target * scale, height: max(PlayerCircle.target, PlayerCircle.target * scale))
                .contentShape(Rectangle())
        }
    }
}

/// Immediately after the star, and the same menu the song has anywhere else.
struct PlayerMoreButton: View {
    let track: Track
    var compact = false
    var scale: CGFloat = 1

    @Environment(\.theme) private var theme

    var body: some View {
        Menu {
            PlayerMenu(track: track)
        } label: {
            PlayerCircleLabel(compact: compact, scale: scale) {
                if compact {
                    Image(systemName: "ellipsis")
                        .font(.system(size: LyricsLayout.moreSize * scale, weight: .bold))
                        .foregroundStyle(theme.onColour)
                } else {
                    Image(systemName: "ellipsis")
                        .font(.system(size: PlayerCircle.glyph, weight: .semibold))
                        .foregroundStyle(theme.text)
                }
            }
        }
        .buttonStyle(.plain)
        // A menu left open when the song changes closes, rather than acting on the song before it.
        .id(track.id)
        .accessibilityLabel("More")
    }
}

/// The bar, thick and rounded, with what has been heard at the left, what is left at the right, and the player's own
/// state between them where it reports one.
struct PlayerProgress: View {
    /// Whether the bar's centre may say a blend between two songs is running, which no other state claims.
    var showsMixing = false

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    /// Where the bar is being dragged to, as a fraction of the song.
    @State private var scrubbing: Double?

    var body: some View {
        let player = app.player
        let length = player.duration
        Playhead(interval: 0.25, held: scrubbing != nil) { time in
            let position = scrubbing.map { $0 * length } ?? time
            // The labels sit close under the bar, inside the room its own drag area keeps.
            VStack(spacing: -9) {
                AppleMusicSlider(
                    value: length > 0 ? position / length : 0,
                    buffered: player.bufferedFraction,
                    valueText: "\(Self.clock(position)) of \(Self.clock(length))",
                    barHeight: 7,
                    changed: { scrubbing = $0 }
                ) { fraction in
                    player.seek(to: fraction * length)
                    scrubbing = nil
                }
                .disabled(length <= 0)
                .accessibilityLabel("Position")
                HStack(spacing: 8) {
                    Text(Self.clock(position))
                    Spacer(minLength: 4)
                    state
                    Spacer(minLength: 4)
                    Text(length > 0 ? "-\(Self.clock(max(length - position, 0)))" : "-:--")
                }
                .scaledFont(12)
                .foregroundStyle(theme.textSecondary)
                .monospacedDigit()
                // The bar above says the same to VoiceOver, and takes the taps the labels must not.
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
        }
    }

    /// Only what the player really reports: a blend running, or the stream being fetched. The format lives in More's
    /// menu. "Mixing" is never shown for a transition that is merely switched on.
    @ViewBuilder private var state: some View {
        if showsMixing, app.player.isMixing {
            Text("Mixing")
        } else if app.player.isBuffering {
            Text("Loading")
        }
    }

    private static func clock(_ seconds: Double) -> String {
        Formatting.duration(Int(max(seconds, 0).rounded()))
    }
}

/// Previous, play or pause and next, in white, with no plate behind them.
struct PlayerTransport: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    /// The ends sit in from the bar's own margins, as the references' 24% and 76% put them.
    private static let edge: CGFloat = 36

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.edge)
            skip("backward.fill") { app.player.previous() }
                .accessibilityLabel("Previous")
            Spacer(minLength: 0)
            PlayerPlayPause(size: 68)
            Spacer(minLength: 0)
            skip("forward.fill") { app.player.next() }
                .accessibilityLabel("Next")
            Color.clear.frame(width: Self.edge)
        }
        .frame(height: 60)
    }

    /// The system's own skip glyph, in the weight the play and pause beside it carry, in a box large enough to hit.
    private func skip(_ symbol: String, action: @escaping () -> Void) -> some View {
        FeedbackButton(feedback: .skip, action: action) {
            Image(systemName: symbol)
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(theme.text)
                .frame(width: 52, height: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.88, animation: .easeOut(duration: 0.09)))
    }
}

/// The song's two states, large enough to read at a glance and to hit without a disc to aim at.
struct PlayerPlayPause: View {
    let size: CGFloat

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    /// Counted here, as a tap that starts loading swaps the button for the spinner before its own haptic plays.
    @State private var taps = 0

    var body: some View {
        let player = app.player
        ZStack {
            if player.isBuffering {
                Spinner(size: size * 0.55)
            } else {
                FeedbackButton(feedback: nil) {
                    taps += 1
                    player.togglePlayPause()
                } label: {
                    // The system's own glyph, which stands a little taller than the two skips beside it.
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size * 0.74, weight: .semibold))
                        .foregroundStyle(theme.text)
                        .frame(width: size, height: size)
                        .contentShape(Circle())
                }
                .buttonStyle(PressScale(scale: 0.92))
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            }
        }
        .frame(width: size, height: size)
        .sensoryFeedback(.play, trigger: taps)
    }
}

/// The phone's own volume, with a speaker either side: muting at the left, standing for the sound at the right.
struct PlayerVolume: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var volume = SystemVolume()
    /// A finger on the bar, which opens the two speakers out and brings them up towards white with it.
    @State private var interacting = false
    /// What the finger has asked for, drawn instead of the system's level while it is down. iOS keeps its own volume in
    /// sixteenths, so a bar drawn from it steps between them under the finger instead of following it.
    @State private var scrubbed: Double?

    /// Small enough that the track itself reaches nearly the width the references give it.
    private static let speaker: CGFloat = 24
    /// How far each speaker steps out, which is what the bar takes on at one end as it widens.
    private static let speakerShift: CGFloat = 5

    var body: some View {
        let player = app.player
        let muted = app.settings.value.muted
        HStack(spacing: 9) {
            // The system's own speakers: none of its waves at the quiet end, three at the loud one, so the row reads
            // as one icon set. The left one still mutes, and shows that it has. Both stay smaller than their own frame,
            // which is what keeps them clear of the track.
            Button { player.toggleMute() } label: {
                speaker(muted ? "speaker.slash.fill" : "speaker.fill", size: 13.5)
                    .frame(width: Self.speaker)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScale(scale: 0.88, animation: .easeOut(duration: 0.09)))
            .accessibilityLabel(muted ? "Unmute" : "Mute")
            .offset(x: interacting ? -Self.speakerShift : 0)
            .animation(reduceMotion ? nil : PlayerSlider.spring, value: interacting)
            AppleMusicSlider(
                value: scrubbed ?? (muted ? 0 : Double(volume.level)), valueText: muted ? "Muted" : nil,
                barHeight: 6,
                onTouch: { touching in
                    interacting = touching
                    // The system's own level, which the side buttons move too, takes the bar back once the finger is up.
                    if !touching { scrubbed = nil }
                },
                changed: { value in
                    scrubbed = value
                    setVolume(value)
                },
                committed: { value in
                    scrubbed = value
                    setVolume(value)
                }
            )
            .accessibilityLabel("Volume")
            .background { SystemVolumeView(volume: volume).frame(width: 1, height: 1).accessibilityHidden(true) }
            speaker("speaker.wave.3.fill", size: 14.5)
                .frame(width: Self.speaker)
                .offset(x: interacting ? Self.speakerShift : 0)
                .animation(reduceMotion ? nil : PlayerSlider.spring, value: interacting)
                .accessibilityHidden(true)
        }
        .frame(height: 44)
    }

    /// A speaker at the bar's own grey, brought towards white as the bar is held. Two copies crossfaded rather than
    /// one recoloured, so no change of colour can jump.
    private func speaker(_ symbol: String, size: CGFloat) -> some View {
        ZStack {
            Image(systemName: symbol).foregroundStyle(theme.textSecondary)
            Image(systemName: symbol).foregroundStyle(theme.text).opacity(interacting ? 1 : 0)
        }
        .font(.system(size: size, weight: .semibold))
    }

    /// Moving the slider unmutes, as it would on a muted phone.
    private func setVolume(_ value: Double) {
        if app.settings.value.muted { app.player.toggleMute() }
        volume.set(Float(value))
    }
}

/// Lyrics, the output and the queue, at the foot; the one in view wears the light disc.
struct PlayerUtilities: View {
    var lyricsActive = false
    var queueActive = false
    let onLyrics: () -> Void
    let onQueue: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    /// The ends sit in from the bar's own margins, as the references' 21% and 79% put them.
    private static let edge: CGFloat = 30
    private static let disc: CGFloat = 40
    private static let target: CGFloat = 44
    /// Half the ink rather than all of it, so the page in view reads as chosen without shouting over the song.
    private static let discFill: CGFloat = 0.5
    /// The three at rest: the row waits under the song rather than competing with it, and darkens nothing else.
    private static let idle: CGFloat = 0.7

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.edge)
            Button(action: onLyrics) { icon("quote.bubble", active: lyricsActive) }
                .buttonStyle(PressScale(scale: 0.9))
                .accessibilityLabel("Lyrics")
                .accessibilityAddTraits(lyricsActive ? .isSelected : [])
            Spacer(minLength: 0)
            AirPlayButton()
                .opacity(Self.idle)
            Spacer(minLength: 0)
            Button(action: onQueue) {
                icon("list.bullet", active: queueActive)
                    // Shuffle and repeat, which used to take a bar of their own, read beside the queue.
                    .overlay(alignment: .topTrailing) {
                        if let mode {
                            IconView(icon: mode, size: 13, colour: theme.textSecondary)
                                .offset(x: 7, y: -7)
                                .accessibilityHidden(true)
                        }
                    }
            }
            .buttonStyle(PressScale(scale: 0.9))
            .accessibilityLabel("Queue")
            .accessibilityValue(modeName)
            .accessibilityAddTraits(queueActive ? .isSelected : [])
            Color.clear.frame(width: Self.edge)
        }
        .frame(height: Self.target)
    }

    /// A speech bubble with its quotes, waves and a triangle at the output, and a bulleted list for the queue.
    private func icon(_ symbol: String, active: Bool) -> some View {
        ZStack {
            if active {
                Circle()
                    .fill(theme.text.opacity(Self.discFill))
                    .frame(width: Self.disc, height: Self.disc)
            }
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(active ? theme.panel : theme.text.opacity(Self.idle))
        }
        .frame(width: Self.disc, height: Self.disc)
        .frame(width: Self.target, height: Self.target)
        .contentShape(Circle())
    }

    /// Shuffle first, as the setting that changes the queue most; nil while both are off.
    private var mode: Icon? {
        let settings = app.settings.value
        if settings.shuffle != .off { return settings.shuffle == .smart ? .sparkle : .shuffle }
        switch settings.repeatMode {
        case .off: return nil
        case .all: return .repeat
        case .one: return .repeatOne
        }
    }

    private var modeName: String {
        let settings = app.settings.value
        let repeatName = switch settings.repeatMode {
        case .off: "Repeat off"
        case .all: "Repeat all"
        case .one: "Repeat one"
        }
        guard settings.shuffle != .off else { return repeatName }
        let shuffleName = settings.shuffle == .smart ? "Smart shuffle on" : "Shuffle on"
        return "\(shuffleName), \(repeatName.lowercased())"
    }
}

/// The sheet's own handle, which also closes it: the way out the references leave at the top of the player.
struct PlayerHandle: View {
    let close: () -> Void
    var quiet = false
    var scale: CGFloat = 1

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: close) {
            Capsule()
                .fill(quiet ? theme.onColour.opacity(LyricsLayout.handleOpacity) : theme.text.opacity(0.6))
                .shadow(color: .black.opacity(quiet ? 0 : 0.3), radius: 4, y: 1)
                .frame(width: (quiet ? LyricsLayout.handleWidth : 55) * scale, height: (quiet ? LyricsLayout.handleHeight : 5) * scale)
                .frame(width: 88, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityHint("Closes the player")
    }
}
