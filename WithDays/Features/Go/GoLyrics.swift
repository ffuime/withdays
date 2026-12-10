import Foundation

/// A song's lyrics from LRCLIB: lines with their time when synced, and the plain text.
struct GoLyrics: Codable, Equatable {
    struct Line: Codable, Equatable {
        let time: Double
        let text: String
    }

    var synced: [Line]
    var plain: String

    var hasSynced: Bool { !synced.isEmpty }
    var hasPlain: Bool { !plain.isEmpty }
    var isEmpty: Bool { !hasSynced && !hasPlain }

    /// The full text to read: the plain lyrics, or the synced lines without their times.
    var fullText: String {
        hasPlain ? plain : synced.map(\.text).joined(separator: "\n")
    }

    /// The index of the line being sung at `time` (seconds into the song), nil before the first.
    func lineIndex(at time: Double) -> Int? {
        var low = 0
        var high = synced.count - 1
        var found: Int?
        while low <= high {
            let mid = (low + high) / 2
            if synced[mid].time <= time {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }

    /// Reads LRC text ("[mm:ss.xx] line"); a line may carry several times.
    static func parseLRC(_ text: String) -> [Line] {
        var lines: [Line] = []
        let pattern = try? NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
        for raw in text.components(separatedBy: .newlines) {
            let range = NSRange(raw.startIndex..., in: raw)
            guard let pattern else { break }
            let matches = pattern.matches(in: raw, range: range)
            guard let last = matches.last, let end = Range(last.range, in: raw) else { continue }
            let words = raw[end.upperBound...].trimmingCharacters(in: .whitespaces)
            for match in matches {
                guard let minutes = Range(match.range(at: 1), in: raw).flatMap({ Double(raw[$0]) }),
                      let seconds = Range(match.range(at: 2), in: raw).flatMap({ Double(raw[$0]) }) else { continue }
                lines.append(Line(time: minutes * 60 + seconds, text: words))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }
}

/// The song the lyrics are looked up for, as the Music app's player gives it.
struct GoSong: Equatable, Hashable {
    let id: UInt64
    let title: String
    let artist: String
    let album: String
    /// Seconds; 0 when unknown.
    let duration: Double

    var cacheKey: String { "\(id)" }
}

/// LRCLIB (https://lrclib.net): looks up lyrics by title, artist, album and length, and checks that what comes back is
/// the same song. Results (found or not) are kept on the device, so a song is asked for once.
enum LRCLIB {
    enum Failure: Error {
        case network
    }

    private static let base = URL(string: "https://lrclib.net/api/")!
    private static let userAgent = "QYOBI (https://github.com/ffuime/withdays)"
    /// How far the length may differ, in seconds, for the result to count as the same song.
    private static let lengthTolerance: Double = 3

    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private struct Cached: Codable {
        let lyrics: GoLyrics?
    }

    private static var cacheFolder: URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("GoLyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The lyrics, nil when LRCLIB has none for the song; throws when it couldn't be reached.
    static func lyrics(for song: GoSong) async throws -> GoLyrics? {
        let file = cacheFolder.appendingPathComponent(song.cacheKey + ".json")
        if let data = try? Data(contentsOf: file), let cached = try? JSONDecoder().decode(Cached.self, from: data) {
            return cached.lyrics
        }
        var found = try await exact(song)
        if found == nil {
            found = try await search(song)
        }
        let lyrics = found.flatMap(convert)
        if let data = try? JSONEncoder().encode(Cached(lyrics: lyrics)) {
            try? data.write(to: file, options: .atomic)
        }
        return lyrics
    }

    private static func exact(_ song: GoSong) async throws -> Record? {
        var items = [
            URLQueryItem(name: "track_name", value: song.title),
            URLQueryItem(name: "artist_name", value: song.artist),
        ]
        if !song.album.isEmpty { items.append(URLQueryItem(name: "album_name", value: song.album)) }
        if song.duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(song.duration.rounded())))) }
        guard let record: Record = try await get("get", items) else { return nil }
        return matches(record, song) ? record : nil
    }

    private static func search(_ song: GoSong) async throws -> Record? {
        let items = [
            URLQueryItem(name: "track_name", value: song.title),
            URLQueryItem(name: "artist_name", value: song.artist),
        ]
        guard let records: [Record] = try await get("search", items) else { return nil }
        let candidates = records.filter { matches($0, song) }
        return candidates.first { $0.syncedLyrics?.isEmpty == false } ?? candidates.first
    }

    /// Same title and artist (ignoring case, spaces and width), and the same length when both are known.
    private static func matches(_ record: Record, _ song: GoSong) -> Bool {
        guard normalize(record.trackName ?? "") == normalize(song.title),
              artistMatches(record.artistName ?? "", song.artist) else { return false }
        if let length = record.duration, song.duration > 0 {
            return abs(length - song.duration) <= lengthTolerance
        }
        return true
    }

    private static func artistMatches(_ found: String, _ wanted: String) -> Bool {
        let a = normalize(found)
        let b = normalize(wanted)
        return a == b || (!a.isEmpty && !b.isEmpty && (a.contains(b) || b.contains(a)))
    }

    private static func normalize(_ text: String) -> String {
        text.applyingTransform(.fullwidthToHalfwidth, reverse: false)?
            .lowercased()
            .filter { !$0.isWhitespace && !"・-_'’\"".contains($0) } ?? text.lowercased()
    }

    private static func convert(_ record: Record) -> GoLyrics? {
        if record.instrumental == true { return nil }
        let lyrics = GoLyrics(
            synced: GoLyrics.parseLRC(record.syncedLyrics ?? ""),
            plain: (record.plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        )
        return lyrics.isEmpty ? nil : lyrics
    }

    /// A GET returning the decoded body, nil on 404 (no such lyrics).
    private static func get<T: Decodable>(_ path: String, _ items: [URLQueryItem]) async throws -> T? {
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        components?.queryItems = items
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure.network
        }
        guard let http = response as? HTTPURLResponse else { throw Failure.network }
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode) else { throw Failure.network }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
