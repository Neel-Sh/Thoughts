import Foundation
import SwiftData

/// Something the voice did in the app, shown on screen so it can be checked and taken back.
struct NoteAction: Identifiable {
    let id = UUID()
    var title: String
    var detail: String
    var symbol: String
    var note: Note?
    var undo: () -> Void
    var isUndone = false
}

/// What the voice can do in the app. The tools are described to the model in `backend/functions/src/voice.ts`;
/// names and fields must match.
final class NoteTools {
    struct Outcome {
        /// JSON for the model to read.
        var output: String
        var endsConversation = false
    }

    private struct Arguments: Decodable {
        var query: String?
        var note: String?
        var title: String?
        var body: String?
        var append: String?
        var pinned: Bool?
        var theme: String?
        var mood: String?
        var text: String?
        var item: String?
        var done: Bool?
    }

    private struct Problem: Error { var message: String }

    private static let moods: [String: Mood] = ["low": .low, "uneasy": .uneasy, "steady": .steady, "good": .good, "bright": .bright]

    private let context: ModelContext
    private let onAction: (NoteAction) -> Void
    private let onUndo: () -> String?
    private let onOpen: (Note) -> Void
    private let confirmDeletion: (Note) async -> Bool
    private let onWillDelete: (Note) async -> Void

    /// Short references are easier for a model to repeat correctly than long identifiers.
    private var notes: [String: Note] = [:]
    private var items: [String: ActionItem] = [:]
    /// Notes used since the last reply, kept as its sources.
    private var usedNotes: [UUID] = []

    init(
        context: ModelContext, onAction: @escaping (NoteAction) -> Void, onUndo: @escaping () -> String?,
        onOpen: @escaping (Note) -> Void, confirmDeletion: @escaping (Note) async -> Bool, onWillDelete: @escaping (Note) async -> Void
    ) {
        self.context = context
        self.onAction = onAction
        self.onUndo = onUndo
        self.onOpen = onOpen
        self.confirmDeletion = confirmDeletion
        self.onWillDelete = onWillDelete
    }

    func takeUsedNotes() -> [UUID] {
        defer { usedNotes = [] }
        return usedNotes
    }

    func run(_ name: String, arguments: String) async -> Outcome {
        do {
            guard let arguments = try? JSONDecoder().decode(Arguments.self, from: Data(arguments.utf8)) else {
                throw Problem(message: "The arguments couldn't be read.")
            }
            switch name {
            case "search_notes": return outcome(search(arguments.query ?? ""))
            case "read_note": return outcome(try read(arguments))
            case "create_note": return outcome(try create(arguments))
            case "edit_note": return outcome(try edit(arguments))
            case "delete_note": return outcome(try await delete(arguments))
            case "open_note":
                let note = try note(arguments.note)
                onOpen(note)
                return outcome(["status": "open on screen"])
            case "list_loose_ends": return outcome(looseEnds())
            case "add_loose_end": return outcome(try addLooseEnd(arguments))
            case "set_loose_end_done": return outcome(try setDone(arguments))
            case "undo":
                guard let undone = onUndo() else { throw Problem(message: "There is nothing to undo.") }
                return outcome(["status": "undone", "what": undone])
            case "end_conversation":
                var ending = outcome(["status": "ending"])
                ending.endsConversation = true
                return ending
            default: throw Problem(message: "This version of the app can't do that.")
            }
        } catch {
            return outcome(["error": (error as? Problem)?.message ?? "That didn't work."])
        }
    }

    // MARK: Reading

    private func search(_ query: String) -> [String: Any] {
        let all = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let found = NoteSearch.context(for: query, in: all, limit: 8)
        return ["notes_in_app": all.count, "notes": found.map { summary(of: $0, bodyLimit: 500) }]
    }

    private func read(_ arguments: Arguments) throws -> [String: Any] {
        let note = try note(arguments.note)
        usedNotes.append(note.id)
        return summary(of: note, bodyLimit: 12_000)
    }

    private func summary(of note: Note, bodyLimit: Int) -> [String: Any] {
        var result: [String: Any] = [
            "note": reference(to: note), "title": note.displayTitle, "body": String(note.body.prefix(bodyLimit)),
            "date": note.createdAt.formatted(date: .complete, time: .shortened),
        ]
        if note.body.count > bodyLimit { result["is_shortened"] = true }
        if note.isPinned { result["pinned"] = true }
        if let theme = note.theme { result["theme"] = theme.rawValue }
        if let mood = Self.moods.first(where: { $0.value == note.mood }) { result["mood"] = mood.key }
        return result
    }

