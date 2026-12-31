import AppIntents
import Observation
import UIKit

@Observable
@MainActor
final class The1900Launch {
    static let shared = The1900Launch()
    static let shortcutType = "me.ffui.pokefire.the1900"

    var open = false

    @discardableResult
    func handle(_ type: String) -> Bool {
        switch type {
        case Self.shortcutType:
            open = true
        default:
            return false
        }
        return true
    }
}

struct OpenThe1900Intent: AppIntent {
    static let title: LocalizedStringResource = "THE 1900を開く"
    static let description = IntentDescription("Pokéloot の THE 1900 を直接開きます。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        The1900Launch.shared.open = true
        return .result()
    }
}

struct PokelootShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenThe1900Intent(),
            phrases: ["\(.applicationName)でTHE 1900を開く"],
            shortTitle: "THE 1900",
            systemImageName: "character.book.closed"
        )
    }
}
