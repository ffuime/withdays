import CryptoKit
import Foundation

/// A song's lyrics: lines with their time (and each word's, when known) when synced, and the plain text.
/// Shared by Go and Lirio.
struct GoLyrics: Codable, Equatable {
    struct Word: Codable, Equatable {
        var time: Double
        var text: String
    }

    struct Line: Codable, Equatable {
        var time: Double
        var text: String
        /// When the line stops being sung, if the source says so.
        var end: Double? = nil
        /// Each word (with the spaces after it) and when it starts; nil for line-synced lyrics.
        var words: [Word]? = nil
    }

    /// Where the lyrics came from.
    enum Source: String, Codable {
        case custom
        case lrclib
        case library

        var label: String {
            switch self {
            case .custom: "自作のLRC"
            case .lrclib: "LRCLIB"
            case .library: "ミュージックの歌詞"
            }
        }
    }

    var synced: [Line]
    var plain: String
    var source: Source? = nil

    var hasSynced: Bool { !synced.isEmpty }
    var hasPlain: Bool { !plain.isEmpty }
    var isEmpty: Bool { !hasSynced && !hasPlain }
    var hasWords: Bool { synced.contains { !($0.words ?? []).isEmpty } }

    /// The full text to read: the plain lyrics, or the synced lines without their times.
    var fullText: String {
        hasPlain ? plain : synced.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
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

    private static let lineTag = try? NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
    private static let wordTag = try? NSRegularExpression(pattern: #"<(\d+):(\d+(?:\.\d+)?)>"#)

    private static func seconds(_ match: NSTextCheckingResult, in text: String) -> Double? {
        guard let minutes = Range(match.range(at: 1), in: text).flatMap({ Double(text[$0]) }),
              let seconds = Range(match.range(at: 2), in: text).flatMap({ Double(text[$0]) }) else { return nil }
        return minutes * 60 + seconds
    }

    /// Reads LRC text ("[mm:ss.xx] line"); a line may carry several times, and words may carry their own
    /// ("<mm:ss.xx>word", enhanced LRC).
    static func parseLRC(_ text: String) -> [Line] {
        guard let lineTag, let wordTag else { return [] }
        var lines: [Line] = []
        for raw in text.components(separatedBy: .newlines) {
            let matches = lineTag.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
            guard let last = matches.last, let end = Range(last.range, in: raw) else { continue }
            let body = String(raw[end.upperBound...])
            let parsed = parseWords(body, tag: wordTag)
            for match in matches {
                guard let time = seconds(match, in: raw) else { continue }
                lines.append(Line(time: time, text: parsed.text, end: parsed.end, words: parsed.words))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    /// A line's words from its "<mm:ss.xx>" tags; a tag with nothing after it marks where the line ends.
    private static func parseWords(_ body: String, tag: NSRegularExpression) -> (text: String, end: Double?, words: [Word]?) {
        let matches = tag.matches(in: body, range: NSRange(body.startIndex..., in: body))
        guard let first = matches.first, let firstRange = Range(first.range, in: body) else {
            return (body.trimmingCharacters(in: .whitespaces), nil, nil)
        }
        let lead = String(body[..<firstRange.lowerBound])
        var words: [Word] = []
        var end: Double?
        for (i, match) in matches.enumerated() {
            guard let range = Range(match.range, in: body), let time = seconds(match, in: body) else { continue }
            let next = i + 1 < matches.count ? (Range(matches[i + 1].range, in: body)?.lowerBound ?? body.endIndex) : body.endIndex
            var piece = String(body[range.upperBound..<next])
            if i == 0 { piece = lead + piece }
            if piece.trimmingCharacters(in: .whitespaces).isEmpty {
                if i == matches.count - 1 { end = time }
                if !piece.isEmpty, !words.isEmpty { words[words.count - 1].text += piece }
                continue
            }
            words.append(Word(time: time, text: piece))
        }
        let text = words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
        return (text, end, words.isEmpty ? nil : words)
    }

    /// Reads LRCLIB's Lyricsfile (YAML: lines with text, start_ms, end_ms and words). Only the parts used here.
    static func parseLyricsfile(_ yaml: String) -> [Line] {
        var lines: [Line] = []
        var inLines = false
        var inWords = false
        for raw in yaml.components(separatedBy: .newlines) {
            guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let indent = raw.prefix { $0 == " " }.count
            var content = String(raw.dropFirst(indent))
            if indent == 0 && !content.hasPrefix("- ") {
                inLines = content.hasPrefix("lines:")
                continue
            }
            guard inLines else { continue }
            var keyIndent = indent
            var startsItem = false
            if content.hasPrefix("- ") {
                content = String(content.dropFirst(2))
                keyIndent += 2
                startsItem = true
            }
            guard let colon = content.firstIndex(of: ":") else { continue }
            let key = String(content[..<colon])
            let value = unquote(String(content[content.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
            if keyIndent <= 2 {
                if startsItem {
                    lines.append(Line(time: 0, text: ""))
                    inWords = false
                }
                guard !lines.isEmpty else { continue }
                switch key {
                case "text": lines[lines.count - 1].text = value.trimmingCharacters(in: .whitespaces)
                case "start_ms": lines[lines.count - 1].time = (Double(value) ?? 0) / 1000
                case "end_ms": lines[lines.count - 1].end = Double(value).map { $0 / 1000 }
                case "words": inWords = true
                default: break
                }
            } else if inWords, !lines.isEmpty {
                var words = lines[lines.count - 1].words ?? []
                if startsItem { words.append(Word(time: lines[lines.count - 1].time, text: "")) }
                guard !words.isEmpty else { continue }
                switch key {
                case "text": words[words.count - 1].text = value
                case "start_ms": words[words.count - 1].time = (Double(value) ?? 0) / 1000
                default: break
                }
                lines[lines.count - 1].words = words
            }
        }
        for i in lines.indices {
            let words = (lines[i].words ?? []).filter { !$0.text.isEmpty }
            lines[i].words = words.isEmpty ? nil : words
        }
        return lines.sorted { $0.time < $1.time }
    }

    private static func unquote(_ value: String) -> String {
        if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            if let data = value.data(using: .utf8), let decoded = try? JSONDecoder().decode(String.self, from: data) {
                return decoded
            }
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    /// "mm:ss.xx", as LRC writes times.
    static func stamp(_ time: Double) -> String {
        let centis = Int((max(0, time) * 100).rounded())
        return String(format: "%02d:%02d.%02d", centis / 6000, (centis / 100) % 60, centis % 100)
    }

    /// LRC text for the lines: word times as enhanced LRC when the lines carry them (and `words` is on).
    static func lrc(_ lines: [Line], words: Bool, header: [(String, String)] = []) -> String {
        var out = header.filter { !$0.1.isEmpty }.map { "[\($0.0):\($0.1)]" }
        for line in lines {
            if words, let list = line.words, !list.isEmpty {
                out.append("[\(stamp(line.time))]" + list.map { "<\(stamp($0.time))>\($0.text)" }.joined())
            } else {
                out.append("[\(stamp(line.time))]\(line.text)")
            }
        }
        return out.joined(separator: "\n")
    }

    /// A Lyricsfile (LRCLIB's YAML) with the lines and their words, for publishing word-synced lyrics.
    static func lyricsfile(_ lines: [Line], title: String, artist: String, album: String, duration: Double) -> String {
        func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }
        func ms(_ time: Double) -> Int { Int((time * 1000).rounded()) }
        var out = [
            "version: '1.0'",
            "metadata:",
            "  title: \(quote(title))",
            "  artist: \(quote(artist))",
            "  album: \(quote(album))",
            "  duration_ms: \(ms(duration))",
            "  instrumental: false",
            "lines:",
        ]
        for (i, line) in lines.enumerated() where !line.text.isEmpty {
            let end = line.end ?? (i + 1 < lines.count ? lines[i + 1].time : duration)
            out.append("- text: \(quote(line.text))")
            out.append("  start_ms: \(ms(line.time))")
            out.append("  end_ms: \(ms(max(end, line.time)))")
            if let words = line.words, !words.isEmpty {
                out.append("  words:")
                for word in words {
                    out.append("  - text: \(quote(word.text))")
                    out.append("    start_ms: \(ms(word.time))")
                }
            }
        }
        out.append("plain: |-")
        out.append(contentsOf: lines.map(\.text).filter { !$0.isEmpty }.map { "  " + $0 })
        return out.joined(separator: "\n") + "\n"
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
    /// The lyrics typed into the song in the Music app, when the device can read them (downloaded songs).
    var libraryLyrics: String = ""

    var cacheKey: String {
        if id != 0 { return "\(id)" }
        let digest = SHA256.hash(data: Data("\(title)\u{1F}\(artist)".utf8))
        return "t-" + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// LRCLIB (https://lrclib.net): looks up lyrics by title, artist, album and length, and checks that what comes back is
/// the same song. Results (found or not) are kept on the device, so a song is asked for once.
enum LRCLIB {
    enum Failure: Error {
        case network
    }

    private static let base = URL(string: "https://lrclib.net/api/")!
    static let userAgent = "QYOBI (https://github.com/ffuime/withdays)"
    /// How far the length may differ, in seconds, for the result to count as the same song.
    static let lengthTolerance: Double = 3

    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let hasWordSync: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
        let lyricsfile: String?
    }

    private struct Cached: Codable {
        let lyrics: GoLyrics?
    }

    private static var cacheFolder: URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func cacheFile(_ song: GoSong) -> URL {
        cacheFolder.appendingPathComponent(song.cacheKey + ".json")
    }

    /// Forgets what was found for the song, so it's asked for again.
    static func forget(_ song: GoSong) {
        forget(key: song.cacheKey)
    }

    static func forget(key: String) {
        try? FileManager.default.removeItem(at: cacheFolder.appendingPathComponent(key + ".json"))
    }

    /// The lyrics, nil when LRCLIB has none for the song; throws when it couldn't be reached.
    static func lyrics(for song: GoSong) async throws -> GoLyrics? {
        let file = cacheFile(song)
        if let data = try? Data(contentsOf: file), let cached = try? JSONDecoder().decode(Cached.self, from: data) {
            return cached.lyrics
        }
        var found = try await exact(song)
        if found?.hasWordSync != true {
            if let searched = try await search(song), better(searched, than: found) {
                found = searched
            }
        }
        let lyrics = found.flatMap(convert)
        if let data = try? JSONEncoder().encode(Cached(lyrics: lyrics)) {
            try? data.write(to: file, options: .atomic)
        }
        return lyrics
    }

    private static func rank(_ record: Record?) -> Int {
        guard let record else { return 0 }
        if record.hasWordSync == true { return 3 }
        if record.syncedLyrics?.isEmpty == false { return 2 }
        return 1
    }

    private static func better(_ a: Record, than b: Record?) -> Bool { rank(a) > rank(b) }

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

    /// The best match: word-synced first, then line-synced, then any.
    private static func search(_ song: GoSong) async throws -> Record? {
        let items = [
            URLQueryItem(name: "track_name", value: song.title),
            URLQueryItem(name: "artist_name", value: song.artist),
        ]
        guard let records: [Record] = try await get("search", items) else { return nil }
        return records.filter { matches($0, song) }.max { rank($0) < rank($1) }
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

    static func artistMatches(_ found: String, _ wanted: String) -> Bool {
        let a = normalize(found)
        let b = normalize(wanted)
        return a == b || (!a.isEmpty && !b.isEmpty && (a.contains(b) || b.contains(a)))
    }

    static func normalize(_ text: String) -> String {
        text.applyingTransform(.fullwidthToHalfwidth, reverse: false)?
            .lowercased()
            .filter { !$0.isWhitespace && !"・-_'’\"".contains($0) } ?? text.lowercased()
    }

    /// Word timings from the Lyricsfile when it has them, otherwise the LRC lines.
    private static func convert(_ record: Record) -> GoLyrics? {
        if record.instrumental == true { return nil }
        var synced: [GoLyrics.Line] = []
        if record.hasWordSync == true, let file = record.lyricsfile {
            let lines = GoLyrics.parseLyricsfile(file)
            if lines.contains(where: { $0.words != nil }) { synced = lines }
        }
        if synced.isEmpty {
            synced = GoLyrics.parseLRC(record.syncedLyrics ?? "")
        }
        let lyrics = GoLyrics(
            synced: synced,
            plain: (record.plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            source: .lrclib
        )
        return lyrics.isEmpty ? nil : lyrics
    }

    private static func request(_ url: URL, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// A GET returning the decoded body, nil on 404 (no such lyrics).
    private static func get<T: Decodable>(_ path: String, _ items: [URLQueryItem]) async throws -> T? {
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        components?.queryItems = items
        guard let url = components?.url else { return nil }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request(url))
        } catch {
            throw Failure.network
        }
        guard let http = response as? HTTPURLResponse else { throw Failure.network }
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode) else { throw Failure.network }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Publishing

    /// What's sent to LRCLIB: word-synced lyrics go as a Lyricsfile (LRCLIB then ignores the other two), line-synced
    /// ones as LRC.
    struct Submission: Encodable {
        let trackName: String
        let artistName: String
        let albumName: String
        let duration: Double
        let plainLyrics: String
        let syncedLyrics: String
        let lyricsfile: String?
    }

    enum PublishError: Error {
        case network
        case rejected(String)
        case busy

        var message: String {
            switch self {
            case .network: "LRCLIBに接続できませんでした。"
            case .rejected(let reason): "LRCLIBが受け付けませんでした：\(reason)"
            case .busy: "LRCLIBが混み合っています。しばらくしてからもう一度お試しください。"
            }
        }
    }

    private struct Challenge: Decodable {
        let prefix: String
        let target: String
    }

    private struct ServerError: Decodable {
        let message: String?
    }

    /// Asks for a challenge, works it out on the device (a few seconds), and sends the lyrics with the answer.
    static func publish(_ submission: Submission) async throws -> Void {
        let challenge: Challenge
        do {
            let (data, response) = try await URLSession.shared.data(for: request(base.appendingPathComponent("request-challenge"), method: "POST"))
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let decoded = try? JSONDecoder().decode(Challenge.self, from: data) else { throw PublishError.network }
            challenge = decoded
        } catch let error as PublishError {
            throw error
        } catch {
            throw PublishError.network
        }
        let prefix = challenge.prefix
        let target = challenge.target
        let nonce = await Task.detached(priority: .userInitiated) { LRCLIB.solve(prefix: prefix, target: target) }.value
        guard let nonce else { throw PublishError.rejected("確認用の計算を完了できませんでした") }
        var post = request(base.appendingPathComponent("publish"), method: "POST")
        post.setValue("\(prefix):\(nonce)", forHTTPHeaderField: "X-Publish-Token")
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.timeoutInterval = 30
        post.httpBody = try? JSONEncoder().encode(submission)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: post)
        } catch {
            throw PublishError.network
        }
        guard let http = response as? HTTPURLResponse else { throw PublishError.network }
        if (200..<300).contains(http.statusCode) { return }
        if http.statusCode == 429 || http.statusCode == 503 { throw PublishError.busy }
        let reason = (try? JSONDecoder().decode(ServerError.self, from: data))?.message ?? "HTTP \(http.statusCode)"
        throw PublishError.rejected(reason)
    }

    /// The smallest number whose SHA-256 of prefix + number (in decimal) is at most the target.
    nonisolated private static func solve(prefix: String, target: String) -> String? {
        var chars = Array(target)
        if chars.count % 2 == 1 { chars.insert("0", at: 0) }
        var targetBytes: [UInt8] = []
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(chars[i...i + 1]), radix: 16) else { return nil }
            targetBytes.append(byte)
        }
        guard targetBytes.count == 32 else { return nil }
        var nonce: UInt64 = 0
        while nonce < 4_000_000_000 {
            if nonce % 50_000 == 0, Task.isCancelled { return nil }
            let digest = SHA256.hash(data: Data((prefix + String(nonce)).utf8))
            var passes = true
            for (i, byte) in digest.enumerated() {
                if byte > targetBytes[i] {
                    passes = false
                    break
                }
                if byte < targetBytes[i] { break }
            }
            if passes { return String(nonce) }
            nonce += 1
        }
        return nil
    }
}
