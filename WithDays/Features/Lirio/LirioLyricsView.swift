import SwiftUI

/// One row of the synced lyrics: a sung line, or a pause (the breathing dots) where nothing is sung for a while.
struct LirioEntry: Identifiable, Equatable {
    let id: Int
    let time: Double
    let end: Double
    let text: String
    let words: [GoLyrics.Word]?

    var isInterlude: Bool { text.isEmpty }

    /// The rows for the lyrics: a pause before the first line when it comes late, at the song's empty lines, and in
    /// long gaps after a line that says where it ends.
    static func make(_ lyrics: GoLyrics, duration: Double) -> [LirioEntry] {
        let lines = lyrics.synced
        var rows: [(Double, Double, String, [GoLyrics.Word]?)] = []
        if let first = lines.first, first.time > 4 {
            rows.append((0, first.time, "", nil))
        }
        for (i, line) in lines.enumerated() {
            let next = i + 1 < lines.count ? lines[i + 1].time : (duration > line.time ? duration : line.time + 6)
            if line.text.isEmpty {
                if next - line.time >= 2.5 { rows.append((line.time, next, "", nil)) }
                continue
            }
            let end = min(line.end ?? next, next)
            rows.append((line.time, max(end, line.time + 0.1), line.text, line.words))
            if line.end != nil, next - end >= 6 {
                rows.append((end, next, "", nil))
            }
        }
        return rows.enumerated().map { LirioEntry(id: $0.offset, time: $0.element.0, end: $0.element.1, text: $0.element.2, words: $0.element.3) }
    }
}

/// What the synced lyrics keep between frames without redrawing anything: where each row is in the content, the last
/// place the scroll was sent to, and the wave that carries the rows to a new line.
private final class LirioFollow {
    var tops: [Int: CGFloat] = [:]
    var followed: CGFloat = -1_000_000
    var line = Int.min
    var placed = false
    /// How far each row was drawn from its place when the wave started; each closes the gap a little later than the
    /// row above it.
    var from: [CGFloat] = []
    var start = Date.distantPast

    /// Critically damped: quick, with no bounce. 0 at the start, about 1 after `4.6 / rate` seconds.
    static func settle(_ seconds: Double, rate: Double) -> Double {
        guard seconds > 0 else { return 0 }
        let x = rate * seconds
        return 1 - (1 + x) * exp(-x)
    }

    func shift(_ row: Int, line: Int, at date: Date, reduceMotion: Bool) -> CGFloat {
        guard row < from.count else { return 0 }
        let delay = reduceMotion ? 0 : Double(min(max(row - line + 1, 0), 8)) * 0.045
        let p = Self.settle(date.timeIntervalSince(start) - delay, rate: reduceMotion ? 14 : 9)
        return from[row] * CGFloat(1 - p)
    }
}

/// The synced lyrics, Apple Music style, in a real scroll view: the line being sung large and bright at a fixed place
/// near the top (the same whether the panels are open or not), the others dimmed and blurred. Moving on to the next
/// line, the rows rise in a wave, each a moment after the one above; a jump further away (a tap on a distant line, a
/// seek) scrolls there smoothly. Word-synced lines light up word by word; pauses show breathing dots only while they last.
/// Tap a line to play from it; scroll to look around (it comes back after a moment).
struct LirioSyncedLyrics: View {
    let entries: [LirioEntry]
    let music: GoMusic
    var insets = EdgeInsets()

