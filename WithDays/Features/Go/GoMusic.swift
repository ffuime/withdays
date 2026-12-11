import MediaPlayer
import SwiftUI

/// The system Music app's player, as Go shows it: what's playing, whether it plays, and whether it shuffles.
/// Kept current from the player's notifications while Go is on screen.
@MainActor
@Observable
final class GoMusic {
    private let player = MPMusicPlayerController.systemMusicPlayer
    private var observers: [NSObjectProtocol] = []
    /// The artwork's size in points, as read from the song.
    private let artworkSize: CGFloat

    init(artworkSize: CGFloat = 288) {
        self.artworkSize = artworkSize
    }

    private(set) var authorized = false
    private(set) var title = ""
    private(set) var artist = ""
    private(set) var album = ""
    /// The song's length in seconds; 0 when unknown.
    private(set) var duration: Double = 0
    /// Seconds added to the position before the lyrics are matched to it (set per song in Lirio).
    private(set) var lyricsOffset: Double = 0
    private(set) var artwork: UIImage?
    private(set) var hasItem = false
    private(set) var isPlaying = false
    private(set) var shuffleOn = false
    /// Changes on each skip, shuffle toggle and long-press shuffle, for a light haptic.
    private(set) var haptic = 0
    /// The song playing, as the lyrics are looked up for it.
    private(set) var song: GoSong?
    private(set) var lyrics: LyricsState = .none
    /// Showing the synced lyrics in place of the title and artist.
    var showsLyrics = false
    private var lyricsTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var anchorTime: Double = 0
    @ObservationIgnored private var anchorDate = Date.distantPast
    /// Until then the position is counted from the seek's target, not read back (the player takes a moment to get there).
    @ObservationIgnored private var holdUntil = Date.distantPast
    /// Changes on each seek, so views can redraw while paused.
    private(set) var seeks = 0

    enum LyricsState: Equatable {
        case none
        case loading
        case unavailable
        case failed
        case loaded(GoLyrics)

        var value: GoLyrics? {
            if case .loaded(let lyrics) = self { return lyrics }
            return nil
        }
    }

    /// Where the player is in the song, in seconds: read from the player each time, not counted by a timer.
    var playbackTime: Double {
        let time = player.currentPlaybackTime
        return time.isFinite ? time : 0
    }

    /// The position at `date`, smooth enough to draw every frame: read from the player twice a second and counted
    /// on from there in between.
    func clockTime(at date: Date) -> Double {
        let since = date.timeIntervalSince(anchorDate)
        if (since > 0.5 || since < 0) && date >= holdUntil {
            anchorTime = playbackTime
            anchorDate = date
            return anchorTime
        }
        return isPlaying ? anchorTime + since * Double(max(player.currentPlaybackRate, 0)) : anchorTime
    }

    /// Reads the position afresh on the next frame (after a seek, play or pause).
    private func resetClock() {
        if Date.now < holdUntil {
            anchorTime = clockTime(at: .now)
            anchorDate = .now
        } else {
            anchorDate = .distantPast
        }
    }

    /// Shown only with access to the library and something to play.
    var visible: Bool { authorized && hasItem }

