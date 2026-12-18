import Foundation
import SwiftUI

/// Notes bucketed by how long ago they were written.
struct NoteGroup: Identifiable {
    let id: String
    let title: LocalizedStringKey
    var notes: [Note]

    static func groups(for notes: [Note], now: Date = .now, calendar: Calendar = .current) -> [NoteGroup] {
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now))!
        var groups: [NoteGroup] = []
        for note in notes {
            let name = if calendar.isDate(note.createdAt, inSameDayAs: now) {
                String(localized: "Today")
            } else if note.createdAt >= weekAgo {
                String(localized: "Last 7 days")
            } else {
                note.createdAt.formatted(.dateTime.month(.wide).year())
            }
            if groups.last?.id == name { groups[groups.count - 1].notes.append(note) } else {
                groups.append(NoteGroup(id: name, title: "\(name)", notes: [note]))
            }
        }
        return groups
    }
}
