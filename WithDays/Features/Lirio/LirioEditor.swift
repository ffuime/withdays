import SwiftUI

/// Making an LRC for the song playing: type or bring in the lyrics, mark each line (or word) as it's sung, then
/// fine-tune the times and save.
struct LirioEditor: View {
    let music: GoMusic
    let song: GoSong
    let artwork: UIImage?

    @State private var draft: LirioDraft
    @State private var step: Step
    @State private var confirmCancel = false
    @State private var chosen: Int?
    @Environment(\.dismiss) private var dismiss

    enum Step {
        case text
        case record
        case adjust
    }

    init(music: GoMusic, song: GoSong, existing: LirioCustom?, artwork: UIImage?) {
        self.music = music
        self.song = song
        self.artwork = artwork
        if let existing {
            _draft = State(initialValue: LirioDraft(custom: existing))
            _step = State(initialValue: .adjust)
        } else {
            let draft = LirioDraft()
            let library = song.libraryLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
            if !library.isEmpty {
                draft.sourceText = library
            } else if let lyrics = music.lyrics.value, lyrics.source != .custom {
                draft.sourceText = lyrics.fullText
            }
            _draft = State(initialValue: draft)
            _step = State(initialValue: .text)
        }
    }

    /// Another song is playing now: marking would time the wrong song.
    private var wrongSong: Bool { music.song?.cacheKey != song.cacheKey }

