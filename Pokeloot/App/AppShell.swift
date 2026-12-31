import SwiftUI
import UIKit

@MainActor
@Observable
final class AppShell {
    static let shared = AppShell()

    var drawerOpen = false
    var dragX: CGFloat = 0
    var dragging = false
    var drawerWidth: CGFloat = 320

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

                HistoryDrawer(
                    isOpen: shell.drawerOpen,
                    close: { shell.closeSidebar() },
                    dragChanged: { shell.closeDragChanged($0) },
                    dragEnded: { shell.closeDragEnded($0, projected: $1) }
                )
                    .frame(width: width)
                    .offset(x: (progress - 1) * width * 0.3)
                    .opacity(0.4 + 0.6 * progress)

                PokelootRootView()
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

struct AppSwitcherSections: View {
    @Environment(AppModel.self) private var model
    @Environment(StatsModel.self) private var stats
    @State private var pokelootOpen = UserDefaults.standard.object(forKey: "sidebarPokelootOpen") as? Bool ?? true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let close: () -> Void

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

    var body: some View {
        Section(isExpanded: $pokelootOpen) {
            ForEach(pokelootItems) { item in
                row(title: item.title, subtitle: item.subtitle, current: stats.mode == item.id) {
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
        .onChange(of: pokelootOpen) { _, open in UserDefaults.standard.set(open, forKey: "sidebarPokelootOpen") }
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
        guard mode != stats.mode else { return }
        withAnimation(.easeInOut(duration: 0.35)) {
            switch mode {
            case .fire: stats.exit()
            case .stats: stats.enter(from: model)
            case .box: stats.openBox()
            case .data: stats.openData()
            }
        }
    }
}
