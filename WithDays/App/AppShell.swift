import AppIntents
import SwiftUI
import UIKit

/// The two apps that share this one: WithDays (the calendar and its services) and Pokéloot.
enum ShellApp: String {
    case withDays, pokeloot
}

/// Which app fills the screen, and the sidebar that switches between their screens.
@MainActor
@Observable
final class AppShell {
    static let shared = AppShell()
    private static let appKey = "shellApp"

    var app: ShellApp = ShellApp(rawValue: UserDefaults.standard.string(forKey: AppShell.appKey) ?? "") ?? .withDays {
        didSet { UserDefaults.standard.set(app.rawValue, forKey: Self.appKey) }
    }
    /// The WithDays screen showing (HomeView keeps it current), for the sidebar's highlight.
    var withDaysMode = UserDefaults.standard.string(forKey: SettingsKey.homeMode) ?? HomeMode.calendar.rawValue
    var drawerOpen = false
    /// Lirio is on screen: the whole app goes dark, so the status bar is white over its artwork.
    var showsLirio: Bool { app == .withDays && withDaysMode == HomeMode.lirio.rawValue }
    var dragX: CGFloat = 0
    var dragging = false
    var drawerWidth: CGFloat = 320

    /// Opens the sidebar; a sheet in front is closed first, so the sidebar isn't hidden behind it.
    func openSidebar() {
        if let root = Self.keyWindow?.rootViewController, root.presentedViewController != nil {
            root.dismiss(animated: true) {
                Task { @MainActor in AppShell.shared.setDrawer(true) }
            }
            return
        }
        setDrawer(true)
    }

    func closeSidebar() {
        setDrawer(false)
    }

    func setDrawer(_ open: Bool) {
        guard open != drawerOpen || dragX != 0 else { return }
        if open != drawerOpen { Haptics.play(open ? .light : .soft) }
        if open { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        dragging = false
        dragX = 0
        drawerOpen = open
    }

    func edgeChanged(_ dx: CGFloat) {
        dragging = true
        dragX = max(0, dx)
    }

    func edgeEnded(_ dx: CGFloat, projected: CGFloat) {
        dragging = false
        setDrawer(projected > drawerWidth * 0.4 || dx > drawerWidth * 0.5)
    }

    func closeDragChanged(_ dx: CGFloat) {
        dragging = true
        dragX = min(0, dx)
    }

    func closeDragEnded(_ dx: CGFloat, projected: CGFloat) {
        dragging = false
        setDrawer(!(projected < -drawerWidth * 0.35 || dx < -drawerWidth * 0.4))
    }

    static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }
}

/// The swipe in from the very left edge that opens the sidebar, on the whole window. A navigation
/// stack's swipe back goes first (so it still goes back inside a service), and every other pan waits
/// for this one (so the calendar's paging gives way at the edge).
final class SidebarEdgePan: NSObject, UIGestureRecognizerDelegate {
    static let shared = SidebarEdgePan()
    private weak var window: UIWindow?
    private var recognizer: UIScreenEdgePanGestureRecognizer?

