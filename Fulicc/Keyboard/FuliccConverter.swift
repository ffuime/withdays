import Foundation
import KanaKanjiConverterModule

/// azooKey's converter on a queue of its own, so conversion never holds up the keys. The dictionary comes from the
/// App Group (QYOBI downloads it) and is read from disk only as it's needed, which keeps the keyboard's memory low.
final class FuliccConverter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fulicc.converter", qos: .userInitiated)
    private var converter: KanaKanjiConverter?
    private var revision: Double = -1

    private func make() -> KanaKanjiConverter? {
        if let converter { return converter }
        guard FuliccGroup.dictionaryInfo != nil, let url = FuliccGroup.dictionaryDirectory else { return nil }
        let converter = KanaKanjiConverter(dicdataStore: DicdataStore(dictionaryURL: url, preloadDictionary: false))
        self.converter = converter
        return converter
    }

    private func options(learning: Bool) -> ConvertRequestOptions? {
        guard let memory = FuliccGroup.memoryDirectory, let shared = FuliccGroup.directory else { return nil }
        return ConvertRequestOptions(
            N_best: 10,
            requireJapanesePrediction: false,
            requireEnglishPrediction: false,
            keyboardLanguage: .ja_JP,
            fullWidthRomanCandidate: true,
            halfWidthKanaCandidate: false,
            learningType: learning ? .inputAndOutput : .nothing,
            maxMemoryCount: 65536,
            memoryDirectoryURL: memory,
            sharedContainerURL: shared,
            textReplacer: TextReplacer(),
            specialCandidateProviders: KanaKanjiConverter.defaultSpecialCandidateProviders,
            metadata: .init(versionString: "Fulicc")
        )
    }

    /// Starts over when the app changed the dictionary or reset the learning.
    func reloadIfNeeded(revision: Double) {
        queue.async { [self] in
            guard revision != self.revision else { return }
            if self.revision >= 0 { converter = nil }
            self.revision = revision
        }
    }

    func candidates(for text: ComposingText, learning: Bool) async -> [Candidate] {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard let converter = make(), let options = options(learning: learning) else {
                    return continuation.resume(returning: [])
                }
                continuation.resume(returning: converter.requestCandidates(text, options: options).mainResults)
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
