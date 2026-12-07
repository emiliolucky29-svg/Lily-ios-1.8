import Foundation

extension YTMusic {
    /// The full discography is asked alongside the page, and adds to the page's own shelves when it has more.
    func artistPage(_ id: String) async throws -> Page {
        async let page = fetchArtist(id)
        async let discography = try? releases(of: id)
        var artist = try await page
        let all: [ArtistRelease]?
        if artist.id == id {
            all = await discography
        } else {
            // An alias redirects to the artist's own ID, which the page and discography are asked again by, together.
            let realID = artist.id
            async let real = fetchArtist(realID)
            async let realDiscography = try? releases(of: realID)
            artist = try await real
            all = await realDiscography
        }
        try Task.checkCancellation()
        if let all, all.count > artist.releaseCount {
            artist.add(all)
        }
        return artist.page
    }

    /// Asked again by the artist's own ID when `id` is an alias.
    func artist(_ id: String) async throws -> ArtistDetails {
        let artist = try await fetchArtist(id)
        return artist.id == id ? artist : try await fetchArtist(artist.id)
    }

    /// As the account sees it, for whether it is subscribed.
    private func fetchArtist(_ id: String) async throws -> ArtistDetails {
        let (response, signedIn) = try await asAccount(true) { try await self.innerTube.browse(id, authenticated: $0) }
        return try Renderers.artist(response, id: id, signedIn: signedIn)
    }

    private func releases(of artistId: String) async throws -> [ArtistRelease] {
        let response = try await innerTube.browse("MPAD" + artistId, params: Self.newestFirst, authenticated: false)
        let name = response["header", "musicHeaderRenderer", "title"].text ?? ""
        let context = ItemContext(artists: [ArtistRef(id: artistId, name: name)])
        var releases: [ArtistRelease] = []
        for grid in Renderers.sectionList(in: response)["contents"].array.map({ $0["gridRenderer"] }) where grid.exists {
            releases += grid["items"].array.compactMap { Renderers.release($0, context: context) }
            try await following(grid, authenticated: false) { batch in
                releases += batch.compactMap { Renderers.release($0, context: context) }
            }
        }
        return releases
    }

    /// The discography's params: every kind of release, newest first, as rustypipe's
    /// `albums_param(None, Some(AlbumOrder::Recency))`.
    private static let newestFirst = "ggMIegYQARoCAQI%3D"
}

/// Which of an artist page's sections a release belongs in, from the shelf YouTube lists it on and, failing
/// that, from the label the tile itself carries.
enum ArtistCategory: Equatable, Sendable {
    case album, single, liveAlbum, compilation, appearsOn

    init(_ type: AlbumType) {
        switch type {
        case .single, .ep: self = .single
        case .live: self = .liveAlbum
        case .compilation: self = .compilation
        case .album, .audiobook, .show, .soundtrack: self = .album
        }
    }
}

struct ArtistRelease {
    var card: Card
    var category: ArtistCategory
}

struct ArtistDetails {
    /// Differs from the one asked for when that was an alias.
    var id: String
    var header: PageHeader
    var songs: [Track] = []
    var songsMore: Route?
    /// Music videos, which are played as songs and drawn wide.
    var videos: [Card] = []
    var videosMore: Route?
    var releases: [ArtistRelease] = []
    var albumsMore: Route?
    var singlesMore: Route?
    var playlists: [Card] = []
    var related: [Card] = []

    /// The albums and singles the page itself lists, whose count the whole discography has to beat to stand in.
    var releaseCount: Int {
        releases.filter { $0.category == .album || $0.category == .single }.count
    }

    /// The discography's releases, after the page's own and never a second time, so the page keeps its own order
    /// and only the releases it leaves out are added.
    mutating func add(_ full: [ArtistRelease]) {
        var seen = Set(releases.map(\.card.id))
        for release in full where seen.insert(release.card.id).inserted {
            releases.append(release)
        }
    }