    func start() {
        authorized = MPMediaLibrary.authorizationStatus() == .authorized
        guard observers.isEmpty else {
            refresh()
            return
        }
        player.beginGeneratingPlaybackNotifications()
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            .MPMusicPlayerControllerNowPlayingItemDidChange,
            .MPMusicPlayerControllerPlaybackStateDidChange,
            // Shuffle can change in the Music app; it has no notification of its own.
            UIApplication.didBecomeActiveNotification,
            LirioStore.didChange,
        ]
        for name in names {
            let object: Any? = name == UIApplication.didBecomeActiveNotification || name == LirioStore.didChange ? nil : player
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                let key = note.object as? String
                let name = note.name
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if name == LirioStore.didChange {
                        self.storeChanged(key)
                    } else {
                        self.refresh()
                    }
                }
            })
        }
        refresh()
    }

    func stop() {
        guard !observers.isEmpty else { return }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        player.endGeneratingPlaybackNotifications()
    }

    func refresh() {
        authorized = MPMediaLibrary.authorizationStatus() == .authorized
        guard authorized, let item = player.nowPlayingItem else {
            hasItem = false
            setSong(nil)
            return
        }
        hasItem = true
        let playing = player.playbackState == .playing
        if playing != isPlaying { resetClock() }
        isPlaying = playing
        shuffleOn = player.shuffleMode != .off
        if let song, song.id == item.persistentID, song.title == (item.title ?? ""), song.artist == (item.artist ?? "") { return }
        title = item.title ?? ""
        artist = item.artist ?? ""
        album = item.albumTitle ?? ""
        duration = item.playbackDuration
        artwork = item.artwork?.image(at: CGSize(width: artworkSize, height: artworkSize))
        resetClock()
        setSong(GoSong(id: item.persistentID, title: title, artist: artist, album: album, duration: duration, libraryLyrics: item.lyrics ?? ""))
    }

    /// An LRC saved or removed, or an offset changed, for the song playing: picks it up without a flash.
    private func storeChanged(_: String?) {
        guard let song else { return }
        lyricsOffset = LirioStore.offset(for: song)
        loadLyrics(quietly: true)
    }

    /// Changes the song's offset by `delta` seconds.
    func nudgeOffset(_ delta: Double) {
        guard let song else { return }
        LirioStore.setOffset(lyricsOffset + delta, for: song)
    }

    func resetOffset() {
        guard let song else { return }
        LirioStore.setOffset(0, for: song)
    }

    /// Looks LRCLIB up again, forgetting what was kept for the song.
    func reloadFromLRCLIB() {
        guard let song else { return }
        LRCLIB.forget(song)
        loadLyrics()
    }

    /// The artwork from Apple's catalog, for songs that don't carry their own (streamed, not in the library).
    private func lookUpArtwork(_ song: GoSong) {
        artworkTask?.cancel()
        let size = artworkSize
        artworkTask = Task { [weak self] in
            let image = await ArtworkLookup.image(for: song, size: size)
            guard !Task.isCancelled, let self, self.song == song, self.artwork == nil, let image else { return }
            self.artwork = image
        }
    }

    /// A new song drops the old one's lyrics at once (they never show over the new song) and looks up its own.
    private func setSong(_ next: GoSong?) {
        guard next != song else { return }
        song = next
        lyricsTask?.cancel()
        artworkTask?.cancel()
        lyrics = .none
        showsLyrics = false
        guard let next else {
            lyricsOffset = 0
            return
        }
        lyricsOffset = LirioStore.offset(for: next)
        loadLyrics()
        if artwork == nil { lookUpArtwork(next) }
    }

    /// Looks the lyrics up again after a failure.
    /// `quietly` keeps what's shown until the new lyrics are in.
    func loadLyrics(quietly: Bool = false) {
        guard let song, !song.title.isEmpty else {
            lyrics = .unavailable
            return
        }
        lyricsTask?.cancel()
        if !quietly { lyrics = .loading }
        lyricsTask = Task { [weak self] in
            let result: LyricsState
            do {
                result = try await LyricsResolver.lyrics(for: song).map(LyricsState.loaded) ?? .unavailable
            } catch {
                result = .failed
            }
            guard !Task.isCancelled, let self, self.song == song else { return }
            self.lyrics = result
        }
    }

    /// Returns whether it plays now.
    @discardableResult
    func togglePlay() -> Bool {
        if player.playbackState == .playing {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
        resetClock()
        return isPlaying
    }

    func toggleShuffle() {
        player.shuffleMode = player.shuffleMode == .off ? .songs : .off
        shuffleOn = player.shuffleMode != .off
        haptic += 1
    }

    /// Shuffle-plays the playlist (the queue) that's playing: shuffle on, the queue dealt again, and on to a song
    /// picked at random, even if it was shuffling already.
    func shuffleQueue() {
        player.shuffleMode = .off
        player.shuffleMode = .songs
        player.skipToNextItem()
        player.play()
        shuffleOn = true
        isPlaying = true
        haptic += 1
    }

    func next() {
        player.skipToNextItem()
        haptic += 1
    }

    func previous() {
        player.skipToPreviousItem()
        haptic += 1
    }

    /// Back to the start of the song, or to the one before when it has only just begun (like the Music app).
    func previousOrRestart() {
        if playbackTime > 3 {
            seek(to: 0)
        } else {
            previous()
        }
    }

    func seek(to time: Double) {
        let limit = duration > 0 ? duration - 0.5 : time
        let target = max(0, min(time, limit))
        anchorTime = target
        anchorDate = .now
        holdUntil = Date.now.addingTimeInterval(1.2)
        seeks += 1
        // The Music app takes a moment to answer; the screen moves first and the player follows on the next turn.
        let player = player
        DispatchQueue.main.async { player.currentPlaybackTime = target }
    }

    func play() {
        player.play()
        isPlaying = true
        resetClock()
    }
}

