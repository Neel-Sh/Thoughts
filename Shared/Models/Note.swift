import Foundation
import SwiftData

@Model
final class Note {
    var id: UUID = UUID()
    var title: String = ""
    var body: String = ""
    /// Bold, highlights, headings and so on, kept beside the plain words. Read it through `richBody`.
    var formattingData: Data?
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var isPinned: Bool = false

    var sourceRaw: String = NoteSource.typed.rawValue
    var themeRaw: String?
    var moodRaw: Int?
    var topics: [String] = []
    /// Set once someone picks a theme or mood by hand, so analysis never overwrites their choice.
    var themeIsManual: Bool = false
    var moodIsManual: Bool = false
    var titleIsManual: Bool = false

    /// The untouched words from a voice note, kept when the body has been tidied.
    var originalTranscript: String?

    /// Meaning of the note as a vector, plus which embedder made it. Vectors from different embedders don't compare.
    var embeddingData: Data?
    var embeddingKind: String?

    @Relationship(deleteRule: .cascade, inverse: \Attachment.note)
    var attachments: [Attachment]? = []

    @Relationship(deleteRule: .cascade, inverse: \ActionItem.note)
    var actionItems: [ActionItem]? = []

    init(title: String = "", body: String = "", createdAt: Date = .now, source: NoteSource = .typed) {
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.sourceRaw = source.rawValue
        self.titleIsManual = !title.isEmpty
    }

    var source: NoteSource { NoteSource(rawValue: sourceRaw) ?? .typed }

    var theme: Theme? {
        get { themeRaw.flatMap(Theme.init(rawValue:)) }
        set { themeRaw = newValue?.rawValue }
    }

    var mood: Mood? {
        get { moodRaw.flatMap(Mood.init(rawValue:)) }
        set { moodRaw = newValue?.rawValue }
    }

    var embedding: Embedding? {
        get {
            guard let embeddingData, let embeddingKind else { return nil }
            return Embedding(data: embeddingData, kind: embeddingKind)
        }
        set {
            embeddingData = newValue?.data
            embeddingKind = newValue?.kind
        }
    }

    /// The body with its formatting. Words added without formatting, by voice or a scan, are read for structure.
    var richBody: NoteText {
        get {
            let joinsWrappedLines = source == .scan || source == .photo
            guard let formattingData, let saved = try? JSONDecoder().decode(NoteText.self, from: formattingData) else {
                return NoteTextReader.read(body, joinsWrappedLines: joinsWrappedLines)
            }
            if saved.text == body { return saved }
            // Something was added to the end, so what came before keeps its look.
            if !saved.text.isEmpty, body.hasPrefix(saved.text + "\n") {
                var result = saved
                result.append(NoteTextReader.read(String(body.dropFirst(saved.text.count)), joinsWrappedLines: joinsWrappedLines))
                return result
            }
            return NoteTextReader.read(body, joinsWrappedLines: joinsWrappedLines)
        }
        set {
            body = newValue.text
            formattingData = try? JSONEncoder().encode(newValue)
        }
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        let firstLine = NoteText(text: body).plainLines.first ?? ""
        return firstLine.isEmpty ? String(localized: "Untitled thought") : String(firstLine.prefix(80))
    }

    /// Body text for rows, without repeating the line already used as the title.
    var preview: String {
        var lines = NoteText(text: body).plainLines
        if let first = lines.first, title.isEmpty || first.trimmingCharacters(in: .whitespaces) == title { lines.removeFirst() }
        return lines.joined(separator: " ").replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
    }

    var isBlank: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (attachments ?? []).isEmpty
    }

    var sortedAttachments: [Attachment] { (attachments ?? []).sorted { $0.order < $1.order } }
    var sortedActionItems: [ActionItem] { (actionItems ?? []).sorted { $0.order < $1.order } }
}

@Model
final class Attachment {
    var id: UUID = UUID()
    var order: Int = 0
    var filename: String = ""
    var typeIdentifier: String = "public.data"
    @Attribute(.externalStorage) var data: Data = Data()
    var note: Note?

    init(order: Int, filename: String, typeIdentifier: String, data: Data) {
        self.order = order
        self.filename = filename
        self.typeIdentifier = typeIdentifier
        self.data = data
    }
}

@Model
final class ActionItem {
    var id: UUID = UUID()
    var order: Int = 0
    var text: String = ""
    var isDone: Bool = false
    var createdAt: Date = Date.now
    var note: Note?

    init(order: Int, text: String, createdAt: Date = .now) {
        self.order = order
        self.text = text
        self.createdAt = createdAt
    }
}

@Model
final class ChatMessage {
    var id: UUID = UUID()
    var isFromUser: Bool = true
    var text: String = ""
    var createdAt: Date = Date.now
    /// Notes the reply drew on.
    var noteIDs: [UUID] = []
    /// Which assistant answered, for the caption under a reply.
    var providerName: String?
    /// The conversation it belongs to. Nil until a chat screen files it.
    var chatID: UUID?

    init(isFromUser: Bool, text: String, noteIDs: [UUID] = [], providerName: String? = nil) {
        self.isFromUser = isFromUser
        self.text = text
        self.noteIDs = noteIDs
        self.providerName = providerName
    }
}

/// One conversation in Ask. Its messages point back to it by `ChatMessage.chatID`.
@Model
final class Chat {
    var id: UUID = UUID()
    var title: String = ""
    var createdAt: Date = Date.now
    /// Moves to the top of the sidebar whenever something is said.
    var updatedAt: Date = Date.now
    var isPinned: Bool = false

    init(title: String) {
        self.title = title
    }

    /// The first question, short enough for one line of the sidebar.
    static func title(for question: String) -> String {
        let line = question.split(whereSeparator: \.isNewline).first.map(String.init) ?? question
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 48 ? String(trimmed.prefix(47)) + "…" : trimmed
    }
}