    private func cards(_ category: ArtistCategory) -> [Card] {
        releases.filter { $0.category == category }.map(\.card)
    }

    /// The sections the references show, in their order, and only those YouTube has content for.
    var page: Page {
        let sections: [Section?] = [
            Section.tracks("Top Songs", songs, mode: .section, more: songsMore),
            Section.cards("Albums", cards(.album), layout: .carousel, more: albumsMore),
            Section.cards("Singles & EPs", cards(.single), layout: .carousel, more: singlesMore),
            Section.cards("Music Videos", videos, layout: .carousel, more: videosMore),
            Section.cards("Playlists", playlists, layout: .carousel),
            Section.cards("Live Albums", cards(.liveAlbum), layout: .carousel),
            Section.cards("Compilations", cards(.compilation), layout: .carousel),
            Section.cards("Appears On", cards(.appearsOn), layout: .carousel),
            Section.cards("Similar Artists", related, layout: .carousel),
        ]
        return Page(header: header, sections: sections.compactMap(\.self))
    }
}

/// The shelves an artist's page names, which sort each carousel's items into the page's own sections.
private enum ArtistShelf: Equatable {
    case songs, albums, singles, liveAlbums, compilations, appearsOn, videos, playlists, related

    init?(_ title: String) {
        let title = title.lowercased()
        if title.contains("song") {
            self = .songs
        } else if title.contains("single") || title.contains(" ep") || title.hasSuffix("ep") || title.hasPrefix("ep") || title.contains(" eps") {
            self = .singles
        } else if title.contains("live") {
            self = .liveAlbums
        } else if title.contains("compilation") {
            self = .compilations
        } else if title.contains("appear") || title.contains("featured on") {
            self = .appearsOn
        } else if title.contains("video") {
            self = .videos
        } else if title.contains("playlist") {
            self = .playlists
        } else if title.contains("like") || title.contains("similar") {
            self = .related
        } else if title.contains("album") {
            self = .albums
        } else {
            return nil
        }
    }
}

