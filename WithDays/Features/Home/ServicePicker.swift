import SwiftUI

/// A service inside WithDays, as the list from ＋ shows it.
struct WithDaysService: Identifiable, Hashable {
    let mode: HomeMode
    let name: String
    let summary: String
    let icon: String
    var id: String { mode.rawValue }

    /// The order a new install starts with.
    static let all: [WithDaysService] = [
        WithDaysService(mode: .slides, name: "Forma", summary: "スライドを作って、そのまま発表", icon: "ServiceIconSlides"),
        WithDaysService(mode: .notes, name: "Dott", summary: "手書きと文字のノート。書類のスキャンも", icon: "ServiceIconNotes"),
        WithDaysService(mode: .todo, name: "Listo", summary: "Appleのリマインダーをそのまま使うToDoリスト", icon: "ServiceIconTodo"),
        WithDaysService(mode: .go, name: "Go", summary: "最寄り駅の電車の時刻と、出かける前の準備", icon: "ServiceIconGo"),
        WithDaysService(mode: .mo, name: "Fince", summary: "収入と支出を記録して、お金の予定を立てる", icon: "ServiceIconPlanner"),
        WithDaysService(mode: .subs, name: "Subio", summary: "サブスクの支払いと更新日をまとめて管理", icon: "ServiceIconSubs"),
        WithDaysService(mode: .gallery, name: "Picta", summary: "写真をアルバムで整理。ロックもできる", icon: "ServiceIconGallery"),
        WithDaysService(mode: .noto, name: "Noto", summary: "書式・チェックリスト・添付つきのメモ", icon: "ServiceIconNoto"),
        WithDaysService(mode: .lirio, name: "Lirio", summary: "再生中の曲の歌詞を、曲に合わせて表示", icon: "ServiceIconLirio"),
        WithDaysService(mode: .fulicc, name: "Fulicc", summary: "フリック入力の日本語キーボード", icon: "ServiceIconFulicc"),
    ]
}

/// The user's order of the services and their favourites (kept on the device).
@MainActor
@Observable
final class ServiceShelf {
    static let shared = ServiceShelf()

    private static let orderKey = "serviceOrder"
    /// Set once the order has been put into QYOBI's (Daito, Forma … Noto); the user's own order counts after that.
    private static let qyobiOrderKey = "serviceOrderQYOBI"
    private static let favoritesKey = "serviceFavorites"

    private(set) var order: [String]
    private(set) var favorites: Set<String>

    private init() {
        let defaults = UserDefaults.standard
        let known = WithDaysService.all.map(\.id)
        if !defaults.bool(forKey: Self.qyobiOrderKey) {
            defaults.set(known, forKey: Self.orderKey)
            defaults.set(true, forKey: Self.qyobiOrderKey)
        }
        var saved = (defaults.stringArray(forKey: Self.orderKey) ?? []).filter(known.contains)
        // Services added since the order was saved go at the end.
        saved += known.filter { !saved.contains($0) }
        order = saved
        favorites = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? []).intersection(known)
    }

    private func service(_ id: String) -> WithDaysService? { WithDaysService.all.first { $0.id == id } }

    var favoriteServices: [WithDaysService] { order.filter(favorites.contains).compactMap(service) }
    var otherServices: [WithDaysService] { order.filter { !favorites.contains($0) }.compactMap(service) }
    /// Every service in the user's order, favourites not lifted (the sidebar's list).
    var orderedServices: [WithDaysService] { order.compactMap(service) }

    /// Moves rows within one section (favourites or the rest).
    func move(favorites inFavorites: Bool, from source: IndexSet, to destination: Int) {
        var favs = favoriteServices.map(\.id)
        var others = otherServices.map(\.id)
        if inFavorites { favs.move(fromOffsets: source, toOffset: destination) } else { others.move(fromOffsets: source, toOffset: destination) }
        order = favs + others
        save()
    }

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        setFavorite([id], on: !favorites.contains(id))
    }

    func setFavorite(_ ids: Set<String>, on: Bool) {
        if on { favorites.formUnion(ids) } else { favorites.subtract(ids) }
        save()
    }

    private func save() {
        UserDefaults.standard.set(order, forKey: Self.orderKey)
        UserDefaults.standard.set(Array(favorites), forKey: Self.favoritesKey)
    }
}

