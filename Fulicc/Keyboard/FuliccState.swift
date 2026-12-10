import AudioToolbox
import KanaKanjiConverterModule
import SwiftUI
import UIKit

/// The settings as the keyboard uses them, read each time it appears.
struct FuliccSettings {
    var theme: FuliccTheme
    var flickThreshold: CGFloat
    var keyHeight: CGFloat
    var learning: Bool
    var haptics: Bool
    var sound: Bool

    static func load() -> Self {
        let d = FuliccGroup.defaults
        return Self(
            theme: FuliccTheme(rawValue: d.integer(forKey: FK.theme)) ?? .system,
            flickThreshold: CGFloat(min(max(d.double(forKey: FK.flickThreshold), FK.flickRange.lowerBound), FK.flickRange.upperBound)),
            keyHeight: CGFloat(min(max(d.double(forKey: FK.keyHeight), FK.keyHeightRange.lowerBound), FK.keyHeightRange.upperBound)),
            learning: d.bool(forKey: FK.learning),
            haptics: d.bool(forKey: FK.haptics),
            sound: d.bool(forKey: FK.sound)
        )
    }

    static let spacing: CGFloat = 6
    static let barHeight: CGFloat = 46

    var boardHeight: CGFloat { keyHeight * 4 + Self.spacing * 5 }
    var totalHeight: CGFloat { Self.barHeight + boardHeight }
}

/// Everything the keyboard does: composing and converting, the editing keys and their gestures.
@MainActor @Observable
final class FuliccState {
    enum Mode { case kana, alpha, number }

    @ObservationIgnored weak var controller: FuliccViewController?
    @ObservationIgnored private let converter = FuliccConverter()

    var settings = FuliccSettings.load()
    var dark = false
    var hasFullAccess = false
    var dictionaryReady = false
    var mode: Mode = .kana
    /// The board 123 goes back to.
    var textMode: Mode = .kana

    private(set) var composing = ComposingText()
    var candidates: [Candidate] = []
    /// The candidate 次候補 stepped to.
    var selected: Int?
    var showAllCandidates = false
    @ObservationIgnored private var requestID = 0

    /// What ⌫'s flick removed, offered back for a moment.
    var undoText: String?
    @ObservationIgnored private var undoTask: Task<Void, Never>?

    var returnLabel = "改行"
    /// The key under the finger, so its row draws above the others.
    var activeKey: String?

    var proxy: UITextDocumentProxy? { controller?.textDocumentProxy }
    var isComposing: Bool { !composing.convertTarget.isEmpty }

    // MARK: Appearing

    func appeared() {
        settings = FuliccSettings.load()
        hasFullAccess = controller?.hasFullAccess ?? false
        dictionaryReady = FuliccGroup.dictionaryInfo != nil
        let defaults = FuliccGroup.defaults
        defaults.set(Date().timeIntervalSince1970, forKey: FK.lastSeen)
        defaults.set(hasFullAccess, forKey: FK.fullAccess)
        converter.reloadIfNeeded(revision: defaults.double(forKey: FK.revision))
        refreshContext()
    }

    func disappeared() {
        if isComposing { commitRaw() }
        showAllCandidates = false
        undoText = nil
    }

    /// The return key says what the field asks for.
    func refreshContext() {
        switch proxy?.returnKeyType ?? .default {
        case .search, .google, .yahoo: returnLabel = "検索"
        case .go: returnLabel = "開く"
        case .send: returnLabel = "送信"
        case .done: returnLabel = "完了"
        case .next: returnLabel = "次へ"
        case .join: returnLabel = "参加"
        default: returnLabel = "改行"
        }
    }

    // MARK: Keys

    func flick(_ key: FuliccKey, _ direction: FlickDirection) {
        guard let output = key.output(direction) ?? (direction == .center ? nil : key.output(.center)) else { return }
        feedback()
        switch output {
        case .text(let text): type(text)
        case .cycleModifier: modifyLast { FuliccKana.cycled($0) }
        case .dakuten, .handakuten, .small: modifyLast { FuliccKana.variant($0, output) }
        case .caseToggle: modifyLast { $0.isLetter ? FuliccKana.toggledCase($0) : nil }
        }
    }

    func type(_ text: String) {
        undoText = nil
        if let selected, candidates.indices.contains(selected) {
            commit(candidates[selected])
        }
        if mode == .kana {
            composing.insertAtCursorPosition(text, inputStyle: .direct)
            composingChanged()
        } else {
            if isComposing { commitRaw() }
            proxy?.insertText(text)
        }
    }

    private var lastCharacter: Character? {
        if isComposing { return composing.convertTargetBeforeCursor.last }
        return proxy?.documentContextBeforeInput?.last
    }

    private func modifyLast(_ transform: (Character) -> Character?) {
        guard let last = lastCharacter, let new = transform(last) else { return }
        if isComposing {
            selected = nil
            composing.deleteBackwardFromCursorPosition(count: 1)
            composing.insertAtCursorPosition(String(new), inputStyle: .direct)
            composingChanged()
        } else {
            proxy?.deleteBackward()
            proxy?.insertText(String(new))
        }
    }

    // MARK: Composition

    private func composingChanged() {
        guard isComposing else {
            proxy?.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
            proxy?.unmarkText()
            candidates = []
            selected = nil
            showAllCandidates = false
            converter.stop()
            return
        }
        updateMarkedText()
        requestCandidates()
    }

