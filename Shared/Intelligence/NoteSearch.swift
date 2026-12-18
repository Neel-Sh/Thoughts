import Foundation

/// Finds notes by words, meaning, date and mood.
enum NoteSearch {
    struct Results {
        var matches: [Note] = []
        var related: [Note] = []
        var isEmpty: Bool { matches.isEmpty && related.isEmpty }
    }

    /// Library search: literal matches first, then notes that mean something similar.
    static func search(_ text: String, in notes: [Note]) -> Results {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Results(matches: notes) }
        let query = NoteQuery(trimmed)
        let pool = notes.filter { query.dates?.contains($0.createdAt) ?? true }

        let matches = pool.filter { note in
            if contains(trimmed, in: note) { return true }
            return !query.words.isEmpty && query.words.allSatisfy { contains($0, in: note) }
        }
        let matched = Set(matches.map(\.id))
        let related = ranked(query, in: pool.filter { !matched.contains($0.id) })
            .filter { $0.isConfident }
            .prefix(8)
            .map(\.note)
        return Results(matches: matches, related: Array(related))
    }

    /// The notes most useful for answering a question, best first.
    static func context(for question: String, in notes: [Note], limit: Int) -> [Note] {
        let query = NoteQuery(question)
        let pool = notes.filter { query.dates?.contains($0.createdAt) ?? true }
        let confident = ranked(query, in: pool).filter(\.isConfident)
        if confident.isEmpty, query.dates != nil || query.words.isEmpty {
            // "What did I do last week?" has nothing to match on but the dates.
            return Array(pool.sorted { $0.createdAt > $1.createdAt }.prefix(limit))
        }
        return confident.prefix(limit).map(\.note)
    }

    /// Notes connected to this one, by meaning and shared topics.
    static func related(to note: Note, in notes: [Note], limit: Int = 4) -> [Note] {
        guard let embedding = note.embedding else { return [] }
        let threshold = Embedder.relatedThreshold(for: embedding.kind)
        return notes.compactMap { other -> (Note, Float)? in
            guard other.id != note.id, let otherEmbedding = other.embedding,
                  let similarity = embedding.similarity(to: otherEmbedding) else { return nil }
            let shared = Set(note.topics).intersection(other.topics).count
            let score = similarity + Float(shared) * 0.12
            return score >= threshold ? (other, score) : nil
        }
        .sorted { $0.1 > $1.1 }
        .prefix(limit).map(\.0)
    }

    // MARK: Ranking

    private struct Ranked {
        let note: Note
        let score: Float
        let isConfident: Bool
    }

    private static func ranked(_ query: NoteQuery, in notes: [Note]) -> [Ranked] {
        let queryEmbedding = Embedder.embed(query.words.isEmpty ? query.text : query.words.joined(separator: " "))
        let fullEmbedding = Embedder.embed(query.text)
        let neighbors = query.words.map(LanguageTools.neighbors)
        return notes.map { note in
            let hits = query.words.count { contains($0, in: note) }
            let keyword = query.words.isEmpty ? 0 : Float(hits) / Float(query.words.count)
            // "Vacation" should find the note about a trip.
            let noteWords = LanguageTools.wordSet(in: note.title + " " + note.body)
            let nearHits = neighbors.count { !$0.isDisjoint(with: noteWords) }
            let near = query.words.isEmpty ? 0 : Float(nearHits) / Float(query.words.count)
            let meaning = [queryEmbedding, fullEmbedding].compactMap { candidate in
                note.embedding.flatMap { candidate?.similarity(to: $0) }
            }.max() ?? 0
            let moodMatch = note.mood.map(query.moods.contains) ?? false
            let threshold = note.embeddingKind.map(Embedder.relatedThreshold) ?? 1
            return Ranked(
                note: note,
                score: keyword + near * 0.4 + meaning + (moodMatch ? 0.5 : 0),
                isConfident: hits > 0 || near >= 0.5 || moodMatch || meaning >= threshold
            )
        }
        .sorted { $0.score == $1.score ? $0.note.createdAt > $1.note.createdAt : $0.score > $1.score }
    }

    private static func contains(_ needle: String, in note: Note) -> Bool {
        note.title.localizedStandardContains(needle)
            || note.body.localizedStandardContains(needle)
            || note.topics.contains { $0.localizedStandardContains(needle) }
    }
}
