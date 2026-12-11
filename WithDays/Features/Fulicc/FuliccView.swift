import SwiftUI

/// Fulicc in QYOBI: getting the keyboard ready (dictionary, adding it, full access), a field to try it in, and its
/// settings. The keyboard reads the settings each time it appears.
struct FuliccView: View {
    @State private var installer = FuliccDictionaryInstaller.shared
    @AppStorage(FK.theme, store: FuliccGroup.defaults) private var theme = 0
    @AppStorage(FK.flickThreshold, store: FuliccGroup.defaults) private var flickThreshold = 22.0
    @AppStorage(FK.keyHeight, store: FuliccGroup.defaults) private var keyHeight = 50.0
    @AppStorage(FK.learning, store: FuliccGroup.defaults) private var learning = true
    @AppStorage(FK.haptics, store: FuliccGroup.defaults) private var haptics = true
    @AppStorage(FK.sound, store: FuliccGroup.defaults) private var sound = false
    @AppStorage(FK.prediction, store: FuliccGroup.defaults) private var prediction = true
    @AppStorage(FK.typoCorrection, store: FuliccGroup.defaults) private var typoCorrection = true
    @AppStorage(FK.trending, store: FuliccGroup.defaults) private var trending = true
    @State private var trendingUpdated: Date?
    @State private var trendingCount = 0
    @State private var trendingBusy = false
    @State private var trendingFailed = false
    @AppStorage(FK.clipboard, store: FuliccGroup.defaults) private var clipboard = true
    @AppStorage(FK.clipLimit, store: FuliccGroup.defaults) private var clipLimit = 50
    @State private var confirmClearClips = false
    @State private var phraseCount = 0
    @State private var trial = ""
    @State private var lastSeen = 0.0
    @State private var fullAccess = false
    @State private var confirmRemove = false
    @State private var confirmReset = false
    @FocusState private var trying: Bool
    @Environment(\.scenePhase) private var scenePhase

    private var added: Bool { lastSeen > 0 }
    private var ready: Bool { installer.info != nil && added && fullAccess }

