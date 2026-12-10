import SwiftUI

enum NotoRoute: Hashable {
    case folder(UUID)
    case note(UUID, new: Bool)
    case trash
}

/// Noto: folders and notes, kept on this device only.
struct NotoRootView: View {
    @State private var path: [NotoRoute] = []
    private var store: NotoStore { .shared }

    var body: some View {
        NavigationStack(path: $path) {
            NotoFolderScreen(folder: nil, path: $path)
                .navigationDestination(for: NotoRoute.self) { route in
                    switch route {
                    case .folder(let id):
                        NotoFolderScreen(folder: id, path: $path)
                    case .note(let id, let new):
                        NotoEditorView(noteID: id, isNew: new)
                    case .trash:
                        NotoTrashScreen()
                    }
                }
        }
        .tint(Color(uiColor: NotoTheme.accent))
        // A note that was left empty is dropped once it's closed.
        .onChange(of: path) { old, new in
            let open = Set(new.compactMap(Self.noteID))
            for id in old.compactMap(Self.noteID) where !open.contains(id) {
                store.discardIfEmpty(id)
            }
        }
        .task { store.purgeExpired() }
    }

    private static func noteID(_ route: NotoRoute) -> UUID? {
        if case .note(let id, _) = route { return id }
        return nil
    }
}

/// How notes are listed; kept between visits.
enum NotoSort: String, CaseIterable {
    case updated, created, title

    var label: String {
        switch self {
        case .updated: "更新日"
        case .created: "作成日"
        case .title: "タイトル"
        }
    }
}

enum NotoGrouping: String, CaseIterable {
    case none, created, updated, title

    var label: String {
        switch self {
        case .none: "なし"
        case .created: "作成日"
        case .updated: "更新日"
        case .title: "タイトル"
        }
    }
}

/// One folder's screen (or the top): its folders, then its notes.
struct NotoFolderScreen: View {
    let folder: UUID?
    @Binding var path: [NotoRoute]

    private var store: NotoStore { .shared }
    @AppStorage("notoSort") private var sort = NotoSort.updated.rawValue
    @AppStorage("notoAscending") private var ascending = false
    @AppStorage("notoGrid") private var grid = false
    @AppStorage("notoGrouping") private var grouping = NotoGrouping.none.rawValue
    @State private var foldersOpen = true
    @State private var query = ""
    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<UUID> = []
    @State private var naming: NamePrompt?
    @State private var nameText = ""
    @State private var deletingFolder: NotoFolder?
    @State private var deletingNotes: Set<UUID>?
    @State private var movingNotes: Set<UUID>?
    @State private var movingFolder: NotoFolder?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct NamePrompt: Identifiable {
        enum Target { case new(UUID?), rename(UUID) }
        let target: Target
        let id = UUID()
    }

    private var selecting: Bool { editMode == .active }
    private var sortKey: NotoSort { NotoSort(rawValue: sort) ?? .updated }
    private var groupKey: NotoGrouping { NotoGrouping(rawValue: grouping) ?? .none }

    private var title: String { store.folder(folder)?.name ?? "Noto" }

    /// The notes shown: this folder's (the top shows every note), or the search results from all notes.
    private var shownNotes: [NotoNote] {
        let key = query.trimmingCharacters(in: .whitespaces)
        let live = store.notes.filter { !$0.isDeleted }
        let base: [NotoNote]
        if !key.isEmpty {
            base = live.filter { note in
                note.title.localizedStandardContains(key)
                    || (!note.locked && store.searchText(note.id).localizedStandardContains(key))
            }
        } else if let folder {
            base = live.filter { $0.folder == folder }
        } else {
            base = live
        }
        return base.sorted { lhs, rhs in
            let ordered: Bool
            switch sortKey {
            case .updated: ordered = lhs.updated < rhs.updated
            case .created: ordered = lhs.created < rhs.created
            case .title: ordered = lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            return ascending ? ordered : !ordered
        }
    }

    private struct NoteGroup: Identifiable {
        let id: String
        let notes: [NotoNote]
    }

    private var groups: [NoteGroup] {
        let notes = shownNotes
        var result: [NoteGroup] = []
        let pinned = notes.filter(\.pinned)
        if !pinned.isEmpty { result.append(NoteGroup(id: "ピン留め", notes: pinned)) }
        let rest = notes.filter { !$0.pinned }
        guard groupKey != .none else {
            if !rest.isEmpty { result.append(NoteGroup(id: pinned.isEmpty ? "" : "メモ", notes: rest)) }
            return result
        }
        var order: [String] = []
        var buckets: [String: [NotoNote]] = [:]
        for note in rest {
            let key: String
            switch groupKey {
            case .created: key = Self.dateBucket(note.created)
            case .updated: key = Self.dateBucket(note.updated)
            case .title: key = note.title.first.map { String($0).uppercased() } ?? "タイトルなし"
            case .none: key = ""
            }
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(note)
        }
        return result + order.map { NoteGroup(id: $0, notes: buckets[$0] ?? []) }
    }

    static func dateBucket(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今日" }
        if calendar.isDateInYesterday(date) { return "昨日" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: .now)).day ?? 0
        if days < 7 { return "過去7日間" }
        if days < 30 { return "過去30日間" }
        return date.formatted(.dateTime.year().month(.wide))
    }

