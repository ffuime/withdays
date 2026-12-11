import SwiftUI
import UIKit

// MARK: - Panels: what they do

extension FuliccState {
    func togglePanel(_ panel: Panel) {
        feedback()
        if isComposing { commitRaw() }
        dismissPredictions()
        undoText = nil
        if panel == .clipboard, hasFullAccess { clips = FuliccClipboard.load() }
        if panel == .phrases, hasFullAccess { phrases = FuliccPhrases.load() }
        withAnimation(.snappy(duration: 0.24)) { self.panel = self.panel == panel ? nil : panel }
    }

    func closePanel() {
        feedback()
        withAnimation(.snappy(duration: 0.24)) { panel = nil }
    }

    /// Keeps what was copied since the keyboard last looked.
    func captureClipboard() {
        guard FuliccGroup.defaults.bool(forKey: FK.clipboard) else { return }
        let pasteboard = UIPasteboard.general
        let count = pasteboard.changeCount
        guard count != FuliccGroup.defaults.integer(forKey: FK.clipChangeCount) else { return }
        FuliccGroup.defaults.set(count, forKey: FK.clipChangeCount)
        guard pasteboard.hasStrings, let text = pasteboard.string else { return }
        clips = FuliccClipboard.add(text, to: FuliccClipboard.load())
        FuliccClipboard.save(clips)
    }

    func insertClip(_ clip: FuliccClip) {
        feedback()
        proxy?.insertText(clip.text)
        withAnimation(.snappy(duration: 0.24)) { panel = nil }
    }

    func togglePin(_ clip: FuliccClip) {
        guard let index = clips.firstIndex(of: clip) else { return }
        clips[index].pinned.toggle()
        withAnimation(.snappy) { clips = FuliccClipboard.sorted(clips) }
        FuliccClipboard.save(clips)
    }

    func removeClip(_ clip: FuliccClip) {
        withAnimation(.snappy) { clips.removeAll { $0.id == clip.id } }
        FuliccClipboard.save(clips)
    }

    func insertPhrase(_ phrase: FuliccPhrase) {
        feedback()
        proxy?.insertText(phrase.text)
        withAnimation(.snappy(duration: 0.24)) { panel = nil }
    }

    func insertEmoji(_ emoji: String) {
        feedback()
        if isComposing { commitRaw() }
        proxy?.insertText(emoji)
        var recent = recentEmoji.filter { $0 != emoji }
        recent.insert(emoji, at: 0)
        recentEmoji = Array(recent.prefix(32))
        UserDefaults.standard.set(recentEmoji, forKey: FK.recentEmoji)
    }

    func deleteBackwardInPanel() {
        feedback()
        proxy?.deleteBackward()
    }

    func startEmojiSearch() {
        feedback()
        emojiQuery = ""
        emojiResults = []
        if mode == .number { mode = textMode }
        withAnimation(.snappy(duration: 0.24)) {
            emojiSearching = true
            panel = nil
        }
    }

    func endEmojiSearch() {
        withAnimation(.snappy(duration: 0.24)) {
            emojiSearching = false
            panel = .emoji
        }
    }

    func searchEmoji(_ query: String) {
        emojiQuery = query
        emojiResults = emoji.search(query)
    }
}

// MARK: - Candidate bar while a panel is open

/// The bar over a panel: the emoji categories (icons only) with search, or the panel's name and the way back.
struct FuliccPanelBar: View {
    @Environment(FuliccState.self) private var state

    var body: some View {
        Group {
            if state.emojiSearching {
                search
            } else if state.panel == .emoji {
                categories
            } else {
                titled
            }
        }
        .padding(.horizontal, 6)
    }

    private var titled: some View {
        HStack(spacing: 4) {
            FuliccBarButton(symbol: "keyboard", label: "キーボードに戻る") { state.closePanel() }
            Label(state.panel == .clipboard ? "クリップボード" : "定型文", systemImage: state.panel == .clipboard ? "doc.on.clipboard" : "text.bubble")
                .font(.system(size: 15, weight: .semibold))
                .opacity(0.7)
            Spacer()
        }
    }

