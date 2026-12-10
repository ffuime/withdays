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

/// The scroll worked out frame by frame (not left to SwiftUI's animations), so a row is always hit where it's drawn.
/// Kept between frames without redrawing anything.
private final class LirioScroll {
    /// The line the rows were last sent to.
    var current = Int.min
    /// Each row's scroll position when the line changed; they all head for the new line's.
    var from: [CGFloat] = []
    var changed = Date.distantPast
    var target: CGFloat = 0
    var total: CGFloat = 0
    /// The user's own scrolling: following the finger, or gliding from one value to another.
    var dragging = false
    var dragStart: CGFloat = 0
    var dragValue: CGFloat = 0
    var manualFrom: CGFloat = 0
    var manualTo: CGFloat = 0
    var manualChanged = Date.distantPast
    var manualRate: Double = 8

    /// Critically damped: quick, with no bounce. 0 at the start, about 1 after `4.6 / rate` seconds.
    static func settle(_ seconds: Double, rate: Double) -> Double {
        guard seconds > 0 else { return 0 }
        let x = rate * seconds
        return 1 - (1 + x) * exp(-x)
    }

    /// Fast at first, slowing to a stop: a flick's glide.
    static func glide(_ seconds: Double, rate: Double) -> Double {
        guard seconds > 0 else { return 0 }
        return 1 - exp(-rate * seconds)
    }

    var gliding = false

    func manual(at date: Date) -> CGFloat {
        if dragging { return dragValue }
        let elapsed = date.timeIntervalSince(manualChanged)
        let p = gliding ? Self.glide(elapsed, rate: manualRate) : Self.settle(elapsed, rate: manualRate)
        return manualFrom + (manualTo - manualFrom) * CGFloat(p)
    }

    func move(to value: CGFloat, at date: Date, rate: Double, glide: Bool = false) {
        manualFrom = manual(at: date)
        manualTo = value
        manualChanged = date
        manualRate = rate
        gliding = glide
        dragging = false
    }
}

/// The synced lyrics, Apple Music style: the line being sung large and bright near the top, the others dimmed and
/// softly blurred; each change of line moves the rows up, the lower ones a moment later, like a wave. Word-synced
/// lines light up word by word; pauses show breathing dots only while they last. Tap a line to play from it; drag
/// or flick to look around (it comes back after a moment).
struct LirioSyncedLyrics: View {
    let entries: [LirioEntry]
    let music: GoMusic