    private func updateMarkedText() {
        let text = selected.flatMap { candidates.indices.contains($0) ? candidates[$0].text : nil } ?? composing.convertTarget
        let cursor = selected == nil ? composing.convertTargetBeforeCursor.utf16.count : text.utf16.count
        proxy?.setMarkedText(text, selectedRange: NSRange(location: cursor, length: 0))
    }

    private func requestCandidates() {
        requestID += 1
        let id = requestID
        let text = composing
        let learning = settings.learning
        Task {
            let results = await converter.candidates(for: text, learning: learning)
            guard id == requestID else { return }
            candidates = results
        }
    }

    func commit(_ candidate: Candidate) {
        feedback()
        let text = candidate.text
        proxy?.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
        proxy?.unmarkText()
        composing.prefixComplete(composingCount: candidate.composingCount)
        let finished = !isComposing
        converter.commit(candidate, learning: settings.learning, finished: finished)
        for action in candidate.actions {
            if case .moveCursor(let offset) = action { proxy?.adjustTextPosition(byCharacterOffset: offset) }
        }
        selected = nil
        withAnimation(.snappy(duration: 0.25)) { showAllCandidates = false }
        if finished {
            composing = ComposingText()
            candidates = []
        } else {
            updateMarkedText()
            requestCandidates()
        }
    }

    /// The composition as typed (確定 without converting), or the candidate 次候補 is on.
    func commitRaw() {
        if let selected, candidates.indices.contains(selected) { return commit(candidates[selected]) }
        insertInstead(composing.convertTarget)
    }

    private func insertInstead(_ text: String) {
        proxy?.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
        proxy?.unmarkText()
        composing = ComposingText()
        candidates = []
        selected = nil
        showAllCandidates = false
        converter.stop()
    }

    /// カナ: the whole composition in katakana.
    func katakana() {
        guard isComposing else { return }
        feedback()
        let text = composing.convertTarget
        insertInstead(text.applyingTransform(.hiraganaToKatakana, reverse: false) ?? text)
    }

    // MARK: Space, return

    /// 空白: half width, or full width when flicked left. While composing, 次候補.
    func space(fullWidth: Bool) {
        feedback()
        undoText = nil
        if isComposing, mode == .kana {
            if candidates.isEmpty {
                commitRaw()
            } else {
                selected = ((selected ?? -1) + 1) % candidates.count
                updateMarkedText()
            }
            return
        }
        if isComposing { commitRaw() }
        proxy?.insertText(fullWidth && mode == .kana ? "　" : " ")
    }

    func returnKey() {
        feedback()
        undoText = nil
        if isComposing { return commitRaw() }
        proxy?.insertText("\n")
    }

    // MARK: Deleting

    func backspace() {
        undoText = nil
        if isComposing {
            if selected != nil {
                selected = nil
                updateMarkedText()
                return
            }
            composing.deleteBackwardFromCursorPosition(count: 1)
            return composingChanged()
        }
        proxy?.deleteBackward()
    }

    /// ⌫ flicked left: everything before the cursor, with a moment to take it back.
    func deleteToStart() {
        feedback()
        if isComposing {
            composing = ComposingText()
            composingChanged()
            return
        }
        guard let proxy else { return }
        var removed = ""
        var previous: String?
        for _ in 0..<400 {
            let context = proxy.documentContextBeforeInput ?? ""
            if context.isEmpty || context == previous { break }
            previous = context
            for _ in 0..<context.count { proxy.deleteBackward() }
            removed = context + removed
        }
        guard !removed.isEmpty else { return }
        withAnimation(.snappy(duration: 0.25)) { undoText = removed }
        undoTask?.cancel()
        undoTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.25)) { undoText = nil }
        }
    }

    func undoDelete() {
        guard let text = undoText else { return }
        feedback()
        proxy?.insertText(text)
        undoTask?.cancel()
        withAnimation(.snappy(duration: 0.25)) { undoText = nil }
    }

    func dropUndo() {
        undoTask?.cancel()
        withAnimation(.snappy(duration: 0.25)) { undoText = nil }
    }

    // MARK: Cursor

    func moveCursor(_ steps: Int) {
        guard let proxy, steps != 0, !isComposing else { return }
        for _ in 0..<abs(steps) {
            let offset: Int
            if steps > 0 {
                guard let next = proxy.documentContextAfterInput?.first else { break }
                offset = next.utf16.count
            } else {
                guard let previous = proxy.documentContextBeforeInput?.last else { break }
                offset = -previous.utf16.count
            }
            proxy.adjustTextPosition(byCharacterOffset: offset)
        }
        selectionFeedback()
    }

    // MARK: Modes

    func toggleNumber() {
        feedback()
        if isComposing { commitRaw() }
        withAnimation(.snappy(duration: 0.22)) { mode = mode == .number ? textMode : .number }
    }

    func toggleKanaAlpha() {
        feedback()
        if isComposing { commitRaw() }
        withAnimation(.snappy(duration: 0.22)) {
            textMode = textMode == .kana ? .alpha : .kana
            mode = textMode
        }
    }

    func dismiss() {
        if isComposing { commitRaw() }
        controller?.dismissKeyboard()
    }

    // MARK: Feedback

    @ObservationIgnored private var impact: UIImpactFeedbackGenerator?

    /// Sound and haptics need full access.
    func feedback() {
        guard hasFullAccess else { return }
        if settings.sound { AudioServicesPlaySystemSound(1104) }
        if settings.haptics {
            if impact == nil { impact = UIImpactFeedbackGenerator(style: .light) }
            impact?.impactOccurred()
        }
    }

    func selectionFeedback() {
        guard hasFullAccess, settings.haptics else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
