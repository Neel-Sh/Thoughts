import Foundation

/// Picks one older note a day that connects to what's on your mind now.
enum Resurfacer {
    struct Pick {
        let note: Note
        /// The recent note it connects to, when there is one.
        let connection: Note?
    }

    /// Today's memory. Once a connected note has been chosen it stays until tomorrow, even as new notes arrive.
    static func todaysPick(from notes: [Note], defaults: UserDefaults = .standard) -> Pick? {
        let today = Calendar.current.startOfDay(for: .now).timeIntervalSince1970
        if defaults.double(forKey: "memoryDay") == today,
           let note = notes.first(where: { $0.id.uuidString == defaults.string(forKey: "memoryNote") }),
           let connection = notes.first(where: { $0.id.uuidString == defaults.string(forKey: "memoryConnection") }) {
            return Pick(note: note, connection: connection)
        }
        // Wait until every note has been read, so the choice is made from all of them.
        let pick = pick(from: notes)
        if let pick, let connection = pick.connection, notes.allSatisfy({ $0.embeddingKind != nil || $0.body.isEmpty }) {
            defaults.set(today, forKey: "memoryDay")
            defaults.set(pick.note.id.uuidString, forKey: "memoryNote")
            defaults.set(connection.id.uuidString, forKey: "memoryConnection")
        }
        return pick
    }

    static func pick(from notes: [Note], now: Date = .now, calendar: Calendar = .current) -> Pick? {
        let oldEnough = calendar.date(byAdding: .day, value: -7, to: now)!
        let recentStart = calendar.date(byAdding: .day, value: -4, to: now)!
        let older = notes.filter { $0.createdAt < oldEnough && !$0.body.isEmpty }
        guard !older.isEmpty else { return nil }

        let recent = notes.filter { $0.createdAt >= recentStart }
        var pairs: [(old: Note, recent: Note, score: Float)] = []
        for old in older {
            guard let embedding = old.embedding else { continue }
            for note in recent {
                guard let other = note.embedding, let similarity = embedding.similarity(to: other) else { continue }
                let score = similarity + (old.theme != nil && old.theme == note.theme ? 0.1 : 0)
                if score >= Embedder.relatedThreshold(for: embedding.kind) { pairs.append((old, note, score)) }
            }
        }

        // Rotate through the best few by day, so the same pair doesn't come back every morning.
        let day = calendar.ordinality(of: .day, in: .era, for: now) ?? 0
        if !pairs.isEmpty {
            var seen = Set<UUID>()
            let best = pairs.sorted { $0.score > $1.score }.filter { seen.insert($0.old.id).inserted }.prefix(5)
            let choice = best[day % best.count]
            return Pick(note: choice.old, connection: choice.recent)
        }
        let sorted = older.sorted { $0.createdAt < $1.createdAt }
        return Pick(note: sorted[day % sorted.count], connection: nil)
    }
}
