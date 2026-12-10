import MediaPlayer
import SlidesFeature
import SwiftUI
import UIKit

/// The screen's orientation (portrait, except while Forma plays) and the home screen's quick actions.
final class WithDaysAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        SlidesFonts.registerImportedFonts()
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Opened from a quick action (holding the icon): Pokéloot or THE 1900.
        if let type = options.shortcutItem?.type {
            MainActor.assumeIsolated { _ = ShellLaunch.handle(type) }
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = WithDaysSceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        SlidesOrientation.supported
    }
}

@main
struct WithDaysApp: App {
    @UIApplicationDelegateAdaptor(WithDaysAppDelegate.self) private var appDelegate
    @State private var store = CalendarStore()
    @State private var templates = TemplateStore()
    @State private var todos = TodoStore()
    @State private var toasts = ToastCenter()
    @State private var go = GoStore()
    @State private var mo = MoStore()
    @State private var notes = NotesStore()
    @State private var pokeloot = AppModel()
    @State private var pokeStats = StatsModel()
    @State private var pokeBox = BoxModel()
    @State private var the1900 = The1900Launch.shared
    @AppStorage(SettingsKey.theme, store: AppGroup.defaults) private var theme = AppTheme.system.rawValue

    var body: some Scene {
        WindowGroup {
            AppShellView()
                .environment(pokeloot)
                .environment(pokeStats)
                .environment(pokeBox)
                .environment(store)
                .environment(templates)
                .environment(todos)
                .environment(toasts)
                .environment(go)
                .environment(mo)
                .environment(notes)
                .tint(.brand)
                .preferredColorScheme(AppShell.shared.showsLirio ? .dark : (AppTheme(rawValue: theme) ?? .system).colorScheme)
                .onAppear {
                    AppSettings.applyAutoSleep(UserDefaults.standard.object(forKey: AppSettings.autoSleepKey) as? Bool ?? true)
                }
                // Pokéloot's links (pokefire://…): shared calculations and THE 1900.
                .onOpenURL { url in
                    guard url.scheme == "pokefire" else { return }
                    AppShell.shared.app = .pokeloot
                    if url.host == "the1900" {
                        the1900.open = true
                    } else {
                        pokeloot.open(url)
                    }
                }
                .fullScreenCover(isPresented: $the1900.open) {
                    The1900View()
                        .environment(pokeloot)
                        .environment(pokeStats)
                        .environment(pokeBox)
                }
        }
    }
}

struct WithDaysRootView: View {
    @Environment(CalendarStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch store.access {
            case .granted:
                HomeView()
            case .undetermined:
                Color(.systemBackground)
                    .ignoresSafeArea()
                    .task { await store.requestAccess() }
            case .denied:
                AccessDeniedView()
            }
        }
        // First launch: after the calendar question, ask for the music library (Go shows what's playing).
        .task(id: store.access == .undetermined) {
            guard store.access != .undetermined, MPMediaLibrary.authorizationStatus() == .notDetermined else { return }
            MPMediaLibrary.requestAuthorization { _ in }
        }
        .onChange(of: scenePhase) { _, phase in
            // Access may have been granted in the Settings app while we were away.
            if phase == .active { store.refreshStatus() }
        }
    }
}

struct AccessDeniedView: View {
    var body: some View {
        ContentUnavailableView {
            Label("カレンダーへのアクセスが必要です", systemImage: "calendar.badge.exclamationmark")
        } description: {
            Text("Daito は Appleのカレンダーの予定をそのまま表示・編集します。設定で「カレンダー」を「フルアクセス」にしてください。")
        } actions: {
            Button("設定を開く") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.glassProminent)
        }
    }
}
