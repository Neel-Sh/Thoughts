import Foundation
import NaturalLanguage

/// A unit-length vector for a piece of text. Everything here runs on the device.
nonisolated struct Embedding: Sendable, Equatable {
    let kind: String
    let values: [Float]

    init(kind: String, values: [Float]) {
        self.kind = kind
        let length = sqrt(values.reduce(0) { $0 + $1 * $1 })
        self.values = length > 0 ? values.map { $0 / length } : values
    }

    init?(data: Data, kind: String) {
        guard !data.isEmpty, data.count.isMultiple(of: MemoryLayout<Float>.stride) else { return nil }
        self.kind = kind
        values = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    var data: Data { values.withUnsafeBufferPointer { Data(buffer: $0) } }

    /// Cosine similarity, or nil when the two vectors came from different embedders.
    func similarity(to other: Embedding) -> Float? {
        guard kind == other.kind, values.count == other.values.count else { return nil }
        return zip(values, other.values).reduce(0) { $0 + $1.0 * $1.1 }
    }

    static func average(of embeddings: [Embedding]) -> Embedding? {
        guard let first = embeddings.first else { return nil }
        let matching = embeddings.filter { $0.kind == first.kind && $0.values.count == first.values.count }
        var sum = [Float](repeating: 0, count: first.values.count)
        for embedding in matching {
            for index in sum.indices { sum[index] += embedding.values[index] }
        }
        return Embedding(kind: first.kind, values: sum)
    }
}

nonisolated enum Embedder {
    static func embed(_ text: String) -> Embedding? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return sentenceEmbedding(trimmed) ?? wordHashEmbedding(trimmed)
    }

    /// How alike two notes must be before we call them related. The two embedders have different spreads.
    static func relatedThreshold(for kind: String) -> Float {
        kind.hasPrefix("sentence") ? 0.55 : 0.2
    }

    /// Averages Apple's sentence embedding over the note, so long notes aren't judged by their first line.
    private static func sentenceEmbedding(_ text: String) -> Embedding? {
        guard let (language, model) = sentenceModel(for: text) else { return nil }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var sum = [Double](repeating: 0, count: model.dimension)
        var count = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if let vector = model.vector(for: String(text[range])) {
                for index in sum.indices { sum[index] += vector[index] }
                count += 1
            }
            return true
        }
        guard count > 0 else { return nil }
        return Embedding(kind: "sentence-\(language.rawValue)", values: sum.map { Float($0) })
    }

    /// Short notes are easy to mistake for another language, so only switch away from the person's own when it's clear.
    private static func sentenceModel(for text: String) -> (NLLanguage, NLEmbedding)? {
        let preferred = NLLanguage(Locale.current.language.languageCode?.identifier ?? "en")
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let detected = recognizer.languageHypotheses(withMaximum: 1).first { $0.value > 0.9 && text.count > 40 }?.key
        for language in [detected, preferred, .english].compactMap(\.self) {
            if let model = NLEmbedding.sentenceEmbedding(for: language) { return (language, model) }
        }
        return nil
    }

    /// Fallback for languages (or simulators) without a sentence model: a hashed bag of lemmas.
    private static func wordHashEmbedding(_ text: String) -> Embedding? {
        let words = LanguageTools.contentLemmas(in: text)
        guard !words.isEmpty else { return nil }
        var values = [Float](repeating: 0, count: 512)
        for word in words {
            let hash = word.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
            values[Int(hash % 512)] += 1
        }
        return Embedding(kind: "words", values: values)
    }
}

nonisolated enum LanguageTools {
    private static let fillers: Set<String> = [
        "be", "have", "do", "get", "go", "make", "thing", "lot", "way", "kind", "um", "uh", "like", "really", "just",
        "want", "need", "should", "could", "would", "can", "will", "think", "know", "say", "today", "time", "day", "note",
        "what", "when", "where", "how", "who", "why", "about", "thought", "write", "tell", "am", "is", "are", "was", "were", "been",
    ]

    /// Lowercased dictionary forms of nouns, verbs and adjectives, in reading order.
    static func contentLemmas(in text: String, classes: Set<NLTag> = [.noun, .verb, .adjective]) -> [String] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = text
        var result: [String] = []
        var isTagged = false
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
            options: [.omitPunctuation, .omitWhitespace]
        ) { tag, range in
            if let tag, tag != .otherWord { isTagged = true }
            guard let tag, classes.contains(tag) else { return true }
            let lemma = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue
            let word = (lemma?.isEmpty == false ? lemma! : String(text[range])).lowercased()
            if word.count > 2, !fillers.contains(word) { result.append(word) }
            return true
        }
        return isTagged ? result : plainWords(in: text)
    }

    /// Without grammar data for a language, every word that isn't a common one counts.
    private static func plainWords(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex)
            .map { text[$0].lowercased().replacing(/['’]s$/, with: "") }
            .filter { $0.count > 2 && !fillers.contains($0) && !commonWords.contains($0) }
    }

    private static let commonWords: Set<String> = [
        "the", "and", "but", "for", "nor", "not", "with", "from", "into", "onto", "over", "under", "that", "this", "these", "those",
        "there", "here", "then", "than", "you", "your", "she", "her", "his", "him", "its", "our", "they", "them", "their", "myself",
        "did", "does", "has", "had", "having", "any", "all", "some", "each", "every", "which", "because", "before", "after", "again",
        "still", "too", "very", "never", "always", "ever", "i'm", "i've", "i'll", "don't", "can't", "it's", "didn't", "write", "wrote",
        "written", "tell", "find", "show", "lately", "recently", "mind", "on", "one", "two", "out", "off", "more", "most", "when", "while",
    ]

    /// Words used in similar ways, such as "trip" for "vacation".
    static func neighbors(of word: String) -> Set<String> {
        let language = NLLanguage(Locale.current.language.languageCode?.identifier ?? "en")
        guard let model = NLEmbedding.wordEmbedding(for: language) else { return [] }
        return Set(model.neighbors(for: word, maximumCount: 40).filter { $0.1 < 0.99 }.map(\.0))
    }

    static func wordSet(in text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter }.map(String.init)).subtracting(commonWords).subtracting(fillers)
    }

    static func sentences(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex)
            .map { text[$0].trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