    private var categories: some View {
        HStack(spacing: 2) {
            FuliccBarButton(symbol: "magnifyingglass", label: "絵文字を検索") { state.startEmojiSearch() }
            HStack(spacing: 0) {
                if !state.recentEmoji.isEmpty {
                    category("recent", "clock", "最近使った絵文字")
                }
                ForEach(state.emoji.categories) { category($0.id, $0.symbol, $0.label) }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func category(_ id: String, _ symbol: String, _ label: String) -> some View {
        Button {
            state.selectionFeedback()
            state.emojiCategory = id
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(state.emojiCategory == id ? state.palette.accent : state.palette.text.opacity(0.55))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var search: some View {
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)).opacity(0.5)
                Text(state.emojiQuery.isEmpty ? "絵文字を検索" : state.emojiQuery)
                    .font(.system(size: 15, weight: .medium))
                    .opacity(state.emojiQuery.isEmpty ? 0.4 : 1)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .glassEffect(.regular, in: .capsule)
            .fixedSize()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(state.emojiResults.enumerated()), id: \.offset) { _, emoji in
                        Button { state.insertEmoji(emoji) } label: {
                            Text(emoji)
                                .font(.system(size: 26))
                                .frame(width: 42)
                                .frame(maxHeight: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            FuliccBarButton(symbol: "xmark", label: "検索をやめる") { state.endEmojiSearch() }
        }
    }
}

// MARK: - Panels

struct FuliccPanel: View {
    @Environment(FuliccState.self) private var state

    var body: some View {
        Group {
            if !state.hasFullAccess, state.panel != .emoji {
                notice("フルアクセスをオンにすると使えます", symbol: "lock")
            } else {
                switch state.panel {
                case .clipboard?: FuliccClipboardPanel()
                case .phrases?: FuliccPhrasesPanel()
                case .emoji?: FuliccEmojiPanel()
                case nil: EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(state.palette.background)
    }

    private func notice(_ text: String, symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26))
            Text(text).font(.system(size: 14, weight: .medium))
        }
        .opacity(0.5)
    }
}

struct FuliccClipboardPanel: View {
    @Environment(FuliccState.self) private var state

    var body: some View {
        if state.clips.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 26))
                Text("コピーした文字がここに残ります").font(.system(size: 14, weight: .medium))
            }
            .opacity(0.5)
        } else {
            List {
                ForEach(state.clips) { clip in
                    Button { state.insertClip(clip) } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Text(clip.text)
                                .font(.system(size: 15))
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if clip.pinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(state.palette.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .leading) {
                        Button(clip.pinned ? "固定をやめる" : "固定", systemImage: clip.pinned ? "pin.slash" : "pin") { state.togglePin(clip) }
                            .tint(state.palette.accent)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("削除", systemImage: "trash", role: .destructive) { state.removeClip(clip) }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
}

struct FuliccPhrasesPanel: View {
    @Environment(FuliccState.self) private var state

    var body: some View {
        if state.phrases.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "text.bubble").font(.system(size: 26))
                Text("定型文は QYOBI の Fulicc で追加できます").font(.system(size: 14, weight: .medium))
            }
            .opacity(0.5)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(state.phrases) { phrase in
                        Button { state.insertPhrase(phrase) } label: {
                            Text(phrase.text)
                                .font(.system(size: 15))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        }
                        .buttonStyle(FuliccKeyButtonStyle(side: false))
                    }
                }
                .padding(FuliccSettings.spacing)
            }
        }
    }
}

/// Every emoji in one long vertical scroll, a section per category; the bar's icons jump to one.
struct FuliccEmojiPanel: View {
    @Environment(FuliccState.self) private var state

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 2)], spacing: 2, pinnedViews: []) {
                    if !state.recentEmoji.isEmpty {
                        section("recent", "最近使った絵文字", state.recentEmoji)
                    }
                    ForEach(state.emoji.categories) { category in
                        section(category.id, category.label, category.emoji)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 56)
            }
            .onChange(of: state.emojiCategory) { _, id in
                if let id { reader.scrollTo(id, anchor: .top) }
            }
        }
        .overlay(alignment: .bottom) {
            HStack {
                Button { state.closePanel() } label: {
                    Text(state.textMode == .kana ? "あいう" : "ABC")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("キーボードに戻る")
                Spacer()
                Button { state.deleteBackwardInPanel() } label: {
                    Image(systemName: "delete.left")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 52, height: 40)
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("削除")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
        }
    }

    @ViewBuilder
    private func section(_ id: String, _ label: String, _ emoji: [String]) -> some View {
        Section {
            ForEach(Array(emoji.enumerated()), id: \.offset) { _, item in
                Button { state.insertEmoji(item) } label: {
                    Text(item)
                        .font(.system(size: 30))
                        .frame(width: 42, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .opacity(0.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .id(id)
        }
    }
}