    @State private var heights: [Int: CGFloat] = [:]
    @State private var manual = false
    @State private var busy = false
    @State private var busyTask: Task<Void, Never>?
    @State private var returnTask: Task<Void, Never>?
    @State private var scroll = LirioScroll()
    /// The row just tapped: it dips and springs back with a soft highlight behind it, like Apple Music.
    @State private var pressed: Int?
    @State private var pressTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let spacing: CGFloat = 32
    /// Where the line being sung sits, from the top of the lyrics.
    private static let anchor: CGFloat = 70
    private static let rowRate: Double = 9

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: music.isPlaying || manual || busy ? nil : 0.25)) { context in
                let time = music.clockTime(at: context.date) + music.lyricsOffset
                rows(current: index(at: time), time: time, now: context.date, size: geo.size)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(height: geo.size.height))
        }
        .mask { LirioEdgeFade() }
        .onChange(of: music.seeks) { _, _ in wake() }
        .onDisappear {
            returnTask?.cancel()
            busyTask?.cancel()
        }
    }

    /// Full frame rate for a moment while paused (after a seek), so the rows move smoothly.
    private func wake() {
        busy = true
        busyTask?.cancel()
        busyTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            busy = false
        }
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

    private func top(of index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        var y: CGFloat = 0
        for i in 0..<min(index, entries.count) {
            y += (heights[i] ?? 0) + Self.spacing
        }
        return y
    }

    /// Where row `i` is scrolled to now: on its way from where it was to the current line, starting a little later the
    /// further below the line it is.
    private func position(_ i: Int, current: Int, now: Date) -> CGFloat {
        let target = scroll.target
        guard i < scroll.from.count else { return target }
        let delay = reduceMotion ? 0 : Double(min(max(i - current + 1, 0), 8)) * 0.045
        let elapsed = now.timeIntervalSince(scroll.changed) - delay
        let p = CGFloat(LirioScroll.settle(elapsed, rate: reduceMotion ? 14 : Self.rowRate))
        return scroll.from[i] + (target - scroll.from[i]) * p
    }

    private func rows(current: Int, time: Double, now: Date, size: CGSize) -> some View {
        let line = max(current, 0)
        let target = top(of: line)
        if scroll.current != current {
            if scroll.current == Int.min || scroll.from.count != entries.count {
                scroll.from = Array(repeating: target, count: entries.count)
            } else {
                scroll.from = entries.indices.map { position($0, current: scroll.current, now: now) }
            }
            scroll.current = current
            scroll.changed = now
        }
        scroll.target = target
        scroll.total = top(of: entries.count)
        let manualShift = scroll.manual(at: now)
        return VStack(alignment: .leading, spacing: Self.spacing) {
            ForEach(entries) { entry in
                let distance = current < 0 ? entry.id + 1 : entry.id - current
                let y = Self.anchor - position(entry.id, current: line, now: now) + manualShift
                LirioLineView(
                    entry: entry,
                    distance: distance,
                    time: distance == 0 ? time : 0,
                    sharp: manual || reduceMotion
                )
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[entry.id] = $0 }
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(pressed == entry.id ? 0.12 : 0))
                        .padding(.horizontal, -14)
                        .padding(.vertical, -8)
                }
                .scaleEffect(pressed == entry.id ? 0.95 : 1, anchor: .leading)
                .contentShape(Rectangle())
                .onTapGesture { tap(entry) }
                .offset(y: y)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 28)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func tap(_ entry: LirioEntry) {
        guard !entry.isInterlude else { return }
        pressTask?.cancel()
        withAnimation(.easeOut(duration: 0.09)) { pressed = entry.id }
        play(from: entry)
        pressTask = Task {
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.55)) { pressed = nil }
        }
    }

    private func play(from entry: LirioEntry) {
        music.seek(to: entry.time - music.lyricsOffset + 0.01)
        if !music.isPlaying { music.play() }
        comeBack(after: 0)
    }

    /// Limits for pulling: the last row up to the line's place, the first row down to it.
    private var limits: ClosedRange<CGFloat> {
        let up = -(max(scroll.total - scroll.target, 0))
        return up...max(scroll.target, 0)
    }

    /// Past the ends the rows follow the finger less and less, like a scroll view's edge.
    private func rubber(_ value: CGFloat, height: CGFloat) -> CGFloat {
        let range = limits
        let span = max(height, 1) * 0.55
        if value > range.upperBound {
            let over = value - range.upperBound
            return range.upperBound + span * (1 - 1 / (over / span + 1))
        }
        if value < range.lowerBound {
            let over = range.lowerBound - value
            return range.lowerBound - span * (1 - 1 / (over / span + 1))
        }
        return value
    }

    private func dragGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                returnTask?.cancel()
                if !scroll.dragging {
                    scroll.dragStart = scroll.manual(at: .now)
                    scroll.dragging = true
                    if !manual { manual = true }
                }
                scroll.dragValue = rubber(scroll.dragStart + value.translation.height, height: height)
            }
            .onEnded { value in
                let velocity = value.velocity.height
                let current = scroll.dragValue
                let range = limits
                scroll.manualTo = current
                scroll.manualChanged = .distantPast
                scroll.gliding = false
                scroll.dragging = false
                if current > range.upperBound || current < range.lowerBound {
                    scroll.move(to: min(max(current, range.lowerBound), range.upperBound), at: .now, rate: 10)
                } else {
                    let rate = 3.2
                    let travel = velocity / CGFloat(rate)
                    let goal = min(max(current + travel, range.lowerBound), range.upperBound)
                    scroll.move(to: goal, at: .now, rate: rate, glide: true)
                }
                comeBack(after: 3.5)
            }
    }

    private func comeBack(after seconds: Double) {
        returnTask?.cancel()
        returnTask = Task {
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled else { return }
            scroll.move(to: 0, at: .now, rate: 6.5)
            wake()
            manual = false
        }
    }
}

/// Soft top and bottom edges over the lyrics.
struct LirioEdgeFade: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 28)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 56)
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
        let away = abs(distance)
        return away > 5 ? 0 : min(Double(away) * 0.9, 3)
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
/// one, breathe, and shrink away as the singing resumes.
struct LirioDots: View {
    let entry: LirioEntry
    let active: Bool
    let time: Double

    var body: some View {
        let length = max(entry.end - entry.time, 0.1)
        let progress = active ? min(max((time - entry.time) / length, 0), 1) : 0
        let breathe = 1 + 0.08 * sin(time * 2 * .pi / 2.4)
        let leave = progress > 0.9 ? max((1 - progress) / 0.1, 0) : 1
        HStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { k in
                Circle()
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .opacity(0.3 + 0.7 * min(max(progress * 3 - Double(k), 0), 1))
            }
        }
        .scaleEffect(active ? breathe * leave : 0.2, anchor: .leading)
        .opacity(active ? 1 : 0)
        .frame(height: active ? 40 : 0, alignment: .leading)
        .clipped()
        .animation(.spring(response: 0.5, dampingFraction: 0.9), value: active)
    }
}

/// Lyrics without times: the whole text to scroll through, its last lines able to come up clear of the fade.
struct LirioPlainLyrics: View {
    let text: String

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                Text(text)
                    .font(.system(size: 30, weight: .heavy))
                    .lineSpacing(10)
                    .foregroundStyle(Color.white.opacity(0.88))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 36)
                    .padding(.bottom, geo.size.height * 0.4)
                    .textSelection(.enabled)
            }
            .scrollIndicators(.hidden)
        }
        .mask { LirioEdgeFade() }
    }
}
