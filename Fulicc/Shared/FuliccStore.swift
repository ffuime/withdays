import Foundation

/// Small JSON files in the App Group: the clipboard history and the fixed phrases.
enum FuliccFiles {
    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let url = FuliccGroup.directory?.appendingPathComponent(name), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, _ name: String) {
        guard let url = FuliccGroup.directory?.appendingPathComponent(name), let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

struct FuliccClip: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var date = Date()
    var pinned = false
}

/// What was copied, kept by the keyboard each time it appears (iOS lets nothing watch the pasteboard in the
/// background). Pinned clips stay; the rest are kept up to the set number, newest first.
enum FuliccClipboard {
    static let file = "clipboard.json"

    static func load() -> [FuliccClip] { sorted(FuliccFiles.load([FuliccClip].self, file) ?? []) }

    static func save(_ clips: [FuliccClip]) { FuliccFiles.save(clips, file) }

    static func sorted(_ clips: [FuliccClip]) -> [FuliccClip] {
        clips.sorted { ($0.pinned ? 1 : 0, $0.date) > ($1.pinned ? 1 : 0, $1.date) }
    }

    /// Adds text at the top; the same text moves up instead, keeping its pin.
    static func add(_ text: String, to clips: [FuliccClip]) -> [FuliccClip] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 5000 else { return clips }
        var clips = clips
        var clip = FuliccClip(text: text)
        if let index = clips.firstIndex(where: { $0.text == text }) {
            clip.pinned = clips[index].pinned
            clips.remove(at: index)
        }
        clips.insert(clip, at: 0)
        let limit = max(1, FuliccGroup.defaults.integer(forKey: FK.clipLimit))
        var unpinned = 0
        return sorted(clips.filter { clip in
            if clip.pinned { return true }
            unpinned += 1
            return unpinned <= limit
        })
    }

    static func clear() {
        save(load().filter(\.pinned))
    }
}

struct FuliccPhrase: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
}

/// 定型文: edited in QYOBI, typed with one tap from the candidate bar.
enum FuliccPhrases {
    static let file = "phrases.json"

    static let starters = [
        "よろしくお願いします。", "ありがとうございます！", "了解です。", "お疲れさまです。", "少し遅れます。", "今から向かいます。",
    ]

    static func load() -> [FuliccPhrase] {
        FuliccFiles.load([FuliccPhrase].self, file) ?? starters.map { FuliccPhrase(text: $0) }
    }

    static func save(_ phrases: [FuliccPhrase]) { FuliccFiles.save(phrases, file) }
}

/// The emoji board's data, from azooKey's emoji dictionary (Unicode CLDR): the emoji in Apple's order by category,
/// and each emoji's Japanese keywords for search. QYOBI downloads both once (about 240 KB).
enum FuliccEmojiData {
    static let version = "08f82252fb90ef8f0949a7e3c554e9e1787ce121"
    private static let base = "https://raw.githubusercontent.com/azooKey/azooKey_emoji_dictionary_storage/\(version)/EmojiDictionary/"
    static let genreFile = "emoji_genre.txt"
    static let keywordFile = "emoji_keywords.txt"

    static var isInstalled: Bool {
        guard let directory = FuliccGroup.directory else { return false }
        return [genreFile, keywordFile].allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }

    static func install() async throws {
        guard let directory = FuliccGroup.directory else { throw URLError(.cannotWriteToFile) }
        for (remote, local) in [("emoji_genre_E16.0.txt", genreFile), ("emoji_all_E16.0.txt", keywordFile)] {
            let (data, response) = try await URLSession.shared.data(from: URL(string: base + remote)!)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
            try data.write(to: directory.appendingPathComponent(local), options: .atomic)
        }
    }

    static func text(_ name: String) -> String? {
        guard let url = FuliccGroup.directory?.appendingPathComponent(name) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
