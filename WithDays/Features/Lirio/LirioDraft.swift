import Foundation
import NaturalLanguage

/// Splits a line of lyrics into the words that get their own time: at "/" when the line has any (the slashes
/// themselves dropped), otherwise into words by the system's tokenizer (Japanese included), each keeping the spaces
/// and punctuation after it.
enum LirioSegmenter {
    static func split(_ line: String) -> [String] {
        if line.contains("/") {
            return line.components(separatedBy: "/").filter { !$0.isEmpty }
        }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = line
        let starts = tokenizer.tokens(for: line.startIndex..<line.endIndex).map(\.lowerBound)
        guard !starts.isEmpty else { return [line] }
        var pieces: [String] = []
        for (i, start) in starts.enumerated() {
            let from = i == 0 ? line.startIndex : start
            let to = i + 1 < starts.count ? starts[i + 1] : line.endIndex
            pieces.append(String(line[from..<to]))
        }
        return pieces.filter { !$0.isEmpty }
    }

    /// The line with "/" between its words, for lines that don't have any yet (to fix the splits by hand).
    static func slashed(_ line: String) -> String {
        guard !line.contains("/"), !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
        return split(line).joined(separator: "/")
    }
}

/// An LRC being made: the lines (or words) and the times marked for them while the song plays.
@MainActor
@Observable
final class LirioDraft {
    struct Line: Identifiable, Equatable {
        let id = UUID()
        /// The words (one piece, the whole line, when timing by line).
        var segments: [String]
        var times: [Double?]
        /// A pause: no words, only where the singing stops.
        var interlude = false

        var text: String { segments.joined().trimmingCharacters(in: .whitespaces) }
        var time: Double? { times.compactMap { $0 }.first }
        var isTimed: Bool { interlude ? times.first != nil : times.first.flatMap { $0 } != nil }
    }

    struct Pointer: Equatable {
        var line: Int
        var word: Int
    }

    var wordMode = false
    var sourceText = ""
    private(set) var lines: [Line] = []
    private(set) var pointer = Pointer(line: 0, word: 0)
    private var history: [([Line], Pointer)] = []
    /// What the lines were made from, so returning to the text doesn't lose the times when nothing changed.
    private var builtFrom: (String, Bool)?
    /// Bumped on each mark, for a tap of feedback.
    private(set) var marks = 0

    var canUndo: Bool { !history.isEmpty }
    var isFinished: Bool { pointer.line >= lines.count }
    var hasTimes: Bool { lines.contains { $0.times.contains { $0 != nil } } }
    var missing: Int { lines.filter { !$0.interlude && !$0.isTimed }.count }
    var hasText: Bool { !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Lines whose time comes before the line above's.
    var outOfOrder: Set<UUID> {
        var result: Set<UUID> = []
        var last = -Double.infinity
        for line in lines {
            guard let time = line.time else { continue }
            if time + 0.001 < last { result.insert(line.id) } else { last = time }
        }
        return result
    }

    var canSave: Bool { !lines.isEmpty && missing == 0 }

    init() {}

    /// Starts from an LRC made before.
    init(custom: LirioCustom) {
        wordMode = custom.wordMode
        sourceText = custom.sourceText
        lines = custom.lines.map { line in
            if line.text.isEmpty { return Line(segments: [], times: [line.time], interlude: true) }
            if let words = line.words, !words.isEmpty {
                return Line(segments: words.map(\.text), times: words.map(\.time))
            }
            return Line(segments: [line.text], times: [line.time])
        }
        builtFrom = (sourceText, wordMode)
        pointer = Pointer(line: lines.count, word: 0)
    }

    /// Makes the lines from the text. Lines that come out the same keep their times; pauses are dropped when the text
    /// changes.
    func build() {
        if let builtFrom, builtFrom.0 == sourceText, builtFrom.1 == wordMode { return }
        let old = lines.filter { !$0.interlude }
        var made: [Line] = []
        for raw in sourceText.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.replacingOccurrences(of: "/", with: "").trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let segments = wordMode ? LirioSegmenter.split(line) : [line.replacingOccurrences(of: "/", with: "")]
            var next = Line(segments: segments, times: Array(repeating: nil, count: segments.count))
            let index = made.count
            if index < old.count, old[index].segments == segments {
                next.times = old[index].times
            }
            made.append(next)
        }
        lines = made
        history = []
        builtFrom = (sourceText, wordMode)
        pointer = Pointer(line: lines.firstIndex { !$0.isTimed } ?? lines.count, word: 0)
        skipPauses()
    }

