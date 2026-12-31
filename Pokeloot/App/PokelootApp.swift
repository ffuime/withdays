import SwiftUI
import UIKit

final class PokelootAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let type = options.shortcutItem?.type {
            MainActor.assumeIsolated { _ = The1900Launch.shared.handle(type) }
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = PokelootSceneDelegate.self
        return configuration
    }
}

final class PokelootSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let type = shortcutItem.type
        completionHandler(MainActor.assumeIsolated { The1900Launch.shared.handle(type) })
    }
}

@main
struct PokelootApp: App {
    @UIApplicationDelegateAdaptor(PokelootAppDelegate.self) private var appDelegate
    @State private var launch = The1900Launch.shared
    @State private var model = AppModel()
    @State private var stats = StatsModel()
    @State private var box = BoxModel()
    @AppStorage(AppSettings.appearanceKey) private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            AppShellView()
                .environment(model)
                .environment(stats)
                .environment(box)
                .tint(Palette.accent)
                .onAppear {
                    AppSettings.applyAppearance(appearance)
                    AppSettings.applyAutoSleep(UserDefaults.standard.object(forKey: AppSettings.autoSleepKey) as? Bool ?? true)
                }
                .onOpenURL { url in
                    if url.host == "the1900" {
                        launch.open = true
                    } else {
                        model.open(url)
                    }
                }
                .fullScreenCover(isPresented: $launch.open) {
                    The1900View()
                        .environment(model)
                        .environment(stats)
                        .environment(box)
                }
        }
    }
}
