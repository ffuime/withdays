import Foundation

enum FlickDirection: Int, CaseIterable {
    case center, left, up, right, down
}

/// What one direction of a key does.
enum KeyOutput: Equatable {
    case text(String)
    /// 小゛゜'s tap: the last character through its variants.
    case cycleModifier
    case dakuten
    case handakuten
    case small
    /// a/A: the last letter's case.
    case caseToggle

    var label: String {
        switch self {
        case .text(let text): text
        case .cycleModifier: "小゛゜"
        case .dakuten: "゛"
        case .handakuten: "゜"
        case .small: "小"
        case .caseToggle: "a/A"
        }
    }
}

/// A key of the 12-key boards: its face and its five flicks (center, left, up, right, down).
struct FuliccKey: Identifiable, Equatable {
    let id: String
    let label: String
    let outputs: [KeyOutput?]
    var modifier = false

    init(_ id: String, label: String? = nil, modifier: Bool = false, _ outputs: [KeyOutput?]) {
        self.id = id
        let first: KeyOutput? = outputs.first ?? nil
        self.label = label ?? first?.label ?? id
        self.modifier = modifier
        var padded = outputs
        while padded.count < 5 { padded.append(nil) }
        self.outputs = padded
    }

    init(text id: String, label: String? = nil, _ texts: [String]) {
        self.init(id, label: label, texts.map { $0.isEmpty ? nil : KeyOutput.text($0) })
    }

    func output(_ direction: FlickDirection) -> KeyOutput? {
        outputs[direction.rawValue]
    }

    var hasFlicks: Bool { outputs.dropFirst().contains { $0 != nil } }
}

enum FuliccLayout {
    /// あ か さ / た な は / ま や ら / 小゛゜ わ 、。?!
    static let kana: [[FuliccKey]] = [
        [FuliccKey(text: "a", ["あ", "い", "う", "え", "お"]),
         FuliccKey(text: "ka", ["か", "き", "く", "け", "こ"]),
         FuliccKey(text: "sa", ["さ", "し", "す", "せ", "そ"])],
        [FuliccKey(text: "ta", ["た", "ち", "つ", "て", "と"]),
         FuliccKey(text: "na", ["な", "に", "ぬ", "ね", "の"]),
         FuliccKey(text: "ha", ["は", "ひ", "ふ", "へ", "ほ"])],
        [FuliccKey(text: "ma", ["ま", "み", "む", "め", "も"]),
         FuliccKey(text: "ya", ["や", "「", "ゆ", "」", "よ"]),
         FuliccKey(text: "ra", ["ら", "り", "る", "れ", "ろ"])],
        [FuliccKey("mod", label: "小゛゜", modifier: true, [.cycleModifier, .dakuten, .small, .handakuten]),
         FuliccKey(text: "wa", ["わ", "を", "ん", "ー"]),
         FuliccKey(text: "punct", label: "、。?!", ["、", "。", "？", "！", "…"])],
    ]

    /// @#/&_ ABC DEF / GHI JKL MNO / PQRS TUV WXYZ / a/A '"() .,?!
    static let alpha: [[FuliccKey]] = [
        [FuliccKey(text: "sym", label: "@#/&_", ["@", "#", "/", "&", "_"]),
         FuliccKey(text: "abc", label: "ABC", ["a", "b", "c"]),
         FuliccKey(text: "def", label: "DEF", ["d", "e", "f"])],
        [FuliccKey(text: "ghi", label: "GHI", ["g", "h", "i"]),
         FuliccKey(text: "jkl", label: "JKL", ["j", "k", "l"]),
         FuliccKey(text: "mno", label: "MNO", ["m", "n", "o"])],
        [FuliccKey(text: "pqrs", label: "PQRS", ["p", "q", "r", "s"]),
         FuliccKey(text: "tuv", label: "TUV", ["t", "u", "v"]),
         FuliccKey(text: "wxyz", label: "WXYZ", ["w", "x", "y", "z"])],
        [FuliccKey("case", label: "a/A", modifier: true, [.caseToggle]),
         FuliccKey(text: "quote", label: "'\"()", ["'", "\"", "(", ")"]),
         FuliccKey(text: "period", label: ".,?!", [".", ",", "?", "!"])],
    ]

