import Observation
import SwiftUI

/// Where the main window is, and what it has open. Menus, the menu bar and the quick thought panel all steer it.
@Observable
final class Router {
    enum Destination: String, CaseIterable, Identifiable {
        case today, notes, timeline, ask

        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .today: "Today"
            case .notes: "Notes"
            case .timeline: "Timeline"
            case .ask: "Ask"
            }
        }

        var symbol: String {
            switch self {
            case .today: "sun.max"
            case .notes: "text.page"
            case .timeline: "clock"
            case .ask: "text.bubble"
            }
        }
    }

    var destination: Destination = .today
    /// The note open beside the list in Notes.
    var selectedNoteID: UUID?
    /// Notes opened on top of the other screens.
    var todayPath: [Note] = []
    var timelinePath: [Note] = []
    var askPath: [Note] = []
    /// The note the next question is about, when chat was opened from one.
    var focusedNote: Note?
    /// A new note that should take the cursor as soon as it's on screen.
    var noteToFocus: UUID?
    /// Waiting for a yes before it's deleted.
    var noteToDelete: Note?
    /// Just the page: the sidebar and the list step aside.
    var isFocusMode = false
    /// Goes up each time someone asks to search, so the field takes the cursor.
    var searchRequests = 0

    func show(_ destination: Destination) {
        self.destination = destination
    }

    /// Opens a note in Notes, where it can be edited beside the others.
    func open(_ note: Note, focus: Bool = false) {
        if focus { noteToFocus = note.id }
        selectedNoteID = note.id
        destination = .notes
    }

    func ask(about note: Note) {
        focusedNote = note
        askPath = []
        destination = .ask
    }

    func search() {
        isFocusMode = false
        destination = .notes
        searchRequests += 1
    }

    /// Steps away from a note that is about to go.
    func forget(_ note: Note) {
        if selectedNoteID == note.id { selectedNoteID = nil }
        if focusedNote?.id == note.id { focusedNote = nil }
        todayPath.removeAll { $0.id == note.id }
        timelinePath.removeAll { $0.id == note.id }
        askPath.removeAll { $0.id == note.id }
    }
}