/// Go's music row, laid over the bottom of the screen: artwork (tap: play / pause), title over artist (scrolling when
/// too long) or the synced lyrics in their place, and the lyrics button. Holding the row shuffles the current queue.
/// Plain, with no box behind it.
struct GoMusicBar: View {
    @Bindable var music: GoMusic
    let width: CGFloat

    /// The play or pause symbol shown for a moment over the artwork after a tap.
    @State private var flash: String?
    @State private var flashTask: Task<Void, Never>?
    @State private var showSheet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let artworkSize: CGFloat = 56
    /// Two lines of lyrics fit here, so switching never changes the row's height.
    private static let textHeight: CGFloat = 44

    private var syncedShown: Bool { music.showsLyrics && (music.lyrics.value?.hasSynced ?? false) }

    var body: some View {
        HStack(spacing: 14) {
            artwork
            ZStack(alignment: .leading) {
                if syncedShown, let lyrics = music.lyrics.value {
                    GoLyricLine(music: music, lyrics: lyrics)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                        .contentShape(Rectangle())
                        .onTapGesture { showSheet = true }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        MarqueeText(text: music.title, font: .system(size: 16, weight: .semibold), color: .primary)
                        MarqueeText(text: music.artist, font: .system(size: 14, weight: .regular), color: .secondary)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: Self.textHeight, maxHeight: Self.textHeight, alignment: .leading)
            .clipped()
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: syncedShown)
            lyricsButton
        }
        // Always this wide, however long the title: what doesn't fit fades and scrolls.
        .frame(width: width)
        .contentShape(Rectangle())
        // The row's own gestures only: a sideways swipe skips, holding shuffles the queue.
        .simultaneousGesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 40, abs(dx) > abs(value.translation.height) * 1.5 else { return }
                if dx < 0 { music.next() } else { music.previous() }
            }
        )
        .onLongPressGesture(minimumDuration: 0.5) { music.shuffleQueue() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "シャッフル再生") { music.shuffleQueue() }
        .sheet(isPresented: $showSheet) {
            GoLyricsSheet(music: music)
        }
    }

    /// Lyrics: off while they're looked up or when there are none; retries after a failure. With synced lyrics it
    /// switches the row; with only the plain text it opens the full lyrics.
    private var lyricsButton: some View {
        Button {
            switch music.lyrics {
            case .failed:
                music.loadLyrics()
            case .loaded(let lyrics):
                if lyrics.hasSynced {
                    music.showsLyrics.toggle()
                } else {
                    showSheet = true
                }
            default:
                break
            }
        } label: {
            ZStack {
                switch music.lyrics {
                case .loading:
                    ProgressView()
                        .controlSize(.small)
                case .failed:
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.secondary)
                default:
                    Image(systemName: music.showsLyrics && syncedShown ? "quote.bubble.fill" : "quote.bubble")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(music.lyrics.value == nil ? Color(uiColor: .systemGray3) : (syncedShown ? GoView.goBlue : Color.primary))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!(music.lyrics.value != nil || music.lyrics == .failed))
        .accessibilityLabel(music.lyrics == .failed ? "歌詞をもう一度読み込む" : "歌詞")
        .accessibilityValue(music.lyrics == .loading ? "読み込み中" : (music.lyrics.value == nil ? "歌詞なし" : ""))
    }

    private var artwork: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Group {
            if let image = music.artwork {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color(uiColor: .secondarySystemFill)
                    Image(systemName: "music.note")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: Self.artworkSize, height: Self.artworkSize)
        .clipShape(shape)
        .overlay {
            if let flash {
                ZStack {
                    shape.fill(Color.black.opacity(0.35))
                    Image(systemName: flash)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .transition(.opacity)
            }
        }
        .contentShape(shape)
        .onTapGesture {
            let playing = music.togglePlay()
            showFlash(playing ? "play.fill" : "pause.fill")
        }
        .accessibilityElement()
        .accessibilityLabel(music.isPlaying ? "一時停止" : "再生")
        .accessibilityAddTraits(.isButton)
    }

    private func showFlash(_ symbol: String) {
        flashTask?.cancel()
        withAnimation(.easeOut(duration: 0.12)) { flash = symbol }
        flashTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { flash = nil }
        }
    }
}