    /// 1–9, then ( 0 . — each digit with a few symbols on its flicks.
    static let number: [[FuliccKey]] = {
        let flicks: [String: [String]] = [
            "1": ["☆", "♪", "→", ""], "2": ["¥", "$", "€", ""], "3": ["%", "°", "#", ""],
            "4": ["○", "＊", "・", ""], "5": ["+", "×", "÷", ""], "6": ["<", "=", ">", ""],
            "7": ["「", "」", "：", ""], "8": ["〒", "々", "〆", ""], "9": ["^", "|", "\\", ""],
            "0": ["~", "…", "&", ""],
        ]
        func digit(_ d: String) -> FuliccKey {
            FuliccKey(text: "n" + d, label: d, [d] + (flicks[d] ?? []))
        }
        return [
            [digit("1"), digit("2"), digit("3")],
            [digit("4"), digit("5"), digit("6")],
            [digit("7"), digit("8"), digit("9")],
            [FuliccKey(text: "paren", label: "()[]", ["(", ")", "[", "]"]),
             digit("0"),
             FuliccKey(text: "dot", label: ".,-/", [".", ",", "-", "/"])],
        ]
    }()
}

/// 小゛゜ for kana; case for letters.
enum FuliccKana {
    private static let cycles: [[Character]] = [
        ["あ", "ぁ"], ["い", "ぃ"], ["う", "ぅ", "ゔ"], ["え", "ぇ"], ["お", "ぉ"],
        ["か", "が"], ["き", "ぎ"], ["く", "ぐ"], ["け", "げ"], ["こ", "ご"],
        ["さ", "ざ"], ["し", "じ"], ["す", "ず"], ["せ", "ぜ"], ["そ", "ぞ"],
        ["た", "だ"], ["ち", "ぢ"], ["つ", "っ", "づ"], ["て", "で"], ["と", "ど"],
        ["は", "ば", "ぱ"], ["ひ", "び", "ぴ"], ["ふ", "ぶ", "ぷ"], ["へ", "べ", "ぺ"], ["ほ", "ぼ", "ぽ"],
        ["や", "ゃ"], ["ゆ", "ゅ"], ["よ", "ょ"], ["わ", "ゎ"],
    ]

    private static let voiced: Set<Character> = ["が", "ぎ", "ぐ", "げ", "ご", "ざ", "じ", "ず", "ぜ", "ぞ", "だ", "ぢ", "づ", "で", "ど",
                                                  "ば", "び", "ぶ", "べ", "ぼ", "ゔ"]
    private static let semiVoiced: Set<Character> = ["ぱ", "ぴ", "ぷ", "ぺ", "ぽ"]
    private static let smalls: Set<Character> = ["ぁ", "ぃ", "ぅ", "ぇ", "ぉ", "っ", "ゃ", "ゅ", "ょ", "ゎ"]

    static func cycled(_ char: Character) -> Character? {
        if char.isLetter, char.isASCII { return toggledCase(char) }
        guard let loop = cycles.first(where: { $0.contains(char) }), let index = loop.firstIndex(of: char) else { return nil }
        return loop[(index + 1) % loop.count]
    }

    /// The variant with ゛ / ゜ / small, or back to the plain one when it already is.
    static func variant(_ char: Character, _ output: KeyOutput) -> Character? {
        guard let loop = cycles.first(where: { $0.contains(char) }) else { return nil }
        let set: Set<Character>
        switch output {
        case .dakuten: set = voiced
        case .handakuten: set = semiVoiced
        case .small: set = smalls
        default: return nil
        }
        guard let target = loop.first(where: { set.contains($0) }) else { return nil }
        return char == target ? loop[0] : target
    }

    static func toggledCase(_ char: Character) -> Character {
        let string = String(char)
        return (char.isUppercase ? string.lowercased() : string.uppercased()).first ?? char
    }
}