    var body: some View {
        NavigationStack {
            Form {
                hero
                if !ready { setup }
                trySection
                appearance
                input
                conversion
                tools
                dictionary
                credits
            }
            .navigationTitle("Fulicc")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { WithDaysBackButton() }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear(perform: refresh)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onChange(of: trying) { _, focused in
            if !focused { refresh() }
        }
        .alert("辞書を削除しますか？", isPresented: $confirmRemove) {
            Button("削除", role: .destructive) { installer.remove() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("削除すると、もう一度ダウンロードするまで変換できなくなります。")
        }
        .alert("クリップボードの履歴を消しますか？", isPresented: $confirmClearClips) {
            Button("消す", role: .destructive) { FuliccClipboard.clear() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("固定したものは残ります。")
        }
        .alert("学習をリセットしますか？", isPresented: $confirmReset) {
            Button("リセット", role: .destructive) { FuliccGroup.resetLearning() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("よく使う変換の並びが最初の状態に戻ります。")
        }
    }

    private func refresh() {
        installer.refresh()
        lastSeen = FuliccGroup.defaults.double(forKey: FK.lastSeen)
        fullAccess = FuliccGroup.defaults.bool(forKey: FK.fullAccess)
        trendingUpdated = FuliccTrending.lastUpdate
        trendingCount = FuliccTrending.words().count
        if FuliccTrending.isDue { updateTrending() }
        phraseCount = FuliccPhrases.load().count
        if !FuliccEmojiData.isInstalled {
            Task { try? await FuliccEmojiData.install() }
        }
    }

    private var tools: some View {
        Section {
            NavigationLink {
                FuliccPhrasesEditor()
                    .onDisappear { phraseCount = FuliccPhrases.load().count }
            } label: {
                LabeledContent("定型文", value: "\(phraseCount)件")
            }
            Toggle(isOn: $clipboard) {
                Text("クリップボードの履歴")
                Text("キーボードを出したときに、コピーしていた文字を残します。")
            }
            if clipboard {
                Stepper("残す数：\(clipLimit)件", value: $clipLimit, in: 10...200, step: 10)
            }
            Button("クリップボードの履歴を消す", role: .destructive) { confirmClearClips = true }
        } header: {
            Text("定型文とクリップボード")
        } footer: {
            Text("定型文は候補の欄の左端、クリップボードは左の列のいちばん上から。クリップボードの履歴は左右にスワイプで固定・削除できます。どちらもフルアクセスが必要です。")
        }
    }

    private func updateTrending() {
        guard !trendingBusy else { return }
        trendingBusy = true
        trendingFailed = false
        Task {
            do {
                trendingCount = try await FuliccTrending.update()
                trendingUpdated = FuliccTrending.lastUpdate
            } catch {
                trendingFailed = true
            }
            trendingBusy = false
        }
    }

    private var conversion: some View {
        Section {
            Toggle(isOn: $prediction) {
                Text("確定後の予測")
                Text("確定したあと、続きそうな言葉を候補に出します。")
            }
            Toggle(isOn: $typoCorrection) {
                Text("誤字訂正")
                Text("フリックの方向や濁点のミスを直した候補を、\(Image(systemName: "wand.and.sparkles")) 付きで先頭に出します。")
            }
            Toggle(isOn: $trending) {
                Text("話題の言葉")
                Text("Wikipedia でいま読まれている言葉を、毎日辞書に足します。")
            }
            .onChange(of: trending) { _, on in
                if on { updateTrending() } else {
                    FuliccTrending.remove()
                    trendingUpdated = nil
                    trendingCount = 0
                }
            }
            if trending {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trendingCount > 0 ? "\(trendingCount)語" : "まだありません")
                        if trendingFailed {
                            Text("更新できませんでした").font(.caption).foregroundStyle(.red)
                        } else if let trendingUpdated {
                            Text(trendingUpdated.formatted(.relative(presentation: .named)) + "に更新").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if trendingBusy {
                        ProgressView()
                    } else {
                        Button("今すぐ更新", systemImage: "arrow.clockwise") { updateTrending() }
                            .buttonStyle(.glass)
                    }
                }
            }
        } header: {
            Text("変換")
        } footer: {
            Text("英字入力では英単語の候補も出ます。話題の言葉は、キーボードにフルアクセスがあればキーボードも自分で更新します。")
        }
    }

    private var hero: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: "keyboard")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(LinearGradient(colors: [.indigo, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Fulicc").font(.title3.bold())
                    Text(ready ? "準備ができています" : "フリック入力の日本語キーボード")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Setup

    private var setup: some View {
        Section {
            step(1, title: "辞書をダウンロード", detail: "変換に使う辞書（約10MB、展開後34MB）をこのiPhoneに入れます。", done: installer.info != nil) {
                dictionaryAction
            }
            step(2, title: "キーボードを追加", detail: "設定 › 一般 › キーボード › キーボード › 新しいキーボードを追加 › QYOBI › Fulicc", done: added) {
                EmptyView()
            }
            step(3, title: "フルアクセスを許可", detail: "設定 › 一般 › キーボード › キーボード › Fulicc で「フルアクセスを許可」をオン。辞書の読み込み・学習・触覚に必要です。入力した文字を Fulicc が外へ送ることはありません。", done: added && fullAccess) {
                EmptyView()
            }
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } label: {
                Label("設定アプリを開く", systemImage: "gear")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } header: {
            Text("はじめに")
        } footer: {
            Text("2と3は、Fulicc で一度入力すると完了になります（下の「試し打ち」で確かめられます）。")
        }
    }

    private func step<Action: View>(_ number: Int, title: String, detail: String, done: Bool, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? Color.green : Color.secondary.opacity(0.2))
                if done {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.system(size: 14, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 28, height: 28)
            .animation(.snappy, value: done)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
                action()
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var dictionaryAction: some View {
        switch installer.phase {
        case .downloading(let progress):
            progressRow("ダウンロード中", progress)
        case .unpacking(let progress):
            progressRow("展開中", progress)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message).font(.footnote).foregroundStyle(.red)
                Button("もう一度") { installer.install() }
                    .buttonStyle(.glassProminent)
            }
        case .idle:
            if installer.info == nil || installer.needsUpdate {
                Button(installer.needsUpdate ? "更新する" : "ダウンロード") { installer.install() }
                    .buttonStyle(.glassProminent)
                    .padding(.top, 2)
            }
        }
    }

    private func progressRow(_ title: String, _ value: Double) -> some View {
        HStack(spacing: 10) {
            ProgressView(value: value)
            Text("\(title) \(Int(value * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button {
                installer.cancel()
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("中止")
        }
        .padding(.top, 2)
    }

    // MARK: Try

    private var trySection: some View {
        Section {
            TextField("ここで試し打ち", text: $trial, axis: .vertical)
                .lineLimit(3...8)
                .focused($trying)
        } header: {
            Text("試し打ち")
        } footer: {
            Text("地球儀のキーを長押しして Fulicc に切り替えます。設定を変えたら、キーボードを一度閉じると反映されます。")
        }
    }

    // MARK: Settings

    private var appearance: some View {
        Section("見た目") {
            Picker("テーマ", selection: $theme) {
                ForEach(FuliccTheme.allCases) { theme in
                    Text(theme.label).tag(theme.rawValue)
                }
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("キーの高さ")
                    Spacer()
                    Text("\(Int(keyHeight))pt").foregroundStyle(.secondary).monospacedDigit()
                }
                Slider(value: $keyHeight, in: FK.keyHeightRange, step: 1) {
                    Text("キーの高さ")
                } minimumValueLabel: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").font(.caption)
                } maximumValueLabel: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption)
                }
            }
        }
    }

    private var input: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("フリック感度")
                    Spacer()
                    Text(sensitivityLabel).foregroundStyle(.secondary)
                }
                Slider(value: $flickThreshold, in: FK.flickRange, step: 1) {
                    Text("フリック感度")
                } minimumValueLabel: {
                    Text("敏感").font(.caption)
                } maximumValueLabel: {
                    Text("鈍感").font(.caption)
                }
            }
            Toggle("変換を学習する", isOn: $learning)
            Toggle("触覚フィードバック", isOn: $haptics)
            Toggle("キー音", isOn: $sound)
        } header: {
            Text("入力")
        } footer: {
            Text("フリック感度は、指をどれだけ動かしたらフリックとみなすかです（いまは\(Int(flickThreshold))pt）。触覚とキー音にはフルアクセスが必要です。")
        }
    }

    private var sensitivityLabel: String {
        switch flickThreshold {
        case ..<16: "とても敏感"
        case ..<20: "敏感"
        case ..<26: "ふつう"
        case ..<32: "鈍感"
        default: "とても鈍感"
        }
    }

    private var dictionary: some View {
        Section("辞書と学習") {
            if let info = installer.info {
                LabeledContent("辞書", value: ByteCountFormatter.string(fromByteCount: info.bytes, countStyle: .file))
                LabeledContent("入れた日", value: info.installed.formatted(date: .abbreviated, time: .omitted))
                if ready || installer.needsUpdate || installer.isBusy {
                    dictionaryAction
                }
                Button("辞書を削除", role: .destructive) { confirmRemove = true }
                    .disabled(installer.isBusy)
            } else if ready == false, installer.info == nil {
                Text("「はじめに」から辞書をダウンロードしてください。")
                    .foregroundStyle(.secondary)
            }
            Button("学習をリセット", role: .destructive) { confirmReset = true }
        }
    }

    private var credits: some View {
        Section {
            Text("変換：AzooKeyKanaKanjiConverter（MIT）\n辞書：azooKey_dictionary_storage（Apache License 2.0）\n話題の言葉：Wikipedia（CC BY-SA）、Wikidata\n絵文字：azooKey_emoji_dictionary_storage（Unicode CLDR）")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// 定型文: add, edit, reorder and delete. The keyboard reads the list each time it opens the panel.
struct FuliccPhrasesEditor: View {
    @State private var phrases: [FuliccPhrase] = FuliccPhrases.load()
    @State private var editing: FuliccPhrase?
    @State private var draft = ""
    @State private var adding = false

    var body: some View {
        List {
            Section {
                ForEach(phrases) { phrase in
                    Button {
                        draft = phrase.text
                        editing = phrase
                    } label: {
                        Text(phrase.text)
                            .foregroundStyle(.primary)
                            .lineLimit(3)
                    }
                }
                .onDelete { phrases.remove(atOffsets: $0); save() }
                .onMove { phrases.move(fromOffsets: $0, toOffset: $1); save() }
            } footer: {
                Text("タップで編集、左にスワイプで削除。並べ替えは「編集」から。")
            }
        }
        .navigationTitle("定型文")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Button("追加", systemImage: "plus") {
                    draft = ""
                    adding = true
                }
            }
        }
        .alert("定型文を追加", isPresented: $adding) {
            TextField("文", text: $draft)
            Button("追加") {
                let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                phrases.append(FuliccPhrase(text: text))
                save()
            }
            Button("キャンセル", role: .cancel) {}
        }
        .alert("定型文を編集", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("文", text: $draft)
            Button("保存") {
                let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let editing, !text.isEmpty, let index = phrases.firstIndex(of: editing) else { return }
                phrases[index].text = text
                save()
            }
            Button("キャンセル", role: .cancel) {}
        }
    }

    private func save() {
        FuliccPhrases.save(phrases)
    }
}