    private func looseEnds() -> [String: Any] {
        let open = FetchDescriptor<ActionItem>(predicate: #Predicate { !$0.isDone }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        let found = ((try? context.fetch(open)) ?? []).prefix(30)
        return ["loose_ends": found.map { item in
            var result: [String: Any] = ["item": reference(to: item), "text": item.text]
            if let note = item.note { result["from_note"] = note.displayTitle }
            return result
        }]
    }

    // MARK: Changing

    private func create(_ arguments: Arguments) throws -> [String: Any] {
        let body = try words(arguments.body, "The note is empty.")
        let title = arguments.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note = Note(title: title, body: body, source: .voice)
        context.insert(note)
        try context.save()
        analyze(note)
        usedNotes.append(note.id)
        onAction(NoteAction(
            title: String(localized: "New note"), detail: note.displayTitle, symbol: "square.and.pencil", note: note,
            undo: { [weak self] in
                Task {
                    await self?.onWillDelete(note)
                    self?.remove(note)
                }
            }
        ))
        return ["status": "saved", "note": reference(to: note)]
    }

    private func edit(_ arguments: Arguments) throws -> [String: Any] {
        let note = try note(arguments.note)
        let (title, body, isPinned) = (note.title, note.body, note.isPinned)
        let (theme, mood) = (note.theme, note.mood)
        let (titleIsManual, themeIsManual, moodIsManual) = (note.titleIsManual, note.themeIsManual, note.moodIsManual)

        // Checked before anything changes, so a bad request can't leave a note half edited.
        let newTheme = try arguments.theme.map { name in
            guard let theme = Theme(rawValue: name) else { throw Problem(message: "There is no such theme.") }
            return theme
        }
        let newMood = try arguments.mood.map { name in
            guard let mood = Self.moods[name] else { throw Problem(message: "There is no such mood.") }
            return mood
        }
        let newBody = try arguments.body.map { try words($0, "The text can't be empty. To remove the note, delete it.") }

        if let newBody { note.body = newBody }
        if let addition = arguments.append?.trimmingCharacters(in: .whitespacesAndNewlines), !addition.isEmpty {
            note.body += (note.body.isEmpty ? "" : "\n\n") + addition
        }
        if let newTitle = arguments.title?.trimmingCharacters(in: .whitespacesAndNewlines), !newTitle.isEmpty {
            note.title = newTitle
            note.titleIsManual = true
        }
        if let pinned = arguments.pinned { note.isPinned = pinned }
        if let newTheme { (note.theme, note.themeIsManual) = (newTheme, true) }
        if let newMood { (note.mood, note.moodIsManual) = (newMood, true) }

        let hasNewWords = note.body != body
        if hasNewWords || note.title != title { note.updatedAt = .now }
        try context.save()
        if hasNewWords { analyze(note) }
        usedNotes.append(note.id)

        let label = if hasNewWords || note.title != title {
            String(localized: "Edited")
        } else if note.isPinned != isPinned {
            note.isPinned ? String(localized: "Pinned") : String(localized: "Unpinned")
        } else {
            String(localized: "Updated")
        }
        onAction(NoteAction(title: label, detail: note.displayTitle, symbol: "pencil", note: note, undo: { [weak self] in
            guard let self, note.modelContext != nil, !note.isDeleted else { return }
            (note.title, note.body, note.isPinned) = (title, body, isPinned)
            (note.theme, note.mood) = (theme, mood)
            (note.titleIsManual, note.themeIsManual, note.moodIsManual) = (titleIsManual, themeIsManual, moodIsManual)
            try? self.context.save()
            if hasNewWords { self.analyze(note) }
        }))
        return ["status": "saved", "note": reference(to: note)]
    }

    private func delete(_ arguments: Arguments) async throws -> [String: Any] {
        let note = try note(arguments.note)
        guard await confirmDeletion(note) else { return ["status": "kept", "reason": "The person didn't confirm."] }
        await onWillDelete(note)
        remove(note)
        return ["status": "deleted"]
    }

    private func addLooseEnd(_ arguments: Arguments) throws -> [String: Any] {
        let item = ActionItem(order: 0, text: try words(arguments.text, "There is nothing to add."))
        context.insert(item)
        try context.save()
        onAction(NoteAction(title: String(localized: "Loose end added"), detail: item.text, symbol: "checklist", undo: { [context] in
            guard item.modelContext != nil, !item.isDeleted else { return }
            context.delete(item)
            try? context.save()
        }))
        return ["status": "added", "item": reference(to: item)]
    }

    private func setDone(_ arguments: Arguments) throws -> [String: Any] {
        guard let item = arguments.item.flatMap({ items[$0] }), item.modelContext != nil, !item.isDeleted else {
            throw Problem(message: "There is no such item. List the loose ends first.")
        }
        guard let done = arguments.done else { throw Problem(message: "Say whether it is done.") }
        let before = item.isDone
        item.isDone = done
        try context.save()
        onAction(NoteAction(
            title: done ? String(localized: "Done") : String(localized: "Not done"), detail: item.text,
            symbol: done ? "checkmark.circle" : "circle", undo: { [context] in
                guard item.modelContext != nil, !item.isDeleted else { return }
                item.isDone = before
                try? context.save()
            }
        ))
        return ["status": "saved"]
    }

    // MARK: Helpers

    private func remove(_ note: Note) {
        guard note.modelContext != nil, !note.isDeleted else { return }
        notes = notes.filter { $0.value !== note }
        usedNotes.removeAll { $0 == note.id }
        context.delete(note)
        try? context.save()
    }

    private func analyze(_ note: Note) { Task { await NoteProcessor.process(note) } }

    private func note(_ reference: String?) throws -> Note {
        guard let note = reference.flatMap({ notes[$0] }), note.modelContext != nil, !note.isDeleted else {
            throw Problem(message: "There is no such note. Search for it first.")
        }
        return note
    }

    private func words(_ text: String?, _ problem: String) throws -> String {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { throw Problem(message: problem) }
        return text
    }

    private func reference(to note: Note) -> String {
        if let known = notes.first(where: { $0.value === note }) { return known.key }
        nextReference += 1
        notes["n\(nextReference)"] = note
        return "n\(nextReference)"
    }

    private func reference(to item: ActionItem) -> String {
        if let known = items.first(where: { $0.value === item }) { return known.key }
        nextReference += 1
        items["t\(nextReference)"] = item
        return "t\(nextReference)"
    }

    /// Only counts up, so the reference of a deleted note never comes to mean another one.
    private var nextReference = 0

    private func outcome(_ value: [String: Any]) -> Outcome {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys)) ?? Data("{}".utf8)
        return Outcome(output: String(decoding: data, as: UTF8.self))
    }
}
