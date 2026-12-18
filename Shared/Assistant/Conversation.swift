import Foundation

/// Asks the current provider a question about the notes and reports which notes it used.
enum Conversation {
    struct Reply {
        var text: String
        var noteIDs: [UUID]
    }

    static func ask(
        _ question: String, history: [AssistantTurn], notes: [Note], provider: any AssistantProvider, isSpoken: Bool,
        about focus: Note? = nil, onUpdate: (String) -> Void
    ) async throws -> Reply {
        // A follow-up like "and why?" only makes sense next to the question before it.
        let previous = history.last(where: \.isFromUser)?.text ?? ""
        let isFollowUp = LanguageTools.contentLemmas(in: question).count < 2 && !previous.isEmpty
        var found = NoteSearch.context(for: isFollowUp ? previous + " " + question : question, in: notes, limit: provider.noteLimit)
        if let focus {
            found.removeAll { $0.id == focus.id }
            found = Array(([focus] + found).prefix(provider.noteLimit))
        }
        let excerpts = found.enumerated().map { index, note in
            NoteExcerpt(
                id: note.id, number: index + 1, title: note.displayTitle, body: note.body, date: note.createdAt,
                mood: note.mood.map { String(localized: $0.title).lowercased() }
            )
        }
        let request = AssistantRequest(question: question, history: trimmed(history), notes: excerpts, isSpoken: isSpoken)

        var latest = ""
        for try await partial in provider.reply(to: request) {
            latest = partial
            onUpdate(Self.removingMarkers(from: partial))
        }
        try Task.checkCancellation()
        let cited = Self.citedNumbers(in: latest)
        let sources = excerpts.filter { cited.contains($0.number) }.map(\.id)
        return Reply(text: Self.removingMarkers(from: latest), noteIDs: sources)
    }

    /// Keeps the last few exchanges, starting with something the person said.
    private static func trimmed(_ history: [AssistantTurn]) -> [AssistantTurn] {
        Array(history.suffix(12).drop { !$0.isFromUser })
    }

    static func citedNumbers(in text: String) -> Set<Int> {
        var numbers = Set<Int>()
        for match in text.matches(of: /\[([\d,\s]+)\]/) {
            match.1.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.forEach { numbers.insert($0) }
        }
        return numbers
    }

    /// Hides "[2]" markers, ranges like "[1] through [3]", and one that is only half streamed.
    static func removingMarkers(from text: String) -> String {
        text.replacing(/\s*\[[\d,\s\-–]+\](?:\s*(?:through|to|and|or|,|-|–)?\s*\[[\d,\s\-–]+\])*/, with: "")
            .replacing(/\s*\[[\d,\s\-–]*$/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
