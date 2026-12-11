import MediaPlayer
import SwiftUI

extension LirioCustom: Identifiable {
    var id: String { key }
}

/// Lirio: the lyrics of what the Music app is playing, moving with the song over its artwork. The song's details
/// at the top and the controls at the bottom each fold away by hand.
struct LirioView: View {
    @State private var music = GoMusic(artworkSize: 600)
    @AppStorage("lirioBackground") private var backgroundStyle = LirioBackground.Style.artwork.rawValue
    /// Kept in @State (saved on change): a change to @AppStorage doesn't carry the fold's animation.
    @State private var headerOpen = UserDefaults.standard.object(forKey: "lirioHeaderOpen") as? Bool ?? true
    @State private var controlsOpen = UserDefaults.standard.object(forKey: "lirioControlsOpen") as? Bool ?? true
    @State private var access = MPMediaLibrary.authorizationStatus()
    @State private var custom: LirioCustom?
    @State private var exportURL: URL?
    @State private var editing = false
    @State private var publishing: LirioCustom?
    @State private var confirmDelete = false
    /// How far the song's details are pulled sideways (a swipe skips to the song before or after).
    @State private var headerShift: CGFloat = 0
    @State private var skipTask: Task<Void, Never>?
    /// Which way a drag on the song's details is going: sideways skips songs, up folds them away.
    @State private var headerAxis: Axis?
    /// The heights of the song's details and of the controls, which the lyrics keep clear of.
    @State private var topInset: CGFloat = 0
    @State private var bottomInset: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var style: LirioBackground.Style { LirioBackground.Style(rawValue: backgroundStyle) ?? .artwork }
    private var fold: Animation { Self.foldAnimation(reduceMotion) }
    private var insets: EdgeInsets {
        EdgeInsets(top: showsSong ? topInset : 0, leading: 0, bottom: showsSong ? bottomInset : 0, trailing: 0)
    }