    /// "/" between the words of every line that has none yet.
    func insertSlashes() {
        sourceText = sourceText.components(separatedBy: "\n").map(LirioSegmenter.slashed).joined(separator: "\n")
    }

    private func remember() {
        history.append((lines, pointer))
        if history.count > 300 { history.removeFirst() }
    }

    private func skipPauses() {
        while pointer.line < lines.count, lines[pointer.line].interlude {
            pointer.line += 1
        }
    }

    /// Gives the next word (or line) the time `time`.
    func mark(_ time: Double) {
        guard pointer.line < lines.count else { return }
        remember()
        let line = pointer.line
        if wordMode {
            let word = min(pointer.word, lines[line].segments.count - 1)
            lines[line].times[word] = time
            if word + 1 < lines[line].segments.count {
                pointer.word = word + 1
            } else {
                pointer = Pointer(line: line + 1, word: 0)
            }
        } else {
            lines[line].times[0] = time
            pointer = Pointer(line: line + 1, word: 0)
        }
        skipPauses()
        marks += 1
    }

    /// The marking point before `point` (the word before, or the line before), pauses skipped.
    private func point(before point: Pointer) -> Pointer? {
        if wordMode, point.word > 0, lines.indices.contains(point.line) {
            return Pointer(line: point.line, word: point.word - 1)
        }
        var line = min(point.line, lines.count) - 1
        while line >= 0, lines[line].interlude { line -= 1 }
        guard line >= 0 else { return nil }
        return Pointer(line: line, word: wordMode ? max(lines[line].segments.count - 1, 0) : 0)
    }

    private func time(at point: Pointer) -> Double? {
        guard lines.indices.contains(point.line), lines[point.line].times.indices.contains(point.word) else { return nil }
        return lines[point.line].times[point.word]
    }

    /// After going back to `time`: marking goes back one point, and further while the points before were marked
    /// after `time` (they'll be sung again). Their times stay until marked over.
    func stepBack(to time: Double) {
        guard var target = point(before: pointer) else { return }
        while let earlier = point(before: target), let stamp = self.time(at: earlier), stamp > time {
            target = earlier
        }
        remember()
        pointer = target
    }

    /// Marks where the singing stops for a while, before the next line.
    func markPause(_ time: Double) {
        guard pointer.word == 0, pointer.line > 0 else { return }
        remember()
        lines.insert(Line(segments: [], times: [time], interlude: true), at: pointer.line)
        pointer.line += 1
        marks += 1
    }

    var canMarkPause: Bool { pointer.word == 0 && pointer.line > 0 && pointer.line <= lines.count }

    func undo() {
        guard let last = history.popLast() else { return }
        lines = last.0
        pointer = last.1
    }

    /// Marking goes on from this line; its old times stay until marked over.
    func restart(at index: Int) {
        guard lines.indices.contains(index) else { return }
        remember()
        pointer = Pointer(line: index, word: 0)
        skipPauses()
    }

    func shift(_ index: Int, by delta: Double) {
        guard lines.indices.contains(index) else { return }
        remember()
        lines[index].times = lines[index].times.map { $0.map { max(0, $0 + delta) } }
    }

    func remove(_ index: Int) {
        guard lines.indices.contains(index) else { return }
        remember()
        lines.remove(at: index)
        if pointer.line > index { pointer.line -= 1 }
    }

    /// The lines with their times, for the LRC: a word without a time takes the one before it.
    func output() -> [GoLyrics.Line] {
        var result: [GoLyrics.Line] = []
        for line in lines {
            guard let time = line.time else { continue }
            if line.interlude {
                result.append(GoLyrics.Line(time: time, text: ""))
                continue
            }
            var words: [GoLyrics.Word]?
            if wordMode {
                var last = time
                words = zip(line.segments, line.times).map { text, stamp in
                    last = stamp ?? last
                    return GoLyrics.Word(time: last, text: text)
                }
            }
            result.append(GoLyrics.Line(time: time, text: line.text, words: words))
        }
        return result.sorted { $0.time < $1.time }
    }
}
