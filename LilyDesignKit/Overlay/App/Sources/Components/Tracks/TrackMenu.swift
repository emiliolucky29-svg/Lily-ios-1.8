import SwiftUI
import YTMCore

/// The song's own menu wherever it is offered away from the player, in the same order and with the same symbols as
/// the player's: the queue, the download, the account's library, and the song's pages.
struct TrackMenu: View {
    let track: Track

    @Environment(AppModel.self) private var app

    var body: some View {
        // The player says what it queued.
        Button { app.player.playNext([track]) } label: {
            Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        Button { app.player.addToQueue([track]) } label: {
            Label("Add to queue", systemImage: "text.line.last.and.arrowtriangle.forward")
        }
        Button { app.player.startRadio(from: track) } label: {
            Label("Start radio", systemImage: "dot.radiowaves.left.and.right")
        }
        TrackDownloadItem(track: track)

        TrackLibraryMenu(track: track)

        Divider()
        TrackLinks(track: track)
    }
}

struct TrackLinks: View {
    let track: Track

    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.openArtist(of: track) } label: {
            Label("Go to artist", systemImage: "music.mic")
        }
        .disabled(track.firstArtistId == nil)
        Button { app.openAlbum(of: track) } label: {
            Label("Go to album", systemImage: "square.stack")
        }
        .disabled(track.album == nil)
        LinkItems(link: track.link, title: track.title)
        if let artist = track.artists.first { BlockItem(artist: artist) }
    }
}

struct TrackLibraryMenu: View {
    let track: Track

    @Environment(AppModel.self) private var app
    @Environment(\.ownPlaylist) private var ownPlaylist

    var body: some View {
        if app.isSignedIn {
            Divider()
            let rating = app.rating(of: track)
            Button { app.rate(track, .like) } label: {
                Label(
                    rating == .like ? "Remove from liked songs" : "Like",
                    systemImage: rating == .like ? "star.slash" : "star"
                )
            }
            Button { app.rate(track, .dislike) } label: {
                Label(
                    rating == .dislike ? "Remove dislike" : "Dislike",
                    systemImage: rating == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                )
            }
            // Unknown for any but the playing song, so offered to clear.
            if !app.isPlaying(track) {
                Button { app.rate(track, .none) } label: {
                    Label("Remove rating", systemImage: "star.slash")
                }
            }
            Button { app.addToPlaylist(track) } label: {
                Label("Save to playlist", systemImage: "text.badge.plus")
            }
            PinItem(card: Card(song: track))
            if let ownPlaylist {
                Button { app.removeFromPlaylist(track, in: ownPlaylist) } label: {
                    Label("Remove from playlist", systemImage: "text.badge.minus")
                }
            }
        }
    }
}

struct CardMenu: View {
    let card: Card

    @Environment(AppModel.self) private var app

    var body: some View {
        if card.kind != .genre {
            Button { app.play(card) } label: {
                Label("Play", systemImage: "play.fill")
            }
            Button { app.startRadio(from: card) } label: {
                Label("Start radio", systemImage: "dot.radiowaves.left.and.right")
            }
            PinItem(card: card)
        }
        CardDownloadItem(card: card)
        if let link = card.link { LinkItems(link: link, title: card.title) }
        if let artist = card.artist ?? card.track?.artists.first { BlockItem(artist: artist) }
    }
}

struct LinkItems: View {
    let link: String
    /// Given so the share sheet needn't fetch the page for its title.
    let title: String

    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.copyLink(link) } label: {
            Label("Copy link", systemImage: "link")
        }
        if let url = URL(string: link) {
            ShareLink(item: url, preview: SharePreview(title)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }
}

/// The share sheet alone, for the menus that offer no copy of the link: the song playing, which is already to hand.
struct ShareItem: View {
    let link: String
    let title: String

    var body: some View {
        if let url = URL(string: link) {
            ShareLink(item: url, preview: SharePreview(title)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }
}

/// Needs no sign-in, as blocks are kept on the phone.
struct BlockItem: View {
    let artist: ArtistRef

    @Environment(AppModel.self) private var app

    var body: some View {
        let blocked = app.isBlocked(artist)
        Button { app.toggleBlock(artist) } label: {
            Label(
                blocked ? "Unblock \(artist.name)" : "Block \(artist.name)",
                systemImage: blocked ? "hand.raised" : "hand.raised.slash"
            )
        }
    }
}

struct PinItem: View {
    let card: Card

    @Environment(AppModel.self) private var app

    var body: some View {
        // Pins are the account's, so they wait for it to load.
        if app.account != nil {
            let pinned = app.isPinned(card)
            Button { app.togglePin(card) } label: {
                Label(
                    pinned ? "Unpin from library" : "Pin to library",
                    systemImage: pinned ? "pin.slash" : "pin"
                )
            }
        }
    }
}