    static func foldAnimation(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.38)
    }
    private var songKey: String { music.song?.cacheKey ?? "" }
    private var showsSong: Bool { access == .authorized && music.hasItem }

    var body: some View {
        ZStack {
            LirioBackground(image: showsSong ? music.artwork : nil, style: style)
            VStack(spacing: 0) {
                if !showsSong {
                    topBar
                }
                ZStack {
                    lyricsArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if showsSong {
                        panels
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .sensoryFeedback(.selection, trigger: music.haptic)
        .onAppear(perform: appear)
        .onDisappear {
            music.stop()
            AppSettings.applyAutoSleep(UserDefaults.standard.object(forKey: AppSettings.autoSleepKey) as? Bool ?? true)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                access = MPMediaLibrary.authorizationStatus()
                music.start()
                UIApplication.shared.isIdleTimerDisabled = true
            }
        }
        .onChange(of: music.song) { _, _ in refreshCustom() }
        .onChange(of: headerOpen) { _, open in
            UserDefaults.standard.set(open, forKey: "lirioHeaderOpen")
            if !open { topInset = 0 }
        }
        .onChange(of: controlsOpen) { _, open in
            UserDefaults.standard.set(open, forKey: "lirioControlsOpen")
            if !open { bottomInset = 0 }
        }
        .onReceive(NotificationCenter.default.publisher(for: LirioStore.didChange)) { _ in refreshCustom() }
        .fullScreenCover(isPresented: $editing) {
            if let song = music.song {
                LirioEditor(music: music, song: song, existing: custom, artwork: music.artwork)
            }
        }
        .sheet(item: $publishing) { custom in
            LirioPublishSheet(custom: custom)
        }
        .alert("この曲の自作のLRCを削除しますか？", isPresented: $confirmDelete) {
            Button("削除", role: .destructive) {
                if let custom { LirioStore.remove(custom) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("削除すると LRCLIB などの歌詞に戻ります。")
        }
    }

    private func appear() {
        UIApplication.shared.isIdleTimerDisabled = true
        access = MPMediaLibrary.authorizationStatus()
        if access == .notDetermined {
            MPMediaLibrary.requestAuthorization { status in
                Task { @MainActor in
                    access = status
                    music.start()
                }
            }
        }
        music.start()
        refreshCustom()
    }

    private func refreshCustom() {
        custom = music.song.flatMap(LirioStore.custom(for:))
        guard let custom else {
            exportURL = nil
            return
        }
        let name = (custom.title.isEmpty ? "lyrics" : custom.title)
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".lrc")
        try? custom.lrc.write(to: url, atomically: true, encoding: .utf8)
        exportURL = url
    }

    // MARK: Top

    /// The song's details over the top of the lyrics and the controls over the bottom. A quick swipe folds each away
    /// (up for the details, down for the controls) and brings it back from the same edge; the lyrics stay where they are.
    private var panels: some View {
        VStack(spacing: 0) {
            if headerOpen {
                VStack(spacing: 0) {
                    topBar
                    header
                }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if headerOpen { topInset = $0 } }
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                swipeZone(label: "曲の情報を表示", opensDown: true) { withAnimation(fold) { headerOpen = true } }
            }
            Spacer(minLength: 0)
            if controlsOpen {
                controls
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if controlsOpen { bottomInset = $0 } }
                    .simultaneousGesture(swipe { down in
                        if down { withAnimation(fold) { controlsOpen = false } }
                    })
                    .accessibilityAction(named: "操作パネルを隠す") { withAnimation(fold) { controlsOpen = false } }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                swipeZone(label: "操作パネルを表示", opensDown: false) { withAnimation(fold) { controlsOpen = true } }
            }
        }
    }

    /// A strip along a folded panel's edge that brings it back with a swipe.
    private func swipeZone(label: String, opensDown: Bool, open: @escaping () -> Void) -> some View {
        Color.clear
            .frame(height: 64)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(swipe { down in if down == opensDown { open() } })
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
    }

    /// A quick up or down swipe; true when it went down.
    private func swipe(_ action: @escaping (Bool) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onEnded { value in
                let dy = value.translation.height
                guard abs(dy) > abs(value.translation.width) else { return }
                let flung = value.predictedEndTranslation.height
                if dy > 24 || flung > 90 {
                    action(true)
                } else if dy < -24 || flung < -90 {
                    action(false)
                }
            }
    }

    private var topBar: some View {
        HStack {
            WithDaysBackButton()
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
            Spacer()
            if showsSong {
                menu
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .gesture(swipe { down in
            guard showsSong, down != headerOpen else { return }
            withAnimation(fold) { headerOpen = down }
        })
    }

    private var header: some View {
        ZStack {
            details
                .id(songKey)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.45), value: songKey)
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .offset(x: headerShift)
        .opacity(1 - min(Double(abs(headerShift)) / 360, 0.7))
        .contentShape(Rectangle())
        .gesture(headerSwipe)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "次の曲") { music.next() }
        .accessibilityAction(named: "前の曲") { music.previous() }
        .accessibilityAction(named: "曲の情報を隠す") { withAnimation(fold) { headerOpen = false } }
    }

    private var details: some View {
        HStack(spacing: 14) {
            Group {
                if let image = music.artwork {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.white.opacity(0.12)
                        Image(systemName: "music.note")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(text: music.title, font: .system(size: 16, weight: .semibold), color: .white)
                MarqueeText(text: music.artist, font: .system(size: 14, weight: .regular), color: .white.opacity(0.65))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Like Apple Music: the details follow the finger sideways; let go far enough (or fast enough) and they slide out,
    /// the song changes, and the new one's details slide in from the other side. A swipe up folds them away.
    private var headerSwipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                if headerAxis == nil {
                    headerAxis = abs(value.translation.width) > abs(value.translation.height) ? .horizontal : .vertical
                }
                guard skipTask == nil, headerAxis == .horizontal else { return }
                headerShift = value.translation.width
            }
            .onEnded { value in
                let axis = headerAxis
                headerAxis = nil
                if axis == .vertical {
                    if value.translation.height < -24 || value.predictedEndTranslation.height < -90 {
                        withAnimation(fold) { headerOpen = false }
                    }
                    return
                }
                guard skipTask == nil else { return }
                let dx = value.translation.width
                let flung = value.predictedEndTranslation.width
                if dx < -70 || flung < -220 {
                    skip(forward: true)
                } else if dx > 70 || flung > 220 {
                    skip(forward: false)
                } else {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { headerShift = 0 }
                }
            }
    }

    private func skip(forward: Bool) {
        let width: CGFloat = 440
        withAnimation(.easeIn(duration: 0.16)) { headerShift = forward ? -width : width }
        skipTask = Task {
            try? await Task.sleep(for: .milliseconds(170))
            if forward { music.next() } else { music.previous() }
            var jump = Transaction()
            jump.disablesAnimations = true
            withTransaction(jump) { headerShift = forward ? width : -width }
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { headerShift = 0 }
            skipTask = nil
        }
    }

    private var menu: some View {
        Menu {
            Section("背景") {
                Picker("背景", selection: $backgroundStyle) {
                    ForEach(LirioBackground.Style.allCases) { style in
                        Text(style.label).tag(style.rawValue)
                    }
                }
                .pickerStyle(.inline)
            }
            if music.lyrics.value?.hasSynced == true {
                Section("タイミング：\(offsetLabel)") {
                    Button("歌詞を早く（0.1秒）", systemImage: "backward") { music.nudgeOffset(0.1) }
                        .menuActionDismissBehavior(.disabled)
                    Button("歌詞を遅く（0.1秒）", systemImage: "forward") { music.nudgeOffset(-0.1) }
                        .menuActionDismissBehavior(.disabled)
                    if music.lyricsOffset != 0 {
                        Button("元に戻す", systemImage: "arrow.uturn.backward") { music.resetOffset() }
                    }
                }
            }
            Section {
                Button(custom == nil ? "LRCを作る" : "LRCを編集", systemImage: "waveform.badge.plus") { editing = true }
                if let custom {
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("LRCを書き出す", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button("LRCLIBに投稿", systemImage: "paperplane") { publishing = custom }
                    Button("自作のLRCを削除", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
                Button("LRCLIBから読み込み直す", systemImage: "arrow.clockwise") { music.reloadFromLRCLIB() }
            }
            if let source = music.lyrics.value?.source {
                Section("歌詞：\(source.label)") {}
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .accessibilityLabel("その他")
    }

    private var offsetLabel: String {
        let value = music.lyricsOffset
        if value == 0 { return "そのまま" }
        return String(format: "%@%.1f秒", value > 0 ? "+" : "−", abs(value))
    }

    // MARK: Lyrics

    /// Changes with the song and with what's shown for it, so each change cross-fades.
    private var lyricsKey: String {
        let state: String
        switch music.lyrics {
        case .none, .loading: state = "loading"
        case .failed: state = "failed"
        case .unavailable: state = "none"
        case .loaded(let lyrics): state = "\(lyrics.source?.rawValue ?? "")-\(lyrics.synced.count)-\(lyrics.plain.count)"
        }
        return "\(access.rawValue)-\(music.hasItem)-\(songKey)-\(state)"
    }

    private var lyricsArea: some View {
        ZStack {
            lyricsContent
                .id(lyricsKey)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.5), value: lyricsKey)
    }

    @ViewBuilder
    private var lyricsContent: some View {
        if access != .authorized {
            notice(
                symbol: "music.note.list",
                title: "ミュージックへのアクセスが必要です",
                text: "再生中の曲を読み取るために、「メディアとApple Music」へのアクセスを許可してください。",
                button: access == .notDetermined ? "許可する" : "設定を開く"
            ) {
                if access == .notDetermined {
                    MPMediaLibrary.requestAuthorization { status in
                        Task { @MainActor in
                            access = status
                            music.start()
                        }
                    }
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        } else if !music.hasItem {
            notice(symbol: "music.note", title: "再生中の曲がありません", text: "ミュージックで曲を再生すると、ここに歌詞が表示されます。")
        } else {
            switch music.lyrics {
            case .loading, .none:
                ProgressView()
                    .tint(.white)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(insets)
            case .failed:
                notice(symbol: "wifi.exclamationmark", title: "歌詞を読み込めませんでした", text: "インターネットに接続して、もう一度お試しください。", button: "もう一度") {
                    music.loadLyrics()
                }
            case .unavailable:
                notice(symbol: "text.bubble", title: "歌詞が見つかりません", text: "この曲の歌詞は LRCLIB にありませんでした。自分で歌詞を入れて、曲に合わせて LRC を作れます。", button: "LRCを作る") {
                    editing = true
                }
            case .loaded(let lyrics):
                if lyrics.hasSynced {
                    LirioSyncedLyrics(entries: LirioEntry.make(lyrics, duration: music.duration), music: music, insets: insets)
                } else {
                    LirioPlainLyrics(text: lyrics.fullText, insets: insets)
                }
            }
        }
    }

    private func notice(symbol: String, title: String, text: String, button: String? = nil, action: @escaping () -> Void = {}) -> some View {
        noticeBody(symbol: symbol, title: title, text: text, button: button, action: action)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(insets)
            .animation(fold, value: insets)
    }

    private func noticeBody(symbol: String, title: String, text: String, button: String?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(.white.opacity(0.6))
            Text(title)
                .font(.title3.bold())
                .foregroundStyle(.white)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
            if let button {
                Button(button, action: action)
                    .buttonStyle(.glass)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 36)
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 14) {
            LirioScrubber(music: music)
            HStack {
                Spacer()
                controlButton("backward.fill", size: 24, label: "前へ") { music.previousOrRestart() }
                Spacer()
                controlButton(music.isPlaying ? "pause.fill" : "play.fill", size: 34, label: music.isPlaying ? "一時停止" : "再生") {
                    music.togglePlay()
                }
                .contentTransition(.symbolEffect(.replace))
                Spacer()
                controlButton("forward.fill", size: 24, label: "次へ") { music.next() }
                Spacer()
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 10)
    }

    private func controlButton(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The seek bar, like Apple Music's: a rounded bar with the time gone and left. Touched, it grows taller and a little
/// wider and the times brighten; drag along it and it seeks where it's let go. A drag that goes up or down is left to
/// the panel (it folds), so the bar doesn't move.
struct LirioScrubber: View {
    let music: GoMusic
    @State private var scrubbing: Double?
    @State private var touching = false
    @State private var axis: Axis?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let length = music.duration
            let time = scrubbing.map { $0 * length } ?? min(music.clockTime(at: context.date), length)
            let fraction = length > 0 ? min(max(time / length, 0), 1) : 0
            VStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(touching ? 0.3 : 0.22))
                        Capsule().fill(Color.white.opacity(touching ? 1 : 0.7))
                            .frame(width: geo.size.width * fraction)
                    }
                    .clipShape(Capsule())
                    .frame(height: touching ? 14 : 7)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(drag(width: geo.size.width, length: length))
                }
                .frame(height: 26)
                HStack {
                    Text(Self.format(time))
                    Spacer()
                    Text("-" + Self.format(max(length - time, 0)))
                }
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(touching ? 0.95 : 0.5))
            }
            .padding(.horizontal, touching ? -8 : 0)
        }
        .animation(.smooth(duration: 0.22), value: touching)
        .accessibilityElement()
        .accessibilityLabel("再生位置")
        .accessibilityValue(Self.format(music.playbackTime))
        .accessibilityAdjustableAction { direction in
            let step: Double = direction == .increment ? 10 : -10
            music.seek(to: music.playbackTime + step)
        }
    }

    private func drag(width: CGFloat, length: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if axis == nil {
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    if dy > 8, dy > dx {
                        axis = .vertical
                        touching = false
                        scrubbing = nil
                        return
                    }
                    if dx > 4 { axis = .horizontal }
                }
                guard axis != .vertical else { return }
                touching = true
                if axis == .horizontal {
                    scrubbing = min(max(value.location.x / max(width, 1), 0), 1)
                }
            }
            .onEnded { value in
                let vertical = axis == .vertical
                axis = nil
                touching = false
                scrubbing = nil
                guard !vertical else { return }
                let target = min(max(value.location.x / max(width, 1), 0), 1)
                music.seek(to: target * length)
            }
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