extension Renderers {
    /// `signedIn` when the account's own request was answered as its, as only then does the subscribe button say
    /// whether it is subscribed.
    static func artist(_ response: JSON, id: String, signedIn: Bool) throws -> ArtistDetails {
        let header = response["header"].first("musicImmersiveHeaderRenderer", "musicVisualHeaderRenderer")
        guard let name = header["title"].text, !name.isEmpty else {
            throw YTMError(.notFound, "This artist isn't available.")
        }
        let ownId = header["shareEndpoint", "shareEntityEndpoint", "serializedShareEntity"].string
            .flatMap(sharedChannelId) ?? id
        let subscription = header["subscriptionButton", "subscribeButtonRenderer"]
        let subscribers = subscription["subscriberCountText"].text.flatMap(Formatting.count)
        // The largest, whose wide size marks it as a banner for the image pipeline to ask for in its own shape.
        let banner = Thumbnail.list(in: header).array
            .max { ($0["width"].int ?? 0) < ($1["width"].int ?? 0) }?["url"].string
        var artist = ArtistDetails(id: ownId, header: PageHeader(
            label: "Artist",
            title: name,
            subtitle: subscribers.map { "\(Formatting.compact($0)) subscribers" } ?? "",
            description: header["description"].text,
            thumbnail: banner,
            banner: true,
            radioId: header["startRadioButton", "buttonRenderer", "navigationEndpoint", "watchEndpoint", "playlistId"].string
        ))
        // Signed out, YouTube says false whatever the account does.
        if subscription.exists, signedIn { artist.header.subscribed = subscription["subscribed"].bool ?? false }
        artist.header.channelId = subscription["channelId"].string
        artist.header.artistId = ownId

        var context = ItemContext(artists: [ArtistRef(id: ownId, name: name)])
        for wrapped in sectionList(in: response)["contents"].array {
            let list = wrapped["musicShelfRenderer"]
            if list.exists {
                for track in tracks(list["contents"].array, context: context) {
                    // A video in the songs list keeps the page's own order, but in a section of its own.
                    if track.isVideo { artist.videos.append(Card(song: track)) } else { artist.songs.append(track) }
                }
                if artist.songsMore == nil, case .playlist(let playlist)? = route(list["bottomEndpoint"]) {
                    artist.songsMore = .playlist(playlist)
                    artist.header.shufflePlaylistId = playlist
                }
                continue
            }
            let carousel = wrapped["musicCarouselShelfRenderer"]
            let shelfHeader = carousel["header", "musicCarouselShelfBasicHeaderRenderer"]
            // The untitled shelf holds the artist's own channel, not a page the app opens.
            guard let title = shelfHeader["title"].text, !title.isEmpty else { continue }
            let more = route(shelfHeader["moreContentButton", "buttonRenderer", "navigationEndpoint"])
            let shelf = ArtistShelf(title)
            context.albumType = AlbumType(label: title) ?? (shelf == .singles ? .single : .album)
            for item in carousel["contents"].array {
                switch Renderers.item(item, context: context) {
                case .track(let track)?:
                    // A carousel of rows is a music video's, which the page lists after its songs.
                    if shelf == .songs, !track.isVideo {
                        artist.songs.append(track)
                    } else {
                        artist.videos.append(Card(song: track))
                    }
                case .card(let card)?:
                    switch card.kind {
                    case .album:
                        let type = releaseType(item["musicTwoRowItemRenderer"]) ?? context.albumType
                        let category = shelf == .appearsOn ? .appearsOn : ArtistCategory(type)
                        artist.releases.append(ArtistRelease(card: card, category: category))
                        if shelf == .albums { artist.albumsMore = artist.albumsMore ?? more }
                        if shelf == .singles { artist.singlesMore = artist.singlesMore ?? more }
                    case .song:
                        if shelf == .songs, card.track?.isVideo != true, let track = card.track {
                            artist.songs.append(track)
                        } else {
                            artist.videos.append(card)
                        }
                    case .playlist:
                        artist.playlists.append(card)
                    case .artist:
                        artist.related.append(card)
                    case .genre:
                        break
                    }
                case nil:
                    break
                }
            }
            if shelf == .videos { artist.videosMore = artist.videosMore ?? more }
        }
        return artist
    }

    static func release(_ wrapped: JSON, context: ItemContext) -> ArtistRelease? {
        guard case .card(let card)? = item(wrapped, context: context), card.kind == .album else { return nil }
        let type = releaseType(wrapped["musicTwoRowItemRenderer"]) ?? context.albumType
        return ArtistRelease(card: card, category: ArtistCategory(type))
    }

    private static func releaseType(_ tile: JSON) -> AlbumType? {
        segments(tile["subtitle"].runs).lazy.compactMap { AlbumType(label: text($0)) }.first
    }

    /// Field 3 of the base64 protobuf: the artist's own ID when the page was asked for by an alias.
    static func sharedChannelId(_ serialized: String) -> String? {
        guard let data = serialized.removingPercentEncoding.flatMap(Data.init(base64URLEncoded:)) else { return nil }
        var bytes = data[...]
        while let key = varint(&bytes) {
            let length: UInt64
            switch key & 7 {
            case 0:
                guard varint(&bytes) != nil else { return nil }
                continue
            case 1: length = 8
            case 2:
                guard let n = varint(&bytes) else { return nil }
                length = n
            case 5: length = 4
            default: return nil
            }
            guard length <= UInt64(bytes.count) else { return nil }
            let value = bytes.prefix(Int(length))
            if key >> 3 == 3, key & 7 == 2 { return String(bytes: value, encoding: .utf8) }
            bytes = bytes.dropFirst(Int(length))
        }
        return nil
    }

    private static func varint(_ bytes: inout Data.SubSequence) -> UInt64? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while let byte = bytes.popFirst(), shift < 64 {
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
        return nil
    }
}