    @State private var position = ScrollPosition(edge: .top)
    @State private var current = -1
    @State private var manual = false
    @State private var returnTask: Task<Void, Never>?
    @State private var follow = LirioFollow()
    /// True while a wave is moving the rows, so each is redrawn every frame.
    @State private var waving = false
    @State private var waveTask: Task<Void, Never>?
    /// The row just tapped: it dips and springs back with a soft highlight behind it, like Apple Music.
    @State private var pressed: Int?
    @State private var pressTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let spacing: CGFloat = 32
    /// Where the line being sung sits, from the top of the lyrics area.
    static let anchor: CGFloat = 228
    private static let space = "lirioRows"

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: Self.spacing) {
                    ForEach(entries) { entry in
                        row(entry)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, Self.anchor)
                .padding(.bottom, geo.size.height)
                .coordinateSpace(.named(Self.space))
            }
            .scrollPosition($position)
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .interacting, .tracking:
                    returnTask?.cancel()
                    if !manual { manual = true }
                case .idle:
                    if manual { comeBack(after: 3.5) }
                default:
                    break
                }
            }
        }
        .mask {
            LirioEdgeFade(top: insets.top, bottom: insets.bottom)
                .animation(LirioView.foldAnimation(reduceMotion), value: insets)
        }
        .task(id: entries.count) { await run() }
        .onDisappear {
            returnTask?.cancel()
            pressTask?.cancel()
            waveTask?.cancel()
        }
    }

    private func row(_ entry: LirioEntry) -> some View {
        let distance = current < 0 ? entry.id + 1 : entry.id - current
        let line = max(current, 0)
        return TimelineView(.animation(minimumInterval: music.isPlaying || waving ? nil : 0.25, paused: distance != 0 && !waving)) { context in
            LirioLineView(
                entry: entry,
                distance: distance,
                time: distance == 0 ? music.clockTime(at: context.date) + music.lyricsOffset : 0,
                sharp: manual || reduceMotion
            )
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(pressed == entry.id ? 0.12 : 0))
                    .padding(.horizontal, -14)
                    .padding(.vertical, -8)
            }
            .scaleEffect(pressed == entry.id ? 0.95 : 1, anchor: .leading)
            .contentShape(Rectangle())
            .onTapGesture { tap(entry) }
            .offset(y: waving ? follow.shift(entry.id, line: line, at: context.date, reduceMotion: reduceMotion) : 0)
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { follow.tops[entry.id] = $0 }
    }

    /// Watches the song's time: lights the line being sung and keeps the scroll on it.
    private func run() async {
        follow.placed = false
        follow.followed = -1_000_000
        while !Task.isCancelled {
            let time = music.clockTime(at: .now) + music.lyricsOffset
            let line = index(at: time)
            if line != current { current = line }
            if !manual, let top = follow.tops[max(line, 0)] {
                let target = max(top - Self.anchor, 0)
                if abs(target - follow.followed) > 0.5 {
                    let near = follow.placed && follow.followed > -1_000 && abs(max(line, 0) - follow.line) <= 2
                    if near {
                        wave(to: target, line: max(line, 0))
                    } else if follow.placed {
                        endWave()
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.62, dampingFraction: 0.92)) {
                            position.scrollTo(y: target)
                        }
                    } else {
                        position.scrollTo(y: target)
                        follow.placed = true
                    }
                    follow.followed = target
                    follow.line = max(line, 0)
                }
            }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    /// The original line change: the scroll jumps to the new line at once, and each row is drawn where it was and
    /// glides up to its place, the rows below the line a moment later each, like a wave.
    private func wave(to target: CGFloat, line: Int) {
        let now = Date()
        let delta = target - follow.followed
        let rows = entries.indices.map { (waving ? follow.shift($0, line: line, at: now, reduceMotion: reduceMotion) : 0) + delta }
        follow.from = rows
        follow.start = now
        var jump = Transaction()
        jump.disablesAnimations = true
        withTransaction(jump) {
            position.scrollTo(y: target)
            waving = true
        }
        waveTask?.cancel()
        waveTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            endWave()
        }
    }

    private func endWave() {
        waveTask?.cancel()
        follow.from = []
        if waving { waving = false }
    }

    private func index(at time: Double) -> Int {
        var low = 0
        var high = entries.count - 1
        var found = -1
        while low <= high {
            let mid = (low + high) / 2
            if entries[mid].time <= time {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }

    private func tap(_ entry: LirioEntry) {
        guard !entry.isInterlude else { return }
        pressTask?.cancel()
        withAnimation(.easeOut(duration: 0.09)) { pressed = entry.id }
        music.seek(to: entry.time - music.lyricsOffset + 0.01)
        if !music.isPlaying { music.play() }
        comeBack(after: 0)
        pressTask = Task {
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.55)) { pressed = nil }
        }
    }

    private func comeBack(after seconds: Double) {
        returnTask?.cancel()
        returnTask = Task {
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled else { return }
            follow.followed = -1_000_000
            withAnimation(.smooth(duration: 0.4)) { manual = false }
        }
    }
}

