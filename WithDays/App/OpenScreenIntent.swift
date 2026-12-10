import AppIntents
import Foundation

/// The tools inside QYOBI, for the ショートカット app and Siri. Raw values stay as they were, so saved shortcuts keep working.
enum WithDaysScreen: String, AppEnum {
    case calendar, slides, notes, todo, go, planner, subscribes, gallery, holder, noto, lirio, fulicc

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "アプリ"

    static let caseDisplayRepresentations: [WithDaysScreen: DisplayRepresentation] = [
        .calendar: DisplayRepresentation(title: "Daito", image: .init(systemName: "calendar")),
        .slides: DisplayRepresentation(title: "Forma", image: .init(systemName: "rectangle.on.rectangle.angled")),
        .notes: DisplayRepresentation(title: "Dott", image: .init(systemName: "pencil.and.scribble")),
        .todo: DisplayRepresentation(title: "Listo", image: .init(systemName: "checklist")),
        .go: DisplayRepresentation(title: "Go", image: .init(systemName: "tram")),
        .planner: DisplayRepresentation(title: "Fince", image: .init(systemName: "yensign.circle")),
        .subscribes: DisplayRepresentation(title: "Subio", image: .init(systemName: "creditcard")),
        .gallery: DisplayRepresentation(title: "Picta", image: .init(systemName: "photo.on.rectangle")),
        .holder: DisplayRepresentation(title: "Holder", image: .init(systemName: "rectangle.portrait.on.rectangle.portrait")),
        .noto: DisplayRepresentation(title: "Noto", image: .init(systemName: "note.text")),
        .lirio: DisplayRepresentation(title: "Lirio", image: .init(systemName: "quote.bubble")),
        .fulicc: DisplayRepresentation(title: "Fulicc", image: .init(systemName: "keyboard")),
    ]

    var mode: HomeMode {
        switch self {
        case .calendar: .calendar
        case .todo: .todo
        case .slides: .slides
        case .notes: .notes
        case .go: .go
        case .planner: .mo
        case .subscribes: .subs
        case .gallery: .gallery
        case .holder: .holder
        case .noto: .noto
        case .lirio: .lirio
        case .fulicc: .fulicc
        }
    }
}

struct OpenScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "QYOBIのツールを開く"
    static let description = IntentDescription("Daito・Forma・Dott・Listo・Go・Fince・Subio・Picta・Noto・Lirio・Fulicc を直接開きます。")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "アプリ")
    var screen: WithDaysScreen

    init() {}

    init(screen: WithDaysScreen) {
        self.screen = screen
    }

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$screen)を開く")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        HomeModeRequest.open(screen.mode)
        return .result()
    }
}

/// Shows each app as its own shortcut in the ショートカット app.
struct WithDaysShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenScreenIntent(),
            phrases: [
                "\(.applicationName)で\(\.$screen)を開く",
                "\(.applicationName)の\(\.$screen)",
            ],
            shortTitle: "アプリを開く",
            systemImageName: "square.grid.2x2"
        )
        AppShortcut(
            intent: OpenPokelootIntent(),
            phrases: ["\(.applicationName)でPokélootを開く"],
            shortTitle: "Pokéloot",
            systemImageName: "flame"
        )
        AppShortcut(
            intent: OpenThe1900Intent(),
            phrases: ["\(.applicationName)でTHE 1900を開く"],
            shortTitle: "THE 1900",
            systemImageName: "character.book.closed"
        )
    }
}

/// Asks HomeView to show an app. Saved too, so a cold launch opens straight into it.
@MainActor
enum HomeModeRequest {
    static let notification = Notification.Name("WithDaysOpenMode")

    static func open(_ mode: HomeMode) {
        AppShell.shared.app = .withDays
        AppShell.shared.withDaysMode = mode.rawValue
        UserDefaults.standard.set(mode.rawValue, forKey: SettingsKey.homeMode)
        NotificationCenter.default.post(name: notification, object: mode.rawValue)
    }
}