    func install(on window: UIWindow) {
        guard self.window !== window else { return }
        if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
        let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handle(_:)))
        pan.edges = .left
        pan.delegate = self
        window.addGestureRecognizer(pan)
        recognizer = pan
        self.window = window
    }

    @objc private func handle(_ pan: UIScreenEdgePanGestureRecognizer) {
        let dx = pan.translation(in: pan.view).x
        let velocity = pan.velocity(in: pan.view).x
        let state = pan.state
        MainActor.assumeIsolated {
            switch state {
            case .began, .changed:
                AppShell.shared.edgeChanged(dx)
            case .ended:
                AppShell.shared.edgeEnded(dx, projected: dx + velocity * 0.25)
            default:
                AppShell.shared.edgeEnded(0, projected: 0)
            }
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let open = MainActor.assumeIsolated { AppShell.shared.drawerOpen }
        return !open && window?.rootViewController?.presentedViewController == nil
    }

    private func isNavigationPop(_ other: UIGestureRecognizer) -> Bool {
        if other is UIScreenEdgePanGestureRecognizer { return true }
        var responder: UIResponder? = other.view
        while let current = responder {
            if let navigation = current as? UINavigationController {
                return other === navigation.interactivePopGestureRecognizer || other === navigation.interactiveContentPopGestureRecognizer
            }
            responder = current.next
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer !== gestureRecognizer && isNavigationPop(otherGestureRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UIPanGestureRecognizer && !isNavigationPop(otherGestureRecognizer)
    }
}

/// Puts the edge swipe on the window as soon as the app has one.
private struct SidebarEdgeInstaller: UIViewRepresentable {
    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { SidebarEdgePan.shared.install(on: window) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: Probe, context: Context) {}
}

/// The whole app: the sidebar behind, and WithDays or Pokéloot in front, pushed aside while it's open.
struct AppShellView: View {
    private var shell: AppShell { .shared }

    var body: some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width * 0.8, 340)
            let base: CGFloat = shell.drawerOpen ? width : 0
            let offset = max(0, min(width, base + shell.dragX))
            let progress = width > 0 ? offset / width : 0

            ZStack(alignment: .topLeading) {
                Palette.card.ignoresSafeArea()

                ShellSidebar()
                    .frame(width: width)
                    .offset(x: (progress - 1) * width * 0.3)
                    .opacity(0.4 + 0.6 * progress)

                content
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .allowsHitTesting(progress < 0.01)
                    .overlay {
                        Color.black
                            .opacity(0.14 * progress)
                            .ignoresSafeArea()
                            .allowsHitTesting(progress > 0.01)
                            .onTapGesture { shell.closeSidebar() }
                    }
                    .mask {
                        RoundedRectangle(cornerRadius: 44 * progress, style: .continuous)
                            .ignoresSafeArea()
                    }
                    .shadow(color: .black.opacity(0.12 * progress), radius: 24, x: -4)
                    .offset(x: offset)
                    .simultaneousGesture(closeGesture, including: shell.drawerOpen ? .all : .none)
            }
            .onAppear { shell.drawerWidth = width }
            .onChange(of: width) { _, value in shell.drawerWidth = value }
            .animation(shell.dragging ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: shell.drawerOpen)
            .animation(shell.dragging ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: shell.dragX)
        }
        .background(SidebarEdgeInstaller())
    }

    private var content: some View {
        ZStack {
            if shell.app == .pokeloot {
                PokelootRootView()
                    .tint(Palette.accent)
                    .transition(.opacity)
            } else {
                WithDaysRootView()
                    .tint(.brand)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: shell.app)
    }

    private var closeGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                shell.closeDragChanged(value.translation.width)
            }
            .onEnded { value in
                shell.closeDragEnded(value.translation.width, projected: value.predictedEndTranslation.width)
            }
    }
}

/// What the sidebar shows: Pokéloot's (the list of apps over its history) or WithDays' (the list of apps).
struct ShellSidebar: View {
    private var shell: AppShell { .shared }

    var body: some View {
        if shell.app == .pokeloot {
            HistoryDrawer(
                isOpen: shell.drawerOpen,
                close: { shell.closeSidebar() },
                dragChanged: { shell.closeDragChanged($0) },
                dragEnded: { shell.closeDragEnded($0, projected: $1) }
            )
        } else {
            WithDaysSidebar()
        }
    }
}

struct WithDaysSidebar: View {
    @State private var dragAccepted: Bool?

    var body: some View {
        List {
            AppSwitcherSections(close: { AppShell.shared.closeSidebar() })
        }
        .modifier(SidebarListStyle())
        .background(Palette.card.ignoresSafeArea())
        .simultaneousGesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .global)
                .onChanged { value in
                    if dragAccepted == nil {
                        dragAccepted = abs(value.translation.width) > abs(value.translation.height) && value.translation.width < 0
                    }
                    if dragAccepted == true { AppShell.shared.closeDragChanged(value.translation.width) }
                }
                .onEnded { value in
                    if dragAccepted == true {
                        AppShell.shared.closeDragEnded(value.translation.width, projected: value.predictedEndTranslation.width)
                    }
                    dragAccepted = nil
                }
        )
    }
}

/// Every screen of both apps, as list sections under a heading for each app. A heading folds its section
/// away the way a list does.
struct AppSwitcherSections: View {
    @Environment(AppModel.self) private var model
    @Environment(StatsModel.self) private var stats
    /// Plain state (saved on change) so folding animates; @AppStorage updates don't carry the animation.
    @State private var pokelootOpen = UserDefaults.standard.object(forKey: "sidebarPokelootOpen") as? Bool ?? true
    @State private var withDaysOpen = UserDefaults.standard.object(forKey: "sidebarWithDaysOpen") as? Bool ?? true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let close: () -> Void

    private var shell: AppShell { .shared }

    private struct PokelootItem: Identifiable {
        let id: AppMode
        let title: String
        let subtitle: String
        let symbol: String?
        let image: String?
        let tint: Color
    }

