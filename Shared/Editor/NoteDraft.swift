import Foundation
import Observation
import SwiftData

/// What's being typed, held apart from the saved note until there's a pause.
@Observable
final class NoteDraft {
    var text: NoteText
    /// Counts the times the text was replaced by something other than typing.
    private(set) var revision = 0
    @ObservationIgnored private let note: Note
    @ObservationIgnored private var saved: NoteText
    @ObservationIgnored private var isDiscarded = false

    init(note: Note) {
        let text = note.richBody
        self.note = note
        self.text = text
        saved = text
    }

    func save() {
        guard text != saved, !isDiscarded, note.modelContext != nil, !note.isDeleted else { return }
        saved = text
        note.richBody = text
        // Written to disk now, so closing the app right after typing loses nothing.
        try? note.modelContext?.save()
    }

    func discard() { isDiscarded = true }

    func reloadIfChangedElsewhere() {
        guard note.body != saved.text else { return }
        text = note.richBody
        saved = text
        revision += 1
    }
}
