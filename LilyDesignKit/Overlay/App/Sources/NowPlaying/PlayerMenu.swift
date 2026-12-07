import SwiftUI
import YTMCore
import YTMPlayback

/// Everything the player can do that no longer has a control of its own, grouped as Apple Music groups it: the song
/// and the account's library, the radio, how it plays, its lyrics, its own pages, and the queue as a whole. Every row
/// wears the symbol its action wears everywhere else in the app, and a mode is a submenu that says which one is in use.
///
/// The song is already playing, so it is offered nothing that queues it again or that copies its link: those belong to
/// the menus of the lists the song is picked from.
struct PlayerMenu: View {
    let track: Track

    @Environment(AppModel.self) private var app

    private static let sleepMinutes = [15, 30, 45, 60]

    var body: some View {
        @Bindable var settings = app.settings
        // The song and the account's library.
        Section {
            if app.isSignedIn {
                let disliked = app.rating(of: track) == .dislike
                Button { app.rate(track, disliked ? .none : .dislike) } label: {
                    Label(
                        disliked ? "Remove dislike" : "Dislike",
                        systemImage: disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                    )
                }
                Button { app.addToPlaylist(track) } label: {
                    Label("Save to playlist", systemImage: "text.badge.plus")
                }
                PinItem(card: Card(song: track))
            }
            TrackDownloadItem(track: track)
        }
        // What can follow it, which is the radio and nothing that queues it again.
        Section {
            Button { app.player.startRadio(from: track) } label: {
                Label("Start radio", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        // How it plays: one row per mode, each opening the choices rather than listing all of them in this menu.
        Section {
            Picker(selection: $settings.value.shuffle) {
                Text("Off").tag(ShuffleMode.off)
                Text("On").tag(ShuffleMode.on)
                Text("Smart shuffle").tag(ShuffleMode.smart)
            } label: {
                Label("Shuffle", systemImage: "shuffle")
            }
            .pickerStyle(.menu)
            Picker(selection: $settings.value.repeatMode) {
                Text("Off").tag(RepeatMode.off)
                Text("All").tag(RepeatMode.all)
                Text("One").tag(RepeatMode.one)
            } label: {
                Label("Repeat", systemImage: "repeat")
            }
            .pickerStyle(.menu)
            sleepTimer
        }
        // The lyrics on screen, once this song has any to offer.
        if offersLyricsOptions {
            Section("Lyrics") {
                if case .loaded(let lyrics) = app.player.lyrics, lyrics.hasTranslations {
                    Toggle(isOn: $settings.value.lyricsTranslation) {
                        Label("Translation", systemImage: "translate")
                    }
                }
                if case .loaded(let lyrics) = app.player.lyrics, lyrics.isRomanised {
                    Toggle(isOn: $settings.value.lyricsRomanisation) {
                        Label("Romanisation", systemImage: "textformat.abc")
                    }
                }
            }
        }
        // The song's own pages.
        Section {
            Button { app.openArtist(of: track) } label: {
                Label("Go to artist", systemImage: "music.mic")
            }
            .disabled(track.firstArtistId == nil)
            Button { app.openAlbum(of: track) } label: {
                Label("Go to album", systemImage: "square.stack")
            }
            .disabled(track.album == nil)
            ShareItem(link: track.link, title: track.title)
            if let artist = track.artists.first { BlockItem(artist: artist) }
        }
        // The queue as a whole.
        if app.isSignedIn {
            Section {
                Button { app.saveQueueAsPlaylist() } label: {
                    Label("Save queue as playlist", systemImage: "music.note.list")
                }
            }
        }
        // What the player really resolved, never a format the art alone would suggest, and never a row that acts.
        if let stream = app.player.stream {
            Section {
                Label(stream.isPremium ? "\(stream.badge) · Premium" : stream.badge, systemImage: "waveform")
            }
        }
    }

    /// Whether the lyrics on screen have a toggle to offer, so an empty "Lyrics" section never appears.
    private var offersLyricsOptions: Bool {
        guard case .loaded(let lyrics) = app.player.lyrics else { return false }
        return lyrics.hasTranslations || lyrics.isRomanised
    }

    private var sleepTimer: some View {
        let player = app.player
        return Menu {
            if let status {
                Section {
                    Text(status)
                    Button { player.setSleepTimer(nil) } label: {
                        Label("Turn off", systemImage: "xmark.circle")
                    }
                }
            }
            ForEach(Self.sleepMinutes, id: \.self) { minutes in
                Button("\(minutes) minutes") { player.setSleepTimer(.at(.now.addingTimeInterval(Double(minutes) * 60))) }
            }
            Button("End of song") { player.setSleepTimer(.endOfSong) }
        } label: {
            Label(status ?? "Sleep timer", systemImage: "moon.zzz")
        }
    }

    private var status: String? {
        switch app.player.sleepTimer {
        case .at(let date): "Sleep timer: \(date.formatted(date: .omitted, time: .shortened))"
        case .endOfSong: "Sleep timer: end of this song"
        case nil: nil
        }
    }
}
