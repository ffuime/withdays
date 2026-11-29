import SwiftUI

struct PokelootRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(StatsModel.self) private var stats

    var body: some View {
        Group {
            if stats.mode == .box {
                BoxRoot()
                    .transition(.opacity)
            } else if stats.mode == .data {
                DataHome()
                    .transition(.opacity)
            } else {
                MainScreen(openDrawer: { AppShell.shared.openSidebar() })
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: stats.mode)
        .background(Palette.background.ignoresSafeArea())
        .overlay(alignment: .top) {
            ToastView()
        }
        .overlay {
            if model.isLoadingShare {
                LoadingOverlay()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.isLoadingShare)
        .onChange(of: stats.drawerRequests) { _, _ in
            AppShell.shared.openSidebar()
        }
    }
}

struct ToastView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if let toast = model.toast {
                Text(toast.text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.top, 8)
                    .padding(.horizontal, 24)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: model.toast)
        .allowsHitTesting(false)
    }
}

struct LoadingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.08).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("共有された条件を読み込み中…")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(24)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
    }
}