/// The line being sung, read from the player's position several times a second: right after a seek, still while
/// paused. At most two lines; longer ones shrink to fit.
struct GoLyricLine: View {
    let music: GoMusic
    let lyrics: GoLyrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let index = lyrics.lineIndex(at: music.playbackTime + 0.15 + music.lyricsOffset)
            let text = index.map { lyrics.synced[$0].text } ?? ""
            Text(text.isEmpty ? "♪" : text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.55)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .id(index ?? -1)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)
                ))
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: index)
        }
        .accessibilityLabel("歌詞")
    }
}

/// The whole lyrics, for songs without synced ones (or from the synced line): artwork, title and artist on top.
struct GoLyricsSheet: View {
    let music: GoMusic
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        Group {
                            if let image = music.artwork {
                                Image(uiImage: image).resizable().scaledToFill()
                            } else {
                                Color(uiColor: .secondarySystemFill)
                            }
                        }
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(music.title)
                                .font(.headline)
                            Text(music.artist)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let lyrics = music.lyrics.value {
                        Text(lyrics.fullText)
                            .font(.body)
                            .lineSpacing(6)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("歌詞：" + (music.lyrics.value?.source ?? .lrclib).label)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(20)
            }
            .navigationTitle("歌詞")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloseToolbarButton { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// One line of text that, only when it doesn't fit, scrolls sideways like Apple Music: a pause, a slow scroll, and
/// soft fades at both edges. When it fits it stays still.
struct MarqueeText: View {
    let text: String
    let font: Font
    let color: Color

    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var started = Date.now

    private static let gap: CGFloat = 32
    private static let speed: CGFloat = 30
    private static let pause: Double = 2
    private static let fade: CGFloat = 14

    var body: some View {
        let overflows = textWidth > boxWidth + 0.5 && boxWidth > 0
        // The line's height and the box's width: the width offered, never the text's (a long title doesn't widen it).
        Text(text)
            .font(font)
            .lineLimit(1)
            .hidden()
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
            .overlay(alignment: .leading) {
                if overflows {
                    TimelineView(.animation) { context in
                        let x = offset(at: context.date)
                        HStack(spacing: Self.gap) {
                            label
                            label
                        }
                        .offset(x: -x)
                        .frame(width: boxWidth, alignment: .leading)
                        // The right edge always fades; the left only once it has scrolled (still at the start,
                        // the first letters stay clear), coming in over the first few points.
                        .mask { edgeFade(leading: min(Self.fade, x)) }
                    }
                } else {
                    label
                }
            }
            .clipped()
            .background {
                // The text's own width, measured apart from the box.
                label
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .onChange(of: text) { _, _ in started = .now }
            .accessibilityElement()
            .accessibilityLabel(text)
    }

    private func edgeFade(leading: CGFloat) -> some View {
        let width = max(boxWidth, 1)
        return LinearGradient(
            stops: [
                .init(color: leading > 0.5 ? .clear : .black, location: 0),
                .init(color: .black, location: max(leading, 0.5) / width),
                .init(color: .black, location: 1 - Self.fade / width),
                .init(color: .clear, location: 1),
            ],
            startPoint: .leading, endPoint: .trailing
        )
    }

    private var label: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
    }

    /// Still for the pause, then one full lap at a steady speed, over and over.
    private func offset(at date: Date) -> CGFloat {
        let lap = textWidth + Self.gap
        let scroll = Double(lap / Self.speed)
        let elapsed = date.timeIntervalSince(started).truncatingRemainder(dividingBy: Self.pause + scroll)
        guard elapsed > Self.pause else { return 0 }
        return CGFloat(elapsed - Self.pause) * Self.speed
    }
}
