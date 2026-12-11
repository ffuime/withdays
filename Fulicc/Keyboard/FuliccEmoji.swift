import Foundation

/// The emoji board's categories and search. From azooKey's emoji dictionary when QYOBI has downloaded it (Apple's
/// order, Japanese keywords); until then from Unicode's ranges, searched by English name.
struct FuliccEmoji {
    struct Category: Identifiable {
        let id: String
        let symbol: String
        let label: String
        let emoji: [String]
    }

    let categories: [Category]
    private let keywords: [(emoji: String, words: [String])]

    private static let genres: [(name: String, id: String, symbol: String, label: String)] = [
        ("Smileys & People", "smileys", "face.smiling", "顔と人"),
        ("Animals & Nature", "nature", "leaf", "動物と自然"),
        ("Food & Drink", "food", "fork.knife", "食べ物"),
        ("Activities", "activity", "soccerball", "アクティビティ"),
        ("Travel & Places", "travel", "car", "旅行と場所"),
        ("Objects", "objects", "lightbulb", "もの"),
        ("Symbols", "symbols", "heart", "記号"),
        ("Flags", "flags", "flag", "旗"),
    ]

    init() {
        if let genre = FuliccEmojiData.text(FuliccEmojiData.genreFile), let all = FuliccEmojiData.text(FuliccEmojiData.keywordFile) {
            var byName: [String: [String]] = [:]
            for line in genre.split(separator: "\n") {
                let parts = line.split(separator: "\t", maxSplits: 1)
                guard parts.count == 2 else { continue }
                byName[String(parts[0])] = parts[1].split(separator: ",").map(String.init)
            }
            categories = Self.genres.compactMap { genre in
                guard let emoji = byName[genre.name], !emoji.isEmpty else { return nil }
                return Category(id: genre.id, symbol: genre.symbol, label: genre.label, emoji: emoji)
            }
            keywords = all.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard parts.count >= 2 else { return nil }
                return (String(parts[0]), parts[1].split(separator: ",").map(String.init))
            }
        } else {
            categories = FuliccEmojiFallback.categories
            keywords = []
        }
    }

    /// Japanese keywords (ねこ finds 🐱 and 🐈); words that start with the search come before those that only contain it.
    func search(_ query: String) -> [String] {
        let query = (query.applyingTransform(.hiraganaToKatakana, reverse: true) ?? query).lowercased()
        guard !query.isEmpty else { return [] }
        guard !keywords.isEmpty else { return FuliccEmojiFallback.search(query, in: categories) }
        var exact: [String] = []
        var prefix: [String] = []
        var inside: [String] = []
        for entry in keywords {
            if entry.words.contains(query) {
                exact.append(entry.emoji)
            } else if entry.words.contains(where: { $0.hasPrefix(query) }) {
                prefix.append(entry.emoji)
            } else if query.count >= 2, entry.words.contains(where: { $0.contains(query) }) {
                inside.append(entry.emoji)
            }
        }
        return Array((exact + prefix + inside).prefix(80))
    }
}

enum FuliccEmojiFallback {
    typealias Category = FuliccEmoji.Category

    private static func range(_ ranges: [ClosedRange<UInt32>], textStyleToo: Bool = false) -> [String] {
        var result: [String] = []
        for range in ranges {
            for value in range {
                guard let scalar = Unicode.Scalar(value) else { continue }
                let properties = scalar.properties
                if properties.isEmojiPresentation {
                    result.append(String(scalar))
                } else if textStyleToo, properties.isEmoji, value > 0xFF {
                    result.append(String(scalar) + "\u{FE0F}")
                }
            }
        }
        return result
    }

    private static func flags(_ codes: String) -> [String] {
        codes.split(separator: " ").map { code in
            var flag = ""
            flag.unicodeScalars.append(contentsOf: code.unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 + $0.value - 65) })
            return flag
        }
    }

    static let categories: [Category] = [
        Category(id: "smileys", symbol: "face.smiling", label: "顔と人", emoji: range([
            0x1F600...0x1F64F, 0x1F910...0x1F92F, 0x1F970...0x1F97A, 0x1F9D0...0x1F9D0, 0x1FAE0...0x1FAE9,
            0x1F440...0x1F450, 0x1F466...0x1F487, 0x1F4AA...0x1F4AA, 0x1F590...0x1F596, 0x1F918...0x1F91F, 0x1FAF0...0x1FAF8,
        ], textStyleToo: true)),
        Category(id: "nature", symbol: "leaf", label: "動物と自然", emoji: range([
            0x1F400...0x1F43F, 0x1F980...0x1F9AE, 0x1F330...0x1F344, 0x1FAB0...0x1FABD,
        ], textStyleToo: true)),
        Category(id: "food", symbol: "fork.knife", label: "食べ物", emoji: range([
            0x1F345...0x1F37F, 0x1F950...0x1F96F, 0x1F9C0...0x1F9CB, 0x1FAD0...0x1FADB,
        ])),
        Category(id: "activity", symbol: "soccerball", label: "アクティビティ", emoji: range([
            0x1F380...0x1F3D3, 0x1F93A...0x1F94F, 0x26BD...0x26BE, 0x1FA80...0x1FA8F,
        ], textStyleToo: true)),
        Category(id: "travel", symbol: "car", label: "旅行と場所", emoji: range([
            0x1F680...0x1F6FF, 0x1F3D4...0x1F3F0, 0x1F30D...0x1F32F,
        ], textStyleToo: true)),
        Category(id: "objects", symbol: "lightbulb", label: "もの", emoji: range([
            0x1F4A1...0x1F4FF, 0x1F507...0x1F53D, 0x1F9E0...0x1F9FF, 0x1FA70...0x1FA7F, 0x1FA90...0x1FAAF,
        ], textStyleToo: true)),
        Category(id: "symbols", symbol: "heart", label: "記号", emoji: range([
            0x2764...0x2764, 0x1F493...0x1F49F, 0x1F5A4...0x1F5A4, 0x1F90D...0x1F90F, 0x2705...0x2705, 0x274C...0x274E,
            0x2753...0x2757, 0x2B50...0x2B55, 0x2648...0x2653, 0x1F7E0...0x1F7EB,
        ], textStyleToo: true)),
        Category(id: "flags", symbol: "flag", label: "旗", emoji: ["🏁", "🚩", "🎌", "🏳️", "🏳️‍🌈"] + flags(
            "JP US GB FR DE IT ES KR CN TW HK SG TH VN PH ID IN AU NZ CA MX BR AR"
        )),
    ]

    static func search(_ query: String, in categories: [Category]) -> [String] {
        guard query.allSatisfy({ $0.isASCII }), query.count >= 2 else { return [] }
        var results: [String] = []
        for category in categories {
            for emoji in category.emoji {
                guard let name = emoji.unicodeScalars.first?.properties.name?.lowercased() else { continue }
                if name.contains(query) { results.append(emoji) }
                if results.count >= 60 { return results }
            }
        }
        return results
    }
}
