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

/// Positions kept between frames without redrawing anything.
private final class LirioScrollMemo {
    var target: CGFloat = 0
    var total: CGFloat = 0
}

/// The synced lyrics, Apple Music style: the line being sung large and bright about a quarter of the way down,
/// the others dimmed and softly blurred; each change of line moves the rows up on a spring, one after another.
/// Word-synced lines light up word by word. Tap a line to play from it; drag to look around (it comes back after a
/// moment).
struct LirioSyncedLyrics: View {
    let entries: [LirioEntry]
    let music: GoMusic

    @State private var heights: [Int: CGFloat] = [:]
    @State private var drag: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var manual = false
    @State private var returnTask: Task<Void, Never>?
    @State private var memo = LirioScrollMemo()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let spacing: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: music.isPlaying ? nil : 0.25)) { context in
                let time = music.clockTime(at: context.date) + music.lyricsOffset
                rows(current: index(at: time), time: time, size: geo.size)
            }
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.07),
                    .init(color: .black, location: 0.86),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .contentShape(Rectangle())
        .gesture(dragGesture)
        .onDisappear { returnTask?.cancel() }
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

    private func rows(current: Int, time: Double, size: CGSize) -> some View {
        let anchor = size.height * 0.24
        let target = top(of: max(current, 0))
        memo.target = target
        memo.total = top(of: entries.count)
        return VStack(alignment: .leading, spacing: Self.spacing) {
            ForEach(entries) { entry in
                let distance = current < 0 ? entry.id + 1 : entry.id - current
                LirioLineView(
                    entry: entry,
                    distance: distance,
                    time: distance == 0 ? time : 0,
                    sharp: manual || reduceMotion
                )
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[entry.id] = $0 }
                .offset(y: anchor - target + drag)
                .animation(rowAnimation(distance), value: current)
                .contentShape(Rectangle())
                .onTapGesture { play(from: entry) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 28)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// Rows below the new line start a little later the further down they are, like a wave.
    private func rowAnimation(_ distance: Int) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.25) }
        let delay = Double(min(max(distance + 1, 0), 8)) * 0.035
        return .spring(response: 0.62, dampingFraction: 0.86).delay(delay)
    }

    private func play(from entry: LirioEntry) {
        music.seek(to: entry.time - music.lyricsOffset + 0.01)
        if !music.isPlaying { music.play() }
        comeBack(after: 0)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                returnTask?.cancel()
                if dragStart == nil {
                    dragStart = drag
                    withAnimation(.smooth(duration: 0.3)) { manual = true }
                }
                drag = clamp((dragStart ?? 0) + value.translation.height)
            }
            .onEnded { value in
                let fling = (value.predictedEndTranslation.height - value.translation.height) * 0.6
                withAnimation(.smooth(duration: 0.7)) { drag = clamp(drag + fling) }
                dragStart = nil
                comeBack(after: 3)
            }
    }

    /// How far the rows may be pulled: up to the last row, down to the first.
    private func clamp(_ value: CGFloat) -> CGFloat {
        let up = -(memo.total - memo.target)
        let down = memo.target
        return min(max(value, up), down)
    }

    private func comeBack(after seconds: Double) {
        returnTask?.cancel()
        returnTask = Task {
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.7, dampingFraction: 0.9)) {
                drag = 0
                manual = false
            }
        }
    }
}

/// A row: bright when sung, dim and blurred by how far it is from the line being sung (sharp while the user looks
/// around). A word-synced line lights each word as it's sung.
struct LirioLineView: View {
    let entry: LirioEntry
    let distance: Int
    let time: Double
    let sharp: Bool

    private var isCurrent: Bool { distance == 0 }
    private static let dim = 0.34
    static let font = Font.system(size: 31, weight: .bold)

    var body: some View {
        Group {
            if entry.isInterlude {
                LirioDots(entry: entry, active: isCurrent, time: time)
            } else {
                lyric
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .scaleEffect(isCurrent ? 1 : 0.965, anchor: .leading)
        .blur(radius: sharp || isCurrent ? 0 : min(Double(abs(distance)) * 0.9, 3.2))
        .animation(.smooth(duration: 0.45), value: isCurrent)
        .animation(.smooth(duration: 0.3), value: sharp)
        .accessibilityElement()
        .accessibilityLabel(entry.isInterlude ? "間奏" : entry.text)
        .accessibilityAddTraits(.isButton)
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

/// Three dots for a pause: they light one by one through it and breathe, then shrink away as singing resumes.
struct LirioDots: View {
    let entry: LirioEntry
    let active: Bool
    let time: Double

    var body: some View {
        let length = max(entry.end - entry.time, 0.1)
        let progress = active ? min(max((time - entry.time) / length, 0), 1) : 0
        let breathe = 1 + 0.08 * sin(time * 2 * .pi / 2.4)
        let leave = progress > 0.92 ? max((1 - progress) / 0.08, 0) : 1
        HStack(spacing: 9) {
            ForEach(0..<3, id: \.self) { k in
                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .opacity(active ? 0.3 + 0.7 * min(max(progress * 3 - Double(k), 0), 1) : 0.3)
            }
        }
        .scaleEffect(active ? breathe * leave : 0.8, anchor: .leading)
        .frame(height: 30, alignment: .leading)
    }
}

/// Lyrics without times: the whole text to scroll through.
struct LirioPlainLyrics: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(size: 26, weight: .bold))
                .lineSpacing(10)
                .foregroundStyle(Color.white.opacity(0.88))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .textSelection(.enabled)
        }
        .scrollIndicators(.hidden)
    }
}
