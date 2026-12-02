import SwiftUI

struct HistoryDrawer: View {
    @Environment(AppModel.self) private var model
    @Environment(StatsModel.self) private var stats
    let isOpen: Bool
    let close: () -> Void
    let dragChanged: (CGFloat) -> Void
    let dragEnded: (CGFloat, CGFloat) -> Void

    @State private var query = ""
    @State private var searching = false
    @FocusState private var focused: Bool
    @State private var rowFrames: [String: CGRect] = [:]
    @State private var dragAccepted: Bool?
    @State private var showHelp = false
    @State private var showSettings = false

    private var helpButton: some View {
        Button {
            Haptics.play(.light)
            showHelp = true
        } label: {
            Icon(name: "help", size: 20)
                .foregroundStyle(Palette.ink)
                .frame(width: 50, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("ヘルプ")
    }

    private var settingsButton: some View {
        Button {
            Haptics.play(.light)
            showSettings = true
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 50, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("設定")
    }

    private struct HistoryGroup: Identifiable {
        var id: String { title }
        let title: String
        var entries: [HistoryEntry]
    }

    private static func groupTitle(_ time: Double) -> String {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date()).timeIntervalSince1970 * 1000
        let day = 86_400_000.0
        if time >= today { return "今日" }
        if time >= today - day { return "昨日" }
        if time >= today - day * 7 { return "過去7日間" }
        return "それ以前"
    }

    private static func timeText(_ entry: HistoryEntry) -> String {
        timeText(entry.time)
    }

    private static func timeText(_ time: Double) -> String {
        let date = Date(timeIntervalSince1970: time / 1000)
        let group = groupTitle(time)
        let calendar = Calendar.current
        if group == "今日" || group == "昨日" {
            return String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        }
        return "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))"
    }

    private var groups: [HistoryGroup] {
        let key = Search.normalize(query)
        let list = model.history.filter { entry in
            key.isEmpty || Search.normalize([entry.title, entry.moves.joined(separator: " "), entry.judge].joined(separator: " ")).contains(key)
        }
        var result: [HistoryGroup] = []
        let pinned = list.filter(\.pinned)
        if !pinned.isEmpty { result.append(HistoryGroup(title: "ピン留め", entries: pinned)) }
        for entry in list where !entry.pinned {
            let title = Self.groupTitle(entry.time)
            if result.last?.title == title, !(result.last?.title == "ピン留め") {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append(HistoryGroup(title: title, entries: [entry]))
            }
        }
        return result
    }

    var body: some View {
        let sections = groups
        VStack(alignment: .leading, spacing: 0) {
            if stats.mode == .box || stats.mode == .data {
                HStack {
                    Spacer()
                    HStack(spacing: 0) {
                        helpButton
                        settingsButton
                    }
                    .padding(.horizontal, 4)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }
                .padding(.trailing, 16)
                .padding(.top, 8)
                .padding(.bottom, 8)
                List {
                    AppSwitcherSections(close: close)
                }
                .modifier(SidebarListStyle())
            } else {
            HStack(spacing: 12) {
                Spacer()
                HStack(spacing: 0) {
                Button {
                    Haptics.play(.light)
                    withAnimation(.snappy) {
                        searching.toggle()
                    }
                    if searching {
                        focused = true
                    } else {
                        query = ""
                        focused = false
                    }
                } label: {
                    Group {
                        if searching {
                            CloseButtonLabel(size: 17)
                        } else {
                            Icon(name: "search", size: 20)
                        }
                    }
                    .foregroundStyle(Palette.ink)
                        .frame(width: 50, height: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(searching ? "検索を閉じる" : "履歴を検索")
                helpButton
                settingsButton
                }
                .padding(.horizontal, 4)
                .glassEffect(.regular.interactive(), in: Capsule())
            }
            .padding(.leading, 24)
            .padding(.trailing, 16)
            .padding(.top, 8)
            .padding(.bottom, 8)

            List {
                AppSwitcherSections(close: close)
                Section {
                    if searching {
                        HStack(spacing: 8) {
                            Icon(name: "search", size: 16)
                                .foregroundStyle(Palette.secondary)
                            TextField("ポケモン・わざで検索", text: $query)
                                .focused($focused)
                                .submitLabel(.search)
                                .onChange(of: focused) { _, value in
                                    if !value, searching {
                                        withAnimation(.snappy) {
                                            searching = false
                                            query = ""
                                        }
                                    }
                                }
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(Palette.field, in: Capsule())
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    if stats.isStats {
                        statsRows
                    } else if sections.isEmpty {
                        emptyRow(query.isEmpty ? "計算した対面が\nここに自動で残ります" : "見つかりません")
                    } else {
                        ForEach(sections) { section in
                            Text(section.title)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Palette.secondary)
                                .padding(.top, 14)
                                .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 16))
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                            ForEach(section.entries) { entry in
                                row(entry)
                            }
                        }
                    }
                } header: {
                    Text("履歴")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .textCase(nil)
                        .padding(.leading, 8)
                        .padding(.top, 10)
                }
            }
            .modifier(SidebarListStyle())
            }
        }
        .background(Palette.card.ignoresSafeArea())
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
        }
        .sheet(isPresented: $showHelp) {
            HelpView()
        }
        .onChange(of: isOpen) { _, open in
            if !open {
                focused = false
                if searching {
                    searching = false
                    query = ""
                }
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .global)
                .onChanged { value in
                    if dragAccepted == nil {
                        let horizontal = abs(value.translation.width) > abs(value.translation.height)
                        let onRow = rowFrames.values.contains { $0.contains(value.startLocation) }
                        dragAccepted = horizontal && value.translation.width < 0 && !onRow
                    }
                    if dragAccepted == true {
                        dragChanged(value.translation.width)
                    }
                }
                .onEnded { value in
                    if dragAccepted == true {
                        dragEnded(value.translation.width, value.predictedEndTranslation.width)
                    }
                    dragAccepted = nil
                }
        )
        .animation(.snappy, value: model.history)
        .animation(.snappy, value: stats.history)
    }

    private struct StatsGroup: Identifiable {
        var id: String { title }
        let title: String
        var entries: [StatsHistoryEntry]
    }

    private var statsGroups: [StatsGroup] {
        let key = Search.normalize(query)
        let list = stats.history.filter { key.isEmpty || Search.normalize($0.title).contains(key) }
        var result: [StatsGroup] = []
        let pinned = list.filter(\.pinned)
        if !pinned.isEmpty { result.append(StatsGroup(title: "ピン留め", entries: pinned)) }
        for entry in list where !entry.pinned {
            let title = Self.groupTitle(entry.time)
            if result.last?.title == title {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append(StatsGroup(title: title, entries: [entry]))
            }
        }
        return result
    }

    @ViewBuilder
    private var statsRows: some View {
        let sections = statsGroups
        if sections.isEmpty {
            emptyRow(query.isEmpty ? "Stats Mode で見たポケモンが\nここに自動で残ります" : "見つかりません")
        } else {
            ForEach(sections) { section in
                Text(section.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.secondary)
                    .padding(.top, 14)
                    .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                ForEach(section.entries) { entry in
                    statsRow(entry)
                }
            }
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private func statsRow(_ entry: StatsHistoryEntry) -> some View {
        Button {
            close()
            stats.applyHistory(entry)
        } label: {
            HStack(spacing: 8) {
                SpriteView(name: entry.attacker.name, size: 46)
                VStack(spacing: 3) {
                    Text(entry.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    HStack(spacing: 4) {
                        if entry.pinned {
                            Icon(name: "pin", size: 11)
                                .foregroundStyle(Palette.accent)
                        }
                        Text(Self.timeText(entry.time))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Palette.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                SpriteView(name: entry.defender.name, size: 46)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.title)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            rowFrames["stats-" + entry.key] = frame
        }
        .onDisappear {
            rowFrames["stats-" + entry.key] = nil
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                stats.deleteHistory(entry)
            } label: {
                Label {
                    Text("削除")
                } icon: {
                    Image("trash")
                }
            }
            .tint(.red)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                stats.togglePin(entry)
            } label: {
                Label {
                    Text(entry.pinned ? "解除" : "ピン留め")
                } icon: {
                    Image("pin")
                }
            }
            .tint(Palette.accent)
        }
    }

    private func row(_ entry: HistoryEntry) -> some View {
        let judge = entry.judge.isEmpty ? "" : entry.judge + (entry.rate.isEmpty ? "" : "（\(entry.rate)）")
        let sub = [Self.timeText(entry), entry.moves.count > 1 ? "\(entry.moves[0]) 他\(entry.moves.count - 1)" : entry.moves.first ?? "", judge].filter { !$0.isEmpty }.joined(separator: " ・ ")
        return Button {
            close()
            model.applyHistory(entry)
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: -16) {
                    ForEach(Array(entry.attackers.prefix(2)), id: \.self) { name in
                        SpriteView(name: name, size: 46)
                    }
                }
                .frame(minWidth: 46, alignment: .leading)
                VStack(spacing: 3) {
                    Text(entry.moves.count > 1 ? "\(entry.moves[0]) 他\(entry.moves.count - 1)" : entry.moves.first ?? "")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    HStack(spacing: 4) {
                        if entry.pinned {
                            Icon(name: "pin", size: 11)
                                .foregroundStyle(Palette.accent)
                        }
                        Text(Self.timeText(entry))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Palette.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                SpriteView(name: entry.defender, size: 46)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.title) \(sub)")
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            rowFrames[entry.key] = frame
        }
        .onDisappear {
            rowFrames[entry.key] = nil
        }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                model.deleteHistory(entry)
            } label: {
                Label {
                    Text("削除")
                } icon: {
                    Image("trash")
                }
            }
            .tint(.red)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                model.togglePin(entry)
            } label: {
                Label {
                    Text(entry.pinned ? "解除" : "ピン留め")
                } icon: {
                    Image("pin")
                }
            }
            .tint(Palette.accent)
        }
        .contextMenu {
            Button {
                close()
                model.applyHistory(entry)
            } label: {
                Label {
                    Text("この条件を開く")
                } icon: {
                    Image("history")
                }
            }
            Button {
                model.togglePin(entry)
            } label: {
                Label {
                    Text(entry.pinned ? "ピン留めを解除" : "ピン留め")
                } icon: {
                    Image("pin")
                }
            }
            if let url = model.historyShareURL(entry) {
                ShareLink(item: url, preview: SharePreview(entry.title)) {
                    Label {
                        Text("共有")
                    } icon: {
                        Image("share")
                    }
                }
            }
            Divider()
            Button(role: .destructive) {
                model.deleteHistory(entry)
            } label: {
                Label {
                    Text("削除")
                } icon: {
                    Image("trash")
                }
            }
        } preview: {
            HistoryPreview(entry: entry)
        }
    }
}

private struct HistoryPreview: View {
    let entry: HistoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: -10) {
                ForEach(Array(entry.attackers.prefix(3)), id: \.self) { name in
                    SpriteView(name: name, size: 64)
                }
                Icon(name: "move_right", size: 22)
                    .foregroundStyle(Palette.secondary.opacity(0.5))
                    .padding(.horizontal, 16)
                SpriteView(name: entry.defender, size: 64)
            }
            Text(entry.title)
                .font(.headline)
                .foregroundStyle(Palette.ink)
            Text(entry.moves.joined(separator: "・"))
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(entry.judge)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Palette.rankDown)
                if !entry.rate.isEmpty {
                    Text(entry.rate)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.secondary)
                }
            }
            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        }
        .padding(20)
        .frame(width: 300, alignment: .leading)
        .background(Palette.card)
    }
}

struct SidebarListStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .environment(\.defaultMinListRowHeight, 10)
    }
}
