import Foundation
import KanaKanjiConverterModule

/// azooKey's converter on a queue of its own, so conversion never holds up the keys. The dictionary comes from the
/// App Group (QYOBI downloads it) and is read from disk only as it's needed, which keeps the keyboard's memory low.
final class FuliccConverter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fulicc.converter", qos: .userInitiated)
    private var converter: KanaKanjiConverter?
    private var revision: Double = -1

    struct Request {
        var learning: Bool
        var english: Bool
        var typoCorrection: Bool
    }

    private func make() -> KanaKanjiConverter? {
        if let converter { return converter }
        guard FuliccGroup.dictionaryInfo != nil, let url = FuliccGroup.dictionaryDirectory else { return nil }
        let converter = KanaKanjiConverter(dicdataStore: DicdataStore(dictionaryURL: url, preloadDictionary: false))
        if FuliccGroup.defaults.bool(forKey: FK.trending) {
            let words = FuliccTrending.words().map { word in
                DicdataElement(
                    word: word.word,
                    ruby: word.reading.applyingTransform(.hiraganaToKatakana, reverse: false) ?? word.reading,
                    cid: (word.pos ?? "").contains("人") ? 1289 : 1288,
                    mid: MIDData.一般.mid,
                    value: PValue(-9)
                )
            }
            if !words.isEmpty { converter.importDynamicUserDictionary(words) }
        }
        self.converter = converter
        return converter
    }

    private func options(_ request: Request) -> ConvertRequestOptions? {
        guard let memory = FuliccGroup.memoryDirectory, let shared = FuliccGroup.directory else { return nil }
        return ConvertRequestOptions(
            N_best: 10,
            needTypoCorrection: request.typoCorrection,
            requireJapanesePrediction: false,
            requireEnglishPrediction: request.english,
            keyboardLanguage: request.english ? .en_US : .ja_JP,
            fullWidthRomanCandidate: !request.english,
            halfWidthKanaCandidate: false,
            learningType: request.learning ? .inputAndOutput : .nothing,
            maxMemoryCount: 65536,
            memoryDirectoryURL: memory,
            sharedContainerURL: shared,
            textReplacer: TextReplacer(),
            specialCandidateProviders: KanaKanjiConverter.defaultSpecialCandidateProviders,
            metadata: .init(versionString: "Fulicc")
        )
    }

    /// Starts over when the app changed the dictionary, the trending words or the learning.
    func reloadIfNeeded(revision: Double) {
        queue.async { [self] in
            guard revision != self.revision else { return }
            if self.revision >= 0 { converter = nil }
            self.revision = revision
        }
    }

    func candidates(for text: ComposingText, request: Request) async -> [Candidate] {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard let converter = make(), let options = options(request) else {
                    return continuation.resume(returning: [])
                }
                continuation.resume(returning: converter.requestCandidates(text, options: options).mainResults)
            }
        }
    }

    /// Flick slips: converts each nearby reading and keeps those that read far more naturally than what was typed
    /// (ありがもう → ありがとう). The typed reading is converted again last, so the converter carries on from it.
    func corrections(for text: ComposingText, variants: [String], request: Request) async -> [Candidate] {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard let converter = make(), let options = options(request),
                      let baseline = converter.requestCandidates(text, options: options).mainResults.first else {
                    return continuation.resume(returning: [])
                }
                var found: [Candidate] = []
                for variant in variants {
                    var composing = ComposingText()
                    composing.insertAtCursorPosition(variant, inputStyle: .direct)
                    guard let best = converter.requestCandidates(composing, options: options).mainResults.first else { continue }
                    if Float(best.value) > Float(baseline.value) + 6, best.text != baseline.text {
                        found.append(best)
                    }
                }
                _ = converter.requestCandidates(text, options: options)
                found.sort { Float($0.value) > Float($1.value) }
                var seen = Set<String>()
                continuation.resume(returning: Array(found.filter { seen.insert($0.text).inserted }.prefix(2)))
            }
        }
    }

    /// What usually comes next after a chosen candidate (確定後の予測).
    func predictions(after candidate: Candidate, request: Request) async -> [PostCompositionPredictionCandidate] {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard let converter = make(), let options = options(request) else {
                    return continuation.resume(returning: [])
                }
                let results = converter.requestPostCompositionPredictionCandidates(leftSideCandidate: candidate, options: options)
                continuation.resume(returning: Array(results.prefix(20)))
            }
        }
    }

    /// After a candidate is chosen: remember it, and save when the whole input is done.
    func commit(_ candidate: Candidate, learning: Bool, finished: Bool) {
        queue.async { [self] in
            guard let converter = make() else { return }
            converter.setCompletedData(candidate)
            if learning { converter.updateLearningData(candidate) }
            if finished {
                if learning { converter.commitUpdateLearningData() }
                converter.stopComposition()
            }
        }
    }

    func stop() {
        queue.async { [self] in converter?.stopComposition() }
    }
}