/// Soft edges over the lyrics: hidden under the open panels, fading in just past them.
struct LirioEdgeFade: View {
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: top)
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 28)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 56)
            Color.clear.frame(height: bottom)
        }
    }
}

/// A row: bright when sung, dim and blurred by how far it is from the line being sung (sharp while the user looks
/// around). A word-synced line lights each word as it's sung. A pause is only a little extra space, with breathing dots
/// while it lasts.
struct LirioLineView: View {
    let entry: LirioEntry
    let distance: Int
    let time: Double
    let sharp: Bool

    private var isCurrent: Bool { distance == 0 }
    private static let dim = 0.32
    static let font = Font.system(size: 36, weight: .heavy)

    private var blur: Double {
        if sharp || isCurrent { return 0 }
        return min(0.6 + Double(abs(distance)) * 0.8, 4)
    }

    var body: some View {
        Group {
            if entry.isInterlude {
                LirioDots(entry: entry, active: isCurrent, time: time)
            } else {
                lyric
                    .scaleEffect(isCurrent ? 1 : 0.965, anchor: .leading)
                    .blur(radius: blur)
                    .animation(.smooth(duration: 0.45), value: isCurrent)
                    .animation(.smooth(duration: 0.45), value: blur)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement()
        .accessibilityLabel(entry.isInterlude ? "間奏" : entry.text)
        .accessibilityAddTraits(.isButton)
        .accessibilityHidden(entry.isInterlude && !isCurrent)
    }

    @ViewBuilder
    private var lyric: some View {
        if isCurrent, let words = entry.words, !words.isEmpty {
            words.indices.reduce(Text("")) { text, i in
                let start = words[i].time
                let end = i + 1 < words.count ? words[i + 1].time : entry.end
                let progress = min(max((time - start) / max(end - start, 0.08), 0), 1)
                return text + Text(words[i].text).foregroundStyle(Color.white.opacity(Self.dim + (1 - Self.dim) * progress))
            }
            .font(Self.font)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(entry.text)
                .font(Self.font)
                .lineSpacing(3)
                .foregroundStyle(Color.white.opacity(isCurrent ? 1 : Self.dim))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A pause: no height at all (just the gap around it) until it's reached; then three dots that grow in, light one by
/// one and breathe. Just before the singing resumes they swell once and shrink away.
struct LirioDots: View {
    let entry: LirioEntry
    let active: Bool
    let time: Double

    var body: some View {
        let length = max(entry.end - entry.time, 0.1)
        let progress = active ? min(max((time - entry.time) / length, 0), 1) : 0
        let exit = min(0.75, length * 0.4)
        let leaving = active ? min(max(1 - (entry.end - time) / exit, 0), 1) : 0
        let swell = 0.4
        let scale: Double = {
            if leaving <= 0 { return 1 + 0.08 * sin(time * 2 * .pi / 2.4) }
            if leaving < swell { return 1 + 0.3 * sin(leaving / swell * .pi / 2) }
            let t = (leaving - swell) / (1 - swell)
            return 1.3 * (1 - t * t)
        }()
        let fade = leaving < swell ? 1 : 1 - (leaving - swell) / (1 - swell)
        HStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { k in
                Circle()
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .opacity(0.3 + 0.7 * min(max(progress * 3 - Double(k), 0), 1))
            }
        }
        .scaleEffect(active ? scale : 0.2, anchor: .leading)
        .opacity(active ? fade : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: active ? 40 : 0)
        .clipped()
        .animation(active ? .spring(response: 0.5, dampingFraction: 0.9) : .smooth(duration: 0.28), value: active)
    }
}

/// Lyrics without times: the whole text to scroll through, its last lines able to come up clear of the fade.
struct LirioPlainLyrics: View {
    let text: String
    var insets = EdgeInsets()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                Text(text)
                    .font(.system(size: 30, weight: .heavy))
                    .lineSpacing(10)
                    .foregroundStyle(Color.white.opacity(0.88))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, insets.top + 36)
                    .padding(.bottom, geo.size.height * 0.4 + insets.bottom)
                    .textSelection(.enabled)
            }
            .scrollIndicators(.hidden)
        }
        .mask {
            LirioEdgeFade(top: insets.top, bottom: insets.bottom)
        }
        .animation(LirioView.foldAnimation(reduceMotion), value: insets)
    }
}
