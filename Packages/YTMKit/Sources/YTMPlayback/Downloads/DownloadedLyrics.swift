import Foundation
import os
import YTMCore

/// Lyrics kept beside their downloaded song, so a song reads exactly as it does online with no connection at all.
/// Each is a small JSON file named after the video, in a folder of its own inside the downloads folder the audio
/// lives in, so removing the download takes the words with it and nothing is kept twice.
struct DownloadedLyrics: Sendable {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// The lyrics of `store`'s downloads, which the player and the downloads both read through.
    init(store: FileStore) {
        self.init(directory: store.downloads.appending(path: "Lyrics", directoryHint: .isDirectory))
    }

    /// Nil when the song has none kept, or its file can't be read, which asks for them afresh.
    func lyrics(for videoId: String) async -> Lyrics? {
        guard let data = try? Data(contentsOf: file(videoId)) else { return nil }
        return try? JSONDecoder().decode(Lyrics.self, from: data)
    }

    /// Writes them, making the folder on the first song. A song whose words can't be kept still plays.
    func save(_ lyrics: Lyrics, for videoId: String) async {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(lyrics).write(to: file(videoId), options: .atomic)
            // The sites had none for it once, and do now.
            try? FileManager.default.removeItem(at: marker(videoId))
        } catch {
            Logger.playback.error("\(videoId, privacy: .public): lyrics couldn't be kept: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Notes a song the sites had no words for, so it is asked for once rather than at every launch. Nothing is shown
    /// from it: `lyrics(for:)` reads only the files of songs that had words.
    func markNoLyrics(for videoId: String) async {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data().write(to: marker(videoId), options: .atomic)
        } catch {
            Logger.playback.error("\(videoId, privacy: .public): no lyrics couldn't be noted: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The songs whose words are kept, so what is missing after an update is known without reading every file.
    func kept() async -> Set<String> {
        Self.ids(in: directory, suffix: Self.suffix)
    }

    /// The songs already asked about, with words or without: what a launch works out it still has to fetch.
    func asked() async -> Set<String> {
        Self.ids(in: directory, suffix: Self.suffix).union(Self.ids(in: directory, suffix: Self.noneSuffix))
    }

    /// Takes the words of songs no longer downloaded. A file a song never had is skipped.
    func remove(_ videoIds: some Sequence<String>) async {
        for id in videoIds {
            try? FileManager.default.removeItem(at: file(id))
            try? FileManager.default.removeItem(at: marker(id))
        }
    }

    /// Clears what downloads the app no longer knows of, as the audio does at each launch.
    func removeAll(except kept: Set<String>) async {
        for name in Self.names(in: directory) {
            guard let id = Self.id(from: name), !kept.contains(id) else { continue }
            try? FileManager.default.removeItem(at: directory.appending(path: name, directoryHint: .notDirectory))
        }
    }

    private static let suffix = ".json"
    /// The mark of a song the sites had no words for.
    private static let noneSuffix = ".none"

    private func file(_ videoId: String) -> URL {
        path(videoId, Self.suffix)
    }

    private func marker(_ videoId: String) -> URL {
        path(videoId, Self.noneSuffix)
    }

    /// A video's ID is already a safe name, but anything else in one is dropped rather than trusted.
    private func path(_ videoId: String, _ suffix: String) -> URL {
        let name = videoId.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return directory.appending(path: name + suffix, directoryHint: .notDirectory)
    }

    private static func names(in directory: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
    }

    private static func ids(in directory: URL, suffix: String) -> Set<String> {
        Set(names(in: directory).compactMap { $0.hasSuffix(suffix) ? String($0.dropLast(suffix.count)) : nil })
    }

    /// A file's song, for a name this app made.
    private static func id(from name: String) -> String? {
        if name.hasSuffix(noneSuffix) { return String(name.dropLast(noneSuffix.count)) }
        if name.hasSuffix(suffix) { return String(name.dropLast(suffix.count)) }
        return nil
    }
}