    var body: some View {
        NavigationStack {
            ZStack {
                LirioBackground(image: artwork, style: .artwork)
                Group {
                    switch step {
                    case .text: textStep
                    case .record: recordStep
                    case .adjust: adjustStep
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .sensoryFeedback(.impact(weight: .light), trigger: draft.marks)
        .alert("編集をやめますか？", isPresented: $confirmCancel) {
            Button("変更を破棄", role: .destructive) { dismiss() }
            Button("編集を続ける", role: .cancel) {}
        } message: {
            Text("付けた時刻は保存されません。")
        }
    }

    private var title: String {
        switch step {
        case .text: "歌詞"
        case .record: "タイミングを記録"
        case .adjust: "微調整"
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            switch step {
            case .text:
                Button("キャンセル") {
                    if draft.hasTimes || draft.hasText { confirmCancel = true } else { dismiss() }
                }
            case .record:
                Button("歌詞", systemImage: "chevron.left") { step = .text }
            case .adjust:
                Button("記録", systemImage: "chevron.left") { step = .record }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            switch step {
            case .text:
                Button("次へ") {
                    draft.build()
                    step = .record
                }
                .disabled(!draft.hasText)
            case .record:
                Button("完了") { step = .adjust }
                    .disabled(draft.lines.isEmpty)
            case .adjust:
                Button("保存") { save() }
                    .buttonStyle(.glass)
                    .disabled(!draft.canSave)
            }
        }
    }

    // MARK: Text

    private var textStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("記録のしかた", selection: $draft.wordMode) {
                    Text("行ごと").tag(false)
                    Text("単語ごと").tag(true)
                }
                .pickerStyle(.segmented)
                TextEditor(text: $draft.sourceText)
                    .font(.system(size: 17))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 320)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if !draft.hasText {
                            Text("歌詞を1行ずつ入力")
                                .foregroundStyle(.white.opacity(0.35))
                                .padding(.horizontal, 15)
                                .padding(.vertical, 18)
                                .allowsHitTesting(false)
                        }
                    }
                sources
                if draft.wordMode {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("区切りを「/」で表示", systemImage: "scissors") { draft.insertSlashes() }
                            .buttonStyle(.glass)
                        Text("「/」がある行はその位置で、ない行は自動で単語に分けます。区切りを直したいときは、「/」を表示してから書き換えてください。")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                if draft.hasTimes {
                    Text("同じ行は付けた時刻のまま残ります。歌詞や区切りを変えた行と、間奏の印は付け直しになります。")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var sources: some View {
        let library = song.libraryLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        let fetched = music.song?.cacheKey == song.cacheKey ? music.lyrics.value : nil
        if !library.isEmpty || (fetched.map { $0.source != .custom && !$0.fullText.isEmpty } ?? false) {
            Menu {
                if !library.isEmpty {
                    Button("ミュージックに入れた歌詞", systemImage: "music.note") { draft.sourceText = library }
                }
                if let fetched, fetched.source != .custom, !fetched.fullText.isEmpty {
                    Button((fetched.source ?? .lrclib).label + "の歌詞", systemImage: "text.quote") { draft.sourceText = fetched.fullText }
                }
            } label: {
                Label("歌詞を読み込む", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.glass)
        }
    }

    // MARK: Record

    private var recordStep: some View {
        VStack(spacing: 0) {
            if wrongSong {
                Label("別の曲が再生されています。記録する曲に戻してください。", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(10)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(draft.lines.enumerated()), id: \.element.id) { index, line in
                            recordRow(line, index: index)
                                .id(line.id)
                                .onTapGesture { chosen = index }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .onChange(of: draft.pointer) { _, pointer in scroll(proxy, to: pointer.line) }
                .onAppear { scroll(proxy, to: draft.pointer.line, animated: false) }
            }
            recordControls
        }
        .alert(chosenTitle, isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } })) {
            if let index = chosen, draft.lines.indices.contains(index) {
                let line = draft.lines[index]
                if !line.interlude {
                    Button("この行から録り直す") { draft.restart(at: index) }
                }
                if let time = line.time {
                    Button("この行の少し前から再生") { playFrom(time - 2) }
                }
                if line.interlude {
                    Button("この間奏の印を削除", role: .destructive) { draft.remove(index) }
                }
            }
            Button("キャンセル", role: .cancel) {}
        }
    }

    private var chosenTitle: String {
        guard let index = chosen, draft.lines.indices.contains(index) else { return "" }
        let line = draft.lines[index]
        return line.interlude ? "間奏" : line.text
    }

    private func scroll(_ proxy: ScrollViewProxy, to index: Int, animated: Bool = true) {
        let target = min(index, draft.lines.count - 1)
        guard draft.lines.indices.contains(target) else { return }
        let id = draft.lines[target].id
        if animated {
            withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(id, anchor: UnitPoint(x: 0, y: 0.35)) }
        } else {
            proxy.scrollTo(id, anchor: UnitPoint(x: 0, y: 0.35))
        }
    }

    private func recordRow(_ line: LirioDraft.Line, index: Int) -> some View {
        let isNext = index == draft.pointer.line
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(line.time.map(GoLyrics.stamp) ?? "--:--.--")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(line.time == nil ? 0.3 : 0.6))
                .frame(width: 64, alignment: .leading)
            if line.interlude {
                Label("間奏", systemImage: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            } else if draft.wordMode {
                wordText(line, isNext: isNext)
            } else {
                Text(line.text)
                    .font(.system(size: isNext ? 21 : 17, weight: isNext ? .bold : .semibold))
                    .foregroundStyle(.white.opacity(isNext ? 1 : (line.isTimed ? 0.75 : 0.4)))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background {
            if isNext {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.12))
            }
        }
        .contentShape(Rectangle())
        .animation(.smooth(duration: 0.25), value: isNext)
    }

    /// Marked words bright, the next one underlined, the rest dim.
    private func wordText(_ line: LirioDraft.Line, isNext: Bool) -> Text {
        line.segments.indices.reduce(Text("")) { text, i in
            let next = isNext && i == draft.pointer.word
            let timed = line.times[i] != nil
            var piece = Text(line.segments[i])
                .foregroundStyle(Color.white.opacity(next ? 1 : (timed ? 0.8 : 0.38)))
            if next { piece = piece.underline(true, color: .white) }
            return text + piece
        }
        .font(.system(size: isNext ? 21 : 17, weight: isNext ? .bold : .semibold))
    }

    private var recordControls: some View {
        VStack(spacing: 12) {
            LirioScrubber(music: music)
            HStack(spacing: 10) {
                smallButton("頭から", "backward.end.fill") { playFrom(0) }
                smallButton("5秒戻る", "gobackward.5") {
                    let time = max(music.clockTime(at: .now) - 5, 0)
                    music.seek(to: time)
                    draft.stepBack(to: time)
                }
                smallButton(music.isPlaying ? "一時停止" : "再生", music.isPlaying ? "pause.fill" : "play.fill") { music.togglePlay() }
            }
            Button {
                draft.mark(music.clockTime(at: .now))
            } label: {
                VStack(spacing: 4) {
                    Text(draft.isFinished ? "最後まで記録しました" : "マーク")
                        .font(.system(size: 22, weight: .bold))
                    if !draft.isFinished {
                        Text(nextPreview)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .opacity(0.75)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 84)
                .contentShape(Rectangle())
            }
            .buttonStyle(LirioPlainButtonStyle())
            .disabled(draft.isFinished || wrongSong)
            HStack(spacing: 10) {
                smallButton("間奏", "ellipsis") { draft.markPause(music.clockTime(at: .now)) }
                    .disabled(!draft.canMarkPause || wrongSong)
                smallButton("取り消し", "arrow.uturn.backward") { draft.undo() }
                    .disabled(!draft.canUndo)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .padding(.top, 8)
    }

    private var nextPreview: String {
        guard draft.lines.indices.contains(draft.pointer.line) else { return "" }
        let line = draft.lines[draft.pointer.line]
        if draft.wordMode, line.segments.indices.contains(draft.pointer.word) {
            return "次：" + line.segments[draft.pointer.word]
        }
        return "次：" + line.text
    }

    private func smallButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(LirioPlainButtonStyle())
    }

    private func playFrom(_ time: Double) {
        music.seek(to: max(time, 0))
        if !music.isPlaying { music.play() }
    }

    // MARK: Adjust

    private var adjustStep: some View {
        let late = draft.outOfOrder
        return VStack(spacing: 0) {
            List {
                if draft.missing > 0 {
                    Label("時刻のない行が \(draft.missing) 行あります。「記録」に戻って付けてください。", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .listRowBackground(Color.clear)
                }
                ForEach(Array(draft.lines.enumerated()), id: \.element.id) { index, line in
                    adjustRow(line, index: index, late: late.contains(line.id))
                        .listRowBackground(Color.white.opacity(0.06))
                        .swipeActions {
                            Button("削除", systemImage: "trash", role: .destructive) { draft.remove(index) }
                        }
                }
            }
            .scrollContentBackground(.hidden)
            .listStyle(.insetGrouped)
            VStack(spacing: 10) {
                LirioScrubber(music: music)
                HStack(spacing: 10) {
                    smallButton("取り消し", "arrow.uturn.backward") { draft.undo() }
                        .disabled(!draft.canUndo)
                    smallButton(music.isPlaying ? "一時停止" : "再生", music.isPlaying ? "pause.fill" : "play.fill") { music.togglePlay() }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
    }

    private func adjustRow(_ line: LirioDraft.Line, index: Int, late: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                if let time = line.time { playFrom(time - 1.5) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(line.time.map(GoLyrics.stamp) ?? "--:--.--")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(late ? 1 : 0.6))
                        if late {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .accessibilityLabel("前の行より早い時刻")
                        }
                    }
                    Text(line.interlude ? "間奏" : line.text)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(line.interlude ? 0.55 : 0.95))
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("この行の少し前から再生します")
            if line.time != nil {
                nudge("minus", "0.1秒早く") { draft.shift(index, by: -0.1) }
                nudge("plus", "0.1秒遅く") { draft.shift(index, by: 0.1) }
            }
        }
    }

    private func nudge(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 34, height: 34)
                .background(Color.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    private func save() {
        let lines = draft.output()
        let lrc = GoLyrics.lrc(lines, words: draft.wordMode, header: [("ti", song.title), ("ar", song.artist), ("al", song.album)])
        LirioStore.save(LirioCustom(
            key: song.cacheKey,
            title: song.title,
            artist: song.artist,
            album: song.album,
            duration: song.duration,
            wordMode: draft.wordMode,
            lrc: lrc,
            sourceText: draft.sourceText,
            updated: .now
        ))
        dismiss()
    }
}

/// The marking screen's buttons: just the label, no fill or border; it dims and dips a little while pressed.
struct LirioPlainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .opacity(isEnabled ? (configuration.isPressed ? 0.45 : 1) : 0.3)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
