import Foundation

/// Every Fulicc setting: its key in the App Group's defaults and its default value. The app edits them; the
/// keyboard reads them each time it appears.
enum FK {
    static let theme = "fulicc.theme"
    static let flickThreshold = "fulicc.flickThreshold"
    static let keyHeight = "fulicc.keyHeight"
    static let learning = "fulicc.learning"
    static let haptics = "fulicc.haptics"
    static let sound = "fulicc.sound"

    /// Bumped when the app changes something the keyboard keeps (the dictionary, the learning).
    static let revision = "fulicc.state.revision"
    static let lastSeen = "fulicc.state.lastSeen"
    static let fullAccess = "fulicc.state.fullAccess"

    static let defaults: [String: Any] = [
        theme: 0,
        flickThreshold: 22.0,
        keyHeight: 50.0,
        learning: true,
        haptics: true,
        sound: false,
    ]

    static let flickRange: ClosedRange<Double> = 10...40
    static let keyHeightRange: ClosedRange<Double> = 40...62
}

/// Fulicc's shared storage: settings in the App Group's defaults, the dictionary and the learning as files in its
/// container. The same code runs in QYOBI (the settings) and in the keyboard.
enum FuliccGroup {
    static let baseIdentifier = "group.com.ffuime.withdays"

    /// SideStore / AltStore rename App Groups when they re-sign, and list the real names under `ALTAppGroups`.
    static let identifier: String? = {
        var candidates: [String] = []
        if let groups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            candidates += groups
        }
        candidates.append(baseIdentifier)
        if let bundleID = Bundle.main.bundleIdentifier {
            var appID = bundleID
            for suffix in [".fulicc", ".widget", ".subsreport"] where appID.hasSuffix(suffix) {
                appID = String(appID.dropLast(suffix.count))
            }
            candidates.append("group." + appID)
        }
        return candidates.first { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil }
    }()

    static var isAvailable: Bool { identifier != nil }

    static let defaults: UserDefaults = {
        let defaults = identifier.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        defaults.register(defaults: FK.defaults)
        return defaults
    }()

    /// `Fulicc/` in the group container.
    static var directory: URL? {
        guard let root = identifier.flatMap({ FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }) else {
            return nil
        }
        let url = root.appendingPathComponent("Fulicc", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var dictionaryDirectory: URL? {
        directory?.appendingPathComponent("Dictionary", isDirectory: true)
    }

    static var memoryDirectory: URL? {
        guard let url = directory?.appendingPathComponent("Memory", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Written last when the dictionary is installed, so a half-finished download never counts.
    static var dictionaryMarker: URL? {
        directory?.appendingPathComponent("dictionary.json")
    }

    struct DictionaryInfo: Codable {
        var version: String
        var installed: Date
        var bytes: Int64
    }

    static var dictionaryInfo: DictionaryInfo? {
        guard let marker = dictionaryMarker, let data = try? Data(contentsOf: marker),
              let info = try? JSONDecoder().decode(DictionaryInfo.self, from: data),
              let dictionary = dictionaryDirectory,
              FileManager.default.fileExists(atPath: dictionary.appendingPathComponent("louds").path) else { return nil }
        return info
    }

    static func touch() {
        defaults.set(Date().timeIntervalSince1970, forKey: FK.revision)
    }

    /// The converter's learning is its files; deleting them starts it over.
    static func resetLearning() {
        if let directory {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("Memory", isDirectory: true))
        }
        touch()
    }
}

enum FuliccTheme: Int, CaseIterable, Identifiable {
    case system, light, dark
    var id: Int { rawValue }

    var label: String {
        switch self {
        case .system: "システム"
        case .light: "ライト"
        case .dark: "ダーク"
        }
    }
}
