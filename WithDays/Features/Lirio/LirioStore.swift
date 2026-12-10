import Foundation

/// An LRC made on the device for one song, with what it was made from (to edit it again).
struct LirioCustom: Codable, Equatable {
    var key: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    /// Made with a time for each word.
    var wordMode: Bool
    var lrc: String
    /// The lyrics as typed, with "/" where words were split by hand.
    var sourceText: String
    var updated: Date

    var lines: [GoLyrics.Line] { GoLyrics.parseLRC(lrc) }
}

/// The LRCs made on the device and each song's timing offset. Kept in Application Support/Lirio.
enum LirioStore {
    /// Posted when an LRC is saved or removed, or an offset changes; the object is the song's key.
    static let didChange = Notification.Name("LirioStoreDidChange")

    private static let offsetsKey = "lirioOffsets"
    private static let lock = NSLock()

    private static var folder: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lirio", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static var file: URL { folder.appendingPathComponent("customs.json") }

    private static func load() -> [LirioCustom] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([LirioCustom].self, from: data)) ?? []
    }

    private static func write(_ customs: [LirioCustom]) {
        guard let data = try? JSONEncoder().encode(customs) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// The song's own LRC: by its key, or else one made for the same title, artist and length (the same song played
    /// from the library and from the catalog).
    static func custom(for song: GoSong) -> LirioCustom? {
        lock.lock()
        defer { lock.unlock() }
        let customs = load()
        if let exact = customs.first(where: { $0.key == song.cacheKey }) { return exact }
        let title = LRCLIB.normalize(song.title)
        return customs.first {
            LRCLIB.normalize($0.title) == title
                && LRCLIB.artistMatches($0.artist, song.artist)
                && ($0.duration <= 0 || song.duration <= 0 || abs($0.duration - song.duration) <= LRCLIB.lengthTolerance)
        }
    }

    static func save(_ custom: LirioCustom) {
        lock.lock()
        var customs = load().filter { $0.key != custom.key }
        customs.append(custom)
        write(customs)
        lock.unlock()
        NotificationCenter.default.post(name: didChange, object: custom.key)
    }

    static func remove(_ custom: LirioCustom) {
        lock.lock()
        write(load().filter { $0.key != custom.key })
        lock.unlock()
        NotificationCenter.default.post(name: didChange, object: custom.key)
    }

    /// Seconds added to the playing position before the lyrics are matched to it: above zero shows them sooner.
    static func offset(for song: GoSong) -> Double {
        (UserDefaults.standard.dictionary(forKey: offsetsKey)?[song.cacheKey] as? Double) ?? 0
    }

    static func setOffset(_ value: Double, for song: GoSong) {
        var all = UserDefaults.standard.dictionary(forKey: offsetsKey) ?? [:]
        let rounded = (value * 10).rounded() / 10
        if abs(rounded) < 0.05 {
            all.removeValue(forKey: song.cacheKey)
        } else {
            all[song.cacheKey] = rounded
        }
        UserDefaults.standard.set(all, forKey: offsetsKey)
        NotificationCenter.default.post(name: didChange, object: song.cacheKey)
    }
}

/// Picks a song's lyrics, in this order: the LRC made on the device, LRCLIB's synced lyrics (by word, else by line),
/// the lyrics typed into the song in the Music app, LRCLIB's plain lyrics.
enum LyricsResolver {
    static func lyrics(for song: GoSong) async throws -> GoLyrics? {
        let library = song.libraryLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        if let custom = LirioStore.custom(for: song) {
            let lines = custom.lines
            if !lines.isEmpty {
                let plain = lines.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
                return GoLyrics(synced: lines, plain: plain, source: .custom)
            }
        }
        let found: GoLyrics?
        do {
            found = try await LRCLIB.lyrics(for: song)
        } catch {
            if !library.isEmpty { return GoLyrics(synced: [], plain: library, source: .library) }
            throw error
        }
        if let found, found.hasSynced { return found }
        if !library.isEmpty { return GoLyrics(synced: [], plain: library, source: .library) }
        return found
    }
}
