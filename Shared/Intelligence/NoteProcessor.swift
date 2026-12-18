import Foundation
import SwiftData

/// Fills in what the app knows about a note after it is written or changed.
enum NoteProcessor {
    static func process(_ note: Note) async {
        let text = [note.title, note.body].filter { !$0.isEmpty }.joined(separator: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let body = note.body.isEmpty ? note.title : note.body

        let embedding = await Task.detached { Embedder.embed(text) }.value
        let insight = await Task.detached { await NoteAnalyzer.analyze(body) }.value

        // The note may have been deleted while we were reading it.
        guard note.modelContext != nil, !note.isDeleted else { return }
        note.embedding = embedding
        note.topics = insight.topics
        if !note.themeIsManual { note.theme = insight.theme }
        if !note.moodIsManual { note.mood = insight.mood }
        if !note.titleIsManual { note.title = insight.title }
        merge(insight.actionItems, into: note)
        try? note.modelContext?.save()
    }

    /// Keeps finished items, adds new ones, and drops unfinished ones the note no longer mentions.
    private static func merge(_ texts: [String], into note: Note) {
        let wanted = Set(texts.map { $0.lowercased() })
        let existing = note.sortedActionItems
        for item in existing where !item.isDone && !wanted.contains(item.text.lowercased()) {
            note.modelContext?.delete(item)
        }
        let known = Set(existing.map { $0.text.lowercased() })
        for (index, text) in texts.enumerated() where !known.contains(text.lowercased()) {
            let item = ActionItem(order: index, text: text, createdAt: note.createdAt)
            item.note = note
            note.modelContext?.insert(item)
        }
    }
}