extension EnvironmentValues {
    /// Leaves the open service for WithDays (the calendar); set by Home for screens deep inside a service.
    @Entry var backToWithDays: (() -> Void)? = nil
}

/// The top-left button every tool has: it opens the sidebar. Next to other buttons there,
/// it is the first one in their pill.
struct WithDaysBackButton: View {
    var action: () -> Void = {}

    var body: some View {
        Button {
            AppShell.shared.openSidebar()
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.primary)
        }
        .accessibilityLabel("サイドバー")
    }
}

/// The ‹ for a screen inside a service that gets the way back from the environment.
struct WithDaysBackItem: ToolbarContent {
    let action: (() -> Void)?

    var body: some ToolbarContent {
        if let action {
            ToolbarItem(placement: .topBarLeading) {
                WithDaysBackButton(action: action)
            }
        }
    }
}

/// A service's icon: square art with the rounded corners of an app icon.
struct ServiceIcon: View {
    let name: String
    var size: CGFloat = 52

    var body: some View {
        Image(name)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}

/// Holding ＋: every service with its icon and what it is, opened out of ＋ over the whole screen.
/// 選択 lets the rows be reordered and starred; a swipe to the right stars one too.
struct ServicePicker: View {
    var onPick: (HomeMode) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var shelf = ServiceShelf.shared
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<String>()

    private var selecting: Bool { editMode.isEditing }

    private var allSelectedFavorite: Bool {
        !selection.isEmpty && selection.allSatisfy(shelf.isFavorite)
    }

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                let favorites = shelf.favoriteServices
                if !favorites.isEmpty {
                    Section("お気に入り") {
                        ForEach(favorites) { row($0) }
                            .onMove { shelf.move(favorites: true, from: $0, to: $1) }
                    }
                }
                Section(favorites.isEmpty ? "サービス" : "そのほか") {
                    ForEach(shelf.otherServices) { row($0) }
                        .onMove { shelf.move(favorites: false, from: $0, to: $1) }
                }
            }
            // The list's own edit mode: selection circles and reorder handles slide in natively.
            .environment(\.editMode, $editMode)
            .animation(.snappy, value: shelf.order)
            .animation(.snappy, value: shelf.favorites)
            .navigationTitle(selecting ? (selection.isEmpty ? "選択" : "\(selection.count)件選択") : "サービス")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("閉じる", systemImage: "xmark") { dismiss() }
                }
                if selecting {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button(allSelectedFavorite ? "お気に入りから外す" : "お気に入りに追加",
                               systemImage: allSelectedFavorite ? "star.fill" : "star") {
                            shelf.setFavorite(selection, on: !allSelectedFavorite)
                        }
                        .disabled(selection.isEmpty)
                        Button("完了", systemImage: "checkmark.circle.fill") {
                            withAnimation {
                                editMode = .inactive
                                selection = []
                            }
                        }
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("選択", systemImage: "checkmark.circle") {
                            withAnimation { editMode = .active }
                        }
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: shelf.favorites)
    }

    @ViewBuilder
    private func row(_ service: WithDaysService) -> some View {
        let favorite = shelf.isFavorite(service.id)
        // One row view in both modes (no swapping), so the list can animate into editing smoothly.
        // While editing, a tap selects the row (the list takes it) instead of opening the service.
        Button {
            if !selecting { onPick(service.mode) }
        } label: {
            rowContent(service, favorite: favorite)
        }
        .buttonStyle(.plain)
        .tag(service.id)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(favorite ? "外す" : "お気に入り", systemImage: favorite ? "star.slash.fill" : "star.fill") {
                shelf.toggleFavorite(service.id)
            }
            .tint(.yellow)
        }
    }

    private func rowContent(_ service: WithDaysService, favorite: Bool) -> some View {
        HStack(spacing: 14) {
            ServiceIcon(name: service.icon, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(service.name)
                        .font(.headline)
                    if favorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .accessibilityLabel("お気に入り")
                    }
                }
                Text(service.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
