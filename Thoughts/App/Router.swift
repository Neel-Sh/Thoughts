import Observation
import SwiftUI

@Observable
final class Router {
    enum Destination: Hashable { case today, notes, timeline, ask }

    var tab: Destination = .today
    /// The note the next question is about, when chat was opened from one.
    var focusedNote: Note?

    func ask(about note: Note) {
        focusedNote = note
        tab = .ask
    }
}