    private let pokelootItems: [PokelootItem] = [
        PokelootItem(id: .fire, title: "PokéFire", subtitle: "ダメージ計算", symbol: nil, image: "tab_attack", tint: Palette.attack),
        PokelootItem(id: .stats, title: "PokéStats", subtitle: "使用率・ステータス", symbol: "chart.pie", image: nil, tint: Palette.accent),
        PokelootItem(id: .data, title: "PokéData", subtitle: "ポケモン・わざ・とくせい・もちもの図鑑", symbol: "books.vertical", image: nil, tint: Color(hex: 0xE09A1B)),
        PokelootItem(id: .box, title: "PokéBox", subtitle: "ポケモン・チーム管理", symbol: "cube.box", image: nil, tint: Color(hex: 0x20A6A6)),
    ]

    private var services: [WithDaysService] {
        ServiceShelf.shared.orderedServices
    }

    var body: some View {
        Section(isExpanded: $pokelootOpen) {
            ForEach(pokelootItems) { item in
                row(title: item.title, subtitle: item.subtitle, current: shell.app == .pokeloot && stats.mode == item.id) {
                    Group {
                        if let image = item.image {
                            Icon(name: image, size: 18)
                        } else if let symbol = item.symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 17, weight: .semibold))
                        }
                    }
                    .foregroundStyle(item.tint)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(item.tint.opacity(0.12)))
                } action: {
                    openPokeloot(item.id)
                }
            }
        } header: {
            heading("Pokéloot", open: $pokelootOpen)
        }
        Section(isExpanded: $withDaysOpen) {
            row(title: "Daito", subtitle: "Appleのカレンダーと同期する月表示カレンダー", current: isCurrent(.calendar)) {
                ServiceIcon(name: "ServiceIconDaito", size: 36)
            } action: {
                openWithDays(.calendar)
            }
            ForEach(services) { service in
                row(title: service.name, subtitle: service.summary, current: isCurrent(service.mode)) {
                    ServiceIcon(name: service.icon, size: 36)
                } action: {
                    openWithDays(service.mode)
                }
            }
        } header: {
            heading("QYOBI", open: $withDaysOpen)
        }
        .onChange(of: pokelootOpen) { _, open in UserDefaults.standard.set(open, forKey: "sidebarPokelootOpen") }
        .onChange(of: withDaysOpen) { _, open in UserDefaults.standard.set(open, forKey: "sidebarWithDaysOpen") }
    }

    private func isCurrent(_ mode: HomeMode) -> Bool {
        guard shell.app == .withDays else { return false }
        if mode == .gallery && shell.withDaysMode == HomeMode.holder.rawValue { return true }
        return shell.withDaysMode == mode.rawValue
    }

    private func heading(_ title: String, open: Binding<Bool>) -> some View {
        Button {
            Haptics.play(.light)
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { open.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.secondary)
                    .rotationEffect(.degrees(open.wrappedValue ? 0 : -90))
            }
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .textCase(nil)
        .accessibilityLabel(title)
        .accessibilityValue(open.wrappedValue ? "開いている" : "閉じている")
    }

    private func row<IconView: View>(title: String, subtitle: String, current: Bool, @ViewBuilder icon: () -> IconView, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon()
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Palette.ink)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(current ? Palette.field : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(current ? .isSelected : [])
        .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func openPokeloot(_ mode: AppMode) {
        close()
        Haptics.play(.medium)
        withAnimation(.easeInOut(duration: 0.35)) {
            shell.app = .pokeloot
            if mode != stats.mode {
                switch mode {
                case .fire: stats.exit()
                case .stats: stats.enter(from: model)
                case .box: stats.openBox()
                case .data: stats.openData()
                }
            }
        }
    }

    private func openWithDays(_ mode: HomeMode) {
        close()
        Haptics.play(.medium)
        HomeModeRequest.open(mode)
    }
}

/// The home screen's quick actions (holding the app icon).
@MainActor
enum ShellLaunch {
    static let pokelootType = "com.ffuime.withdays.pokeloot"

    @discardableResult
    static func handle(_ type: String) -> Bool {
        switch type {
        case pokelootType:
            AppShell.shared.app = .pokeloot
        case The1900Launch.shortcutType:
            AppShell.shared.app = .pokeloot
            The1900Launch.shared.open = true
        default:
            return false
        }
        return true
    }
}

struct OpenPokelootIntent: AppIntent {
    static let title: LocalizedStringResource = "Pokélootを開く"
    static let description = IntentDescription("Pokéloot（PokéFire・PokéStats・PokéData・PokéBox）を直接開きます。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShell.shared.app = .pokeloot
        return .result()
    }
}

/// Hands the quick action the app was opened or brought back with to `ShellLaunch`.
final class WithDaysSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        let type = shortcutItem.type
        completionHandler(MainActor.assumeIsolated { ShellLaunch.handle(type) })
    }
}
