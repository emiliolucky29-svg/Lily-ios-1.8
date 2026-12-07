import Foundation

// What the design can ask the app to do. Each is a domain of presentation, not one protocol for the whole app, and
// every action reaches the host's one player, queue, account and library: the design holds no state of its own.
//
// The list is deliberately the set the host really has a path for. Where an official capability lives in a menu, a
// sheet or a route rather than in a method, the design presents that surface instead of reimplementing it, and
// docs/feature-coverage.json records which.

/// Everything the player's own controls send.
@MainActor public protocol PlaybackActions: AnyObject {
    func play()
    func pause()
    func togglePlayPause()
    func next()
    func previous()
    /// The song at `index` of the queue.
    func jump(to index: Int)
    /// In seconds from the song's start.
    func seek(to seconds: Double)
    func setShuffle(_ on: Bool)
    func cycleRepeat()
    func toggleAutoplay()
    /// The blend after the one in force: none, a crossfade, or Automix.
    func cycleTransition()
    func setRating(_ rating: DesignRating)
    /// Toggle the like, as the player's own heart does.
    func toggleLike()
    func toggleDislike()
    /// The volume, 0 to 1, through whatever the host uses for it.
    func setVolume(_ volume: Double)
    /// Silence without losing the level, as the volume button's mute does.
    func toggleMute()
    func startRadio()
    func setSleepTimer(_ timer: DesignSleepTimer.Kind?)
    /// The next of the speeds Settings offers.
    func cycleSpeed()
    /// The song's own library row: the host's playlist picker.
    func toggleInLibrary()
}

/// The lyrics' own actions.
@MainActor public protocol LyricsActions: AnyObject {
    /// Jumps to the line, through the host's seek.
    func seek(toLine index: Int)
    func setTranslation(_ on: Bool)
    func setRomanisation(_ on: Bool)
    /// The host's own share path for the song playing.
    func share()
}

/// Every queue edit the panel offers, addressed the way the host's queue addresses them.
@MainActor public protocol QueueActions: AnyObject {
    /// Plays `offsets` next, in the order given.
    func playNext(queueOffsets offsets: IndexSet)
    func removeFromQueue(atOffsets offsets: IndexSet)
    func removeQueue(entryID: Int)
    func moveQueue(fromOffsets source: IndexSet, toOffset destination: Int)
    func moveQueue(entryID: Int, to offset: Int)
    func clearQueue()
    /// Keeps AutoPlay's recommendations, dropping the queue's own songs.
    func clearUpcoming()
    func setShuffle(_ on: Bool)
    func cycleRepeat()
    func toggleAutoplay()
    func cycleTransition()
    func addToQueue(_ tracks: [DesignTrack])
    /// Saves the queue as a playlist on the account.
    func saveQueueAsPlaylist()
}

/// Album, EP, playlist and artist pages: what their headers and rows send.
///
/// The host builds one `PageModel` per screen, and every one of these needs it, because an edit has to land on the
/// page the reader is looking at as well as on the cached copy. The adapter resolves that model through
/// `LilyDesignPageRegistry`, which the host's own page screen fills as it appears — not by building a second one.
@MainActor public protocol CatalogActions: AnyObject {
    func play(_ page: CatalogSnapshot)
    func shuffle(_ page: CatalogSnapshot)
    func startRadio(_ page: CatalogSnapshot)
    /// Saves or unsaves, follows or unfollows, depending on the page.
    func toggleInLibrary(_ page: CatalogSnapshot)
    /// Only the account's own playlists take one; the host refuses the rest.
    func setPrivacy(_ privacy: PlaylistPrivacy, _ page: CatalogSnapshot)
    /// Plays `track` from the page's own list, so what follows is the page.
    func play(_ track: DesignTrack, in page: CatalogSnapshot, at index: Int)
    func toggleLike(_ track: DesignTrack)
    /// Downloads the page, or stops it: whichever the host's own state says is due.
    func download(_ page: CatalogSnapshot)
    func rename(_ page: CatalogSnapshot, to title: String)
    func delete(_ page: CatalogSnapshot)
    func move(_ tracks: IndexSet, to index: Int, in page: CatalogSnapshot)
    func remove(_ tracks: IndexSet, in page: CatalogSnapshot)
    /// Asks for the next step of a long page.
    func loadMore(_ page: CatalogSnapshot)
}

/// Library's own actions.
@MainActor public protocol LibraryActions: AnyObject {
    func setAlbumsByArtist(_ on: Bool)
    func togglePin(_ card: DesignCard)
    /// Signed out, asks the host to present its sign-in.
    func signIn()
    func openAccount()
}

/// Moving between surfaces. The host owns the navigation stack; the design never pushes one of its own.
@MainActor public protocol NavigationActions: AnyObject {
    func open(_ route: DesignRoute)
    /// The song's album, from a title or a menu.
    func openAlbum(of track: DesignTrack)
    /// Its first artist that has a page.
    func openArtist(of track: DesignTrack)
    /// Closes Now Playing, as the handle and the swipe down do.
    func closeNowPlaying()
    /// Presents the host's playlist picker over Now Playing.
    func presentPlaylistPicker(for track: DesignTrack)
    /// A sentence for the user, in the app's own toast.
    func toast(_ message: String)
    func presentSignIn()
}
