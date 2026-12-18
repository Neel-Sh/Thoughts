import Foundation
import FoundationModels
import NaturalLanguage

/// What the app works out about a note by itself.
nonisolated struct NoteInsight: Sendable {
    var title: String
    var theme: Theme?
    var mood: Mood?
    var topics: [String]
    var actionItems: [String]
}

/// Reads a note and suggests a title, theme, mood, topics and loose ends.
/// Uses Apple's on-device model when the device has it, and simple language rules when it doesn't.
nonisolated enum NoteAnalyzer {
    static func analyze(_ text: String) async -> NoteInsight {
        let ruleBased = rules(for: text)
        guard SystemLanguageModel.default.isAvailable, text.count > 40 else { return ruleBased }
        return (try? await model(for: text)) ?? ruleBased
    }

    // MARK: On-device model

    private static func model(for text: String) async throws -> NoteInsight {
        let session = LanguageModelSession(instructions: """
            You organize one person's private notes. Describe the note you are given. \
            Use only what it says and never add facts.
            """)
        // The on-device context window is small, so long notes are judged by their opening.
        let reply = try await session.respond(to: String(text.prefix(6000)), generating: GeneratedInsight.self, options: GenerationOptions(samplingMode: .greedy)).content
        return NoteInsight(
            title: reply.title.trimmingCharacters(in: CharacterSet(charactersIn: "\"'. ").union(.whitespacesAndNewlines)),
            theme: Theme(rawValue: reply.theme),
            mood: Mood(rawValue: reply.mood),
            topics: Array(reply.topics.prefix(4)).map { $0.lowercased() },
            actionItems: reply.actionItems.prefix(8).map(capitalized).filter { !$0.isEmpty }
        )
    }

    private static func capitalized(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    // MARK: Rules

    static func rules(for text: String) -> NoteInsight {
        NoteInsight(
            title: title(for: text), theme: theme(for: text), mood: mood(for: text),
            topics: topics(for: text), actionItems: actionItems(in: text)
        )
    }

    private static func title(for text: String) -> String {
        guard let first = LanguageTools.sentences(in: text).first else { return "" }
        let line = first.split(whereSeparator: \.isNewline).first.map(String.init) ?? first
        guard line.count > 48 else { return line.trimmingCharacters(in: CharacterSet(charactersIn: ".,;: ")) }
        var words: [Substring] = []
        for word in line.split(separator: " ") {
            if words.joined(separator: " ").count + word.count > 44 { break }
            words.append(word)
        }
        return words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ".,;: ")) + "…"
    }

    private static func theme(for text: String) -> Theme? {
        let lemmas = LanguageTools.contentLemmas(in: text)
        guard !lemmas.isEmpty else { return nil }
        let scores = Theme.allCases.map { theme in (theme, lemmas.count { theme.cueWords.contains($0) }) }
        guard let best = scores.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return best.0
    }

    private static func mood(for text: String) -> Mood? {
        let tagger = NLTagger(tagSchemes: [.sentimentScore])
        tagger.string = text
        guard let raw = tagger.tag(at: text.startIndex, unit: .paragraph, scheme: .sentimentScore).0?.rawValue,
              let score = Double(raw) else { return nil }
        return switch score {
        case ..<(-0.6): .low
        case ..<(-0.15): .uneasy
        case ..<0.25: .steady
        case ..<0.7: .good
        default: .bright
        }
    }

    private static func topics(for text: String) -> [String] {
        let nouns = LanguageTools.contentLemmas(in: text, classes: [.noun])
        var counts: [String: Int] = [:]
        for noun in nouns { counts[noun, default: 0] += 1 }
        var seen = Set<String>()
        let ordered = nouns.filter { seen.insert($0).inserted }
        return Array(ordered.sorted { counts[$0]! > counts[$1]! }.prefix(4))
    }

    private static func actionItems(in text: String) -> [String] {
        let checkbox = /^\s*(?:[-*•]\s*)?(?:\[ ?\]|☐|todo:?|to do:?)\s*(.+)$/.ignoresCase()
        let promise = /\b(?:i|we)?\s*(?:need to|have to|should|must|don't forget to|remember to|gotta)\s+([^.!?\n]{4,90})/.ignoresCase()
        var found: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            // Ticked boxes are finished, so they aren't loose ends.
            if line.contains(/^\s*☑/) { continue }
            if let match = line.wholeMatch(of: checkbox) {
                found.append(String(match.1))
                continue
            }
            for sentence in LanguageTools.sentences(in: String(line)) where !sentence.hasSuffix("?") {
                if let match = sentence.firstMatch(of: promise) { found.append(String(match.1)) }
            }
        }
        var seen = Set<String>()
        return found
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map(capitalized)
            .filter { seen.insert($0.lowercased()).inserted }
            .prefix(8).map { $0 }
    }
}

@Generable
nonisolated struct GeneratedInsight {
    @Guide(description: "A plain title of two to six words in the writer's own vocabulary")
    var title: String
    @Guide(description: """
        The writer's main subject. ideas: something to make, such as an app or story. work: a job or project. people: friends and \
        family, including calls and dinners. health: body, sleep, exercise. money: costs and savings. feelings: the writer's own \
        emotions. life: home, cooking, errands, trips and travel. learning: books, classes, study
        """, .anyOf(["work", "people", "health", "money", "feelings", "life", "ideas", "learning"]))
    var theme: String
    @Guide(description: "How the writer sounds: -2 low, -1 uneasy, 0 steady, 1 good, 2 bright", .range(-2...2))
    var mood: Int
    @Guide(description: "Up to four short topics, names included", .maximumCount(4))
    var topics: [String]
    @Guide(description: "Things the writer says they still need to do. Each is a complete instruction that makes sense on its own, with any deadline included, such as 'Send Sam the lease by Monday'. Never split one task in two. Empty if there are none", .maximumCount(8))
    var actionItems: [String]
}
