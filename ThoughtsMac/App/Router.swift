import Observation
import SwiftUI

/// Where the main window is, and what it has open. Menus, the menu bar and the quick thought panel all steer it.
@Observable
final class Router {
    enum Destination: String, CaseIterable, Identifiable {
        case today, notes, timeline, ask, talk

        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .today: "Today"
            case .notes: "Notes"
            case .timeline: "Timeline"
            case .ask: "Ask"
            case .talk: "Talk"
            }
        }

        var symbol: String {
            switch self {
            case .today: "sun.max"
            case .notes: "text.page"
            case .timeline: "clock"
            case .ask: "text.bubble"
            case .talk: "waveform"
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
    /// Words to put in the search field when it opens, such as a topic picked in the sidebar.
    var pendingSearch: String?
    /// The topic picked in the sidebar, while Notes shows it.
    var topic: String?
    /// The conversation open in Ask. Nil is a new, empty one.
    var chatID: UUID?

    func show(_ destination: Destination) {
        self.destination = destination
        topic = nil
    }

    func openChat(_ id: UUID?) {
        chatID = id
        askPath = []
        show(.ask)
    }

    func show(topic: String) {
        search(for: topic)
        self.topic = topic
    }

    /// Opens a note in Notes, where it can be edited beside the others.
    func open(_ note: Note, focus: Bool = false) {
        if focus { noteToFocus = note.id }
        selectedNoteID = note.id
        show(.notes)
    }

    func ask(about note: Note) {
        focusedNote = note
        askPath = []
        destination = .ask
    }

    func search(for text: String? = nil) {
        isFocusMode = false
        show(.notes)
        pendingSearch = text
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