    static func dateText(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits))
    }

    var body: some View {
        List(selection: $selection) {
            if query.isEmpty {
                folderSection
            }
            if grid, !selecting {
                ForEach(groups) { group in
                    Section {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14, alignment: .top)], spacing: 18) {
                            ForEach(group.notes) { note in
                                NotoGridItem(note: note)
                                    .onTapGesture { path.append(.note(note.id, new: false)) }
                                    .contextMenu { noteMenu(note) } preview: { NotoPreview(note: note) }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    } header: {
                        if !group.id.isEmpty { Text(group.id) }
                    }
                }
            } else {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.notes) { note in
                            NotoListRow(note: note)
                                .contentShape(Rectangle())
                                .onTapGesture { if !selecting { path.append(.note(note.id, new: false)) } }
                                .tag(note.id)
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button { store.update(note.id) { $0.pinned.toggle() } } label: {
                                        Label(note.pinned ? "ピン解除" : "ピン留め", systemImage: note.pinned ? "pin.slash.fill" : "pin.fill")
                                    }
                                    .tint(Color(uiColor: NotoTheme.accent))
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) { deletingNotes = [note.id] } label: { Label("削除", systemImage: "trash") }
                                }
                                .contextMenu { noteMenu(note) } preview: { NotoPreview(note: note) }
                        }
                    } header: {
                        if !group.id.isEmpty { Text(group.id) }
                    }
                }
            }
            if shownNotes.isEmpty {
                Text(query.isEmpty ? "メモはありません" : "見つかりません")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "検索")
        .navigationTitle(selecting ? "\(selection.count)件選択" : title)
        .toolbar { toolbar }
        .overlay(alignment: .bottomTrailing) {
            if !selecting {
                Button {
                    let note = store.createNote(in: folder)
                    path.append(.note(note.id, new: true))
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 24, weight: .semibold))
                        .frame(width: 64, height: 64)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .tint(Color(uiColor: NotoTheme.accent))
                .padding(.trailing, 20)
                .padding(.bottom, 24)
                .accessibilityLabel("新規メモ")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: selecting)
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("名前", text: $nameText)
            Button("キャンセル", role: .cancel) {}
            Button("保存") { commitName() }
        }
        .confirmationDialog("「\(deletingFolder?.name ?? "")」を削除しますか？", isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }), titleVisibility: .visible) {
            Button("削除", role: .destructive) {
                if let folder = deletingFolder { withAnimation { store.deleteFolder(folder.id) } }
            }
        } message: {
            Text("中のフォルダも削除されます。中のメモは最近削除した項目に7日間残ります。")
        }
        .confirmationDialog(deletingNotes?.count ?? 0 > 1 ? "\(deletingNotes?.count ?? 0)件のメモを削除しますか？" : "このメモを削除しますか？",
                            isPresented: Binding(get: { deletingNotes != nil }, set: { if !$0 { deletingNotes = nil } }), titleVisibility: .visible) {
            Button("削除", role: .destructive) {
                if let ids = deletingNotes { withAnimation { store.moveToTrash(ids) } }
                selection = []
                editMode = .inactive
            }
        } message: {
            Text("最近削除した項目に7日間残ります。")
        }
        .sheet(isPresented: Binding(get: { movingNotes != nil }, set: { if !$0 { movingNotes = nil } })) {
            NotoFolderPicker(title: "移動") { target in
                if let ids = movingNotes { store.move(ids, to: target) }
                selection = []
                editMode = .inactive
            }
        }
        .sheet(item: $movingFolder) { moving in
            NotoFolderPicker(title: "フォルダを移動", excluding: store.subtree(moving.id)) { target in
                store.moveFolder(moving.id, to: target)
            }
        }
    }

    // MARK: Folders

    @ViewBuilder
    private var folderSection: some View {
        let top = store.children(of: folder)
        Section(isExpanded: $foldersOpen) {
            ForEach(top) { item in
                folderRow(item)
            }
            .onMove { from, to in store.reorderFolders(in: folder, from: from, to: to) }
            if folder == nil {
                NavigationLink(value: NotoRoute.trash) {
                    Label {
                        HStack {
                            Text("最近削除した項目")
                            Spacer()
                            Text("\(store.notes.filter(\.isDeleted).count)")
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "trash")
                            .foregroundStyle(Color(uiColor: NotoTheme.accent))
                    }
                }
                .selectionDisabled()
            }
        } header: {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { foldersOpen.toggle() }
            } label: {
                HStack {
                    Text("フォルダ")
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .rotationEffect(.degrees(foldersOpen ? 0 : -90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// A folder, with its own folders under a disclosure when it has any.
    private func folderRow(_ item: NotoFolder) -> AnyView {
        let children = store.children(of: item.id)
        let row = NavigationLink(value: NotoRoute.folder(item.id)) {
            Label {
                HStack {
                    Text(item.name)
                    if item.pinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(store.count(in: item.id))")
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "folder")
                    .foregroundStyle(Color(uiColor: NotoTheme.accent))
            }
        }
        .selectionDisabled()
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { store.togglePin(folder: item.id) } label: {
                Label(item.pinned ? "ピン解除" : "ピン留め", systemImage: item.pinned ? "pin.slash.fill" : "pin.fill")
            }
            .tint(Color(uiColor: NotoTheme.accent))
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { deletingFolder = item } label: { Label("削除", systemImage: "trash") }
        }
        .contextMenu {
            Button { startNaming(.rename(item.id), current: item.name) } label: { Label("名前を変更", systemImage: "pencil") }
            Button { startNaming(.new(item.id), current: "") } label: { Label("フォルダを作成", systemImage: "folder.badge.plus") }
            Button { movingFolder = item } label: { Label("移動", systemImage: "folder") }
            Button(role: .destructive) { deletingFolder = item } label: { Label("削除", systemImage: "trash") }
        }
        if children.isEmpty { return AnyView(row) }
        return AnyView(DisclosureGroup {
            ForEach(children) { child in folderRow(child) }
                .onMove { from, to in store.reorderFolders(in: item.id, from: from, to: to) }
        } label: {
            row
        })
    }

    private var namingTitle: String {
        if case .rename = naming?.target { return "名前を変更" }
        return "新規フォルダ"
    }

    private func startNaming(_ target: NamePrompt.Target, current: String) {
        nameText = current
        naming = NamePrompt(target: target)
    }

    private func commitName() {
        let name = nameText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let naming else { return }
        switch naming.target {
        case .new(let parent): store.createFolder(name, in: parent)
        case .rename(let id): store.renameFolder(id, name)
        }
    }

    // MARK: Notes

    @ViewBuilder
    private func noteMenu(_ note: NotoNote) -> some View {
        Button { store.update(note.id) { $0.pinned.toggle() } } label: {
            Label(note.pinned ? "ピン解除" : "ピン留め", systemImage: note.pinned ? "pin.slash" : "pin")
        }
        Button { movingNotes = [note.id] } label: { Label("移動", systemImage: "folder") }
        Button { toggleLock(note) } label: {
            Label(note.locked ? "ロック解除" : "ロック", systemImage: note.locked ? "lock.open" : "lock")
        }
        Button { store.duplicate(note.id) } label: { Label("複製", systemImage: "plus.square.on.square") }
        Button(role: .destructive) { deletingNotes = [note.id] } label: { Label("削除", systemImage: "trash") }
    }

    private func toggleLock(_ note: NotoNote) {
        Task {
            guard await NotoLock.authenticate(note.locked ? "メモのロックを外します" : "メモをロックします") else { return }
            if note.locked {
                store.update(note.id) { $0.locked = false }
                store.save(note.id, content: store.content(note.id))
            } else {
                store.update(note.id) { $0.locked = true; $0.preview = "" }
                store.unlocked.remove(note.id)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if folder == nil, !selecting {
            ToolbarItem(placement: .topBarLeading) { WithDaysBackButton() }
        }
        if selecting {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完了") {
                    selection = []
                    editMode = .inactive
                }
                .fontWeight(.semibold)
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button("移動") { movingNotes = selection }
                    .disabled(selection.isEmpty)
                Spacer()
                Button("削除", role: .destructive) { deletingNotes = selection }
                    .disabled(selection.isEmpty)
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("並び替え", selection: $sort) {
                        ForEach(NotoSort.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                    }
                    Picker("順序", selection: $ascending) {
                        Text(sortKey == .title ? "A→Z" : "新しい順").tag(false)
                        Text(sortKey == .title ? "Z→A" : "古い順").tag(true)
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("並び替え")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { editMode = .active } label: { Label("選択", systemImage: "checkmark.circle") }
                    Button { grid.toggle() } label: {
                        Label(grid ? "リスト表示" : "グリッド表示", systemImage: grid ? "list.bullet" : "square.grid.2x2")
                    }
                    Picker(selection: $grouping) {
                        ForEach(NotoGrouping.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                    } label: {
                        Label("グループ化", systemImage: "rectangle.3.group")
                    }
                    .pickerStyle(.menu)
                    Button { startNaming(.new(folder), current: "") } label: { Label("新規フォルダ", systemImage: "folder.badge.plus") }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("その他")
            }
        }
    }
}

/// A note in the list: title, the first lines (two at most) and when it was changed, on the right.
struct NotoListRow: View {
    let note: NotoNote

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if note.pinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(Color(uiColor: NotoTheme.accent))
                    }
                    Text(note.title.isEmpty ? "新規メモ" : note.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                if note.locked {
                    Label("ロックされています", systemImage: "lock.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if !note.preview.isEmpty {
                    Text(note.preview)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            Text(NotoFolderScreen.dateText(note.updated))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
    }
}

/// A note in the grid: the start of its text as a small page, its title and date under it.
struct NotoGridItem: View {
    let note: NotoNote

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                if note.locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text(note.preview.isEmpty ? note.title : note.title + "\n" + note.preview)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
            }
            .frame(height: 128)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(note.title.isEmpty ? "新規メモ" : note.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            Text(NotoFolderScreen.dateText(note.updated))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

/// The long-press preview: the note larger (locked notes stay hidden).
struct NotoPreview: View {
    let note: NotoNote

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(note.title.isEmpty ? "新規メモ" : note.title)
                .font(.title3.weight(.bold))
            if note.locked {
                Label("ロックされています", systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
            } else {
                Text(String(NotoStore.shared.searchText(note.id).prefix(800)).replacingOccurrences(of: "\u{FFFC}", with: ""))
                    .font(.body)
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 320, height: 400, alignment: .topLeading)
        .background(Color(uiColor: .systemBackground))
    }
}

/// Where to move notes or a folder: the top, or any folder.
struct NotoFolderPicker: View {
    let title: String
    var excluding: Set<UUID> = []
    let onPick: (UUID?) -> Void
    @Environment(\.dismiss) private var dismiss
    private var store: NotoStore { .shared }

    var body: some View {
        NavigationStack {
            List {
                Button {
                    onPick(nil)
                    dismiss()
                } label: {
                    Label("トップ", systemImage: "tray")
                }
                ForEach(rows, id: \.0.id) { folder, depth in
                    Button {
                        onPick(folder.id)
                        dismiss()
                    } label: {
                        Label(folder.name, systemImage: "folder")
                            .padding(.leading, CGFloat(depth) * 20)
                    }
                }
            }
            .tint(Color(uiColor: NotoTheme.accent))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { CloseToolbarButton { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Every folder in tree order, with its depth.
    private var rows: [(NotoFolder, Int)] {
        var result: [(NotoFolder, Int)] = []
        func walk(_ parent: UUID?, _ depth: Int) {
            for folder in store.children(of: parent) where !excluding.contains(folder.id) {
                result.append((folder, depth))
                walk(folder.id, depth + 1)
            }
        }
        walk(nil, 0)
        return result
    }
}

/// 最近削除した項目: notes deleted in the last seven days, to restore or delete for good.
struct NotoTrashScreen: View {
    private var store: NotoStore { .shared }
    @State private var deleting: Set<UUID>?

    private var notes: [NotoNote] {
        store.notes.filter(\.isDeleted).sorted { ($0.deletedAt ?? .now) > ($1.deletedAt ?? .now) }
    }

    var body: some View {
        List {
            ForEach(notes) { note in
                VStack(alignment: .leading, spacing: 3) {
                    Text(note.title.isEmpty ? "新規メモ" : note.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(remaining(note))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button { withAnimation { store.restore(note.id) } } label: { Label("復元", systemImage: "arrow.uturn.backward") }
                        .tint(Color(uiColor: NotoTheme.accent))
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) { deleting = [note.id] } label: { Label("完全に削除", systemImage: "trash") }
                }
                .contextMenu {
                    Button { withAnimation { store.restore(note.id) } } label: { Label("復元", systemImage: "arrow.uturn.backward") }
                    Button(role: .destructive) { deleting = [note.id] } label: { Label("完全に削除", systemImage: "trash") }
                }
            }
            if notes.isEmpty {
                Text("最近削除したメモはありません")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("最近削除した項目")
        .toolbar {
            if !notes.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("すべて削除", role: .destructive) { deleting = Set(notes.map(\.id)) }
                }
            }
        }
        .confirmationDialog("完全に削除しますか？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("完全に削除", role: .destructive) {
                if let ids = deleting { withAnimation { store.deleteForever(ids) } }
            }
        } message: {
            Text("この操作は取り消せません。")
        }
    }

    private func remaining(_ note: NotoNote) -> String {
        guard let deleted = note.deletedAt else { return "" }
        let left = Int(ceil((deleted.addingTimeInterval(NotoStore.keepDeleted).timeIntervalSinceNow) / 86_400))
        return left <= 1 ? "まもなく完全に削除" : "あと\(left)日で完全に削除"
    }
}
