import AppKit
import SwiftUI

/// Menu items that send a note or a loose end to Reminders or Calendar.
struct PlanMenuItems: View {
    let title: String
    var details: String?

    var body: some View {
        Button("Add to Reminders", systemImage: "checklist") {
            PlanActions.run { try await Planner.addReminder(title, notes: details) }
        }
        Button("Add to Calendar", systemImage: "calendar.badge.plus") {
            PlanActions.run {
                try await Planner.addEvent(title, notes: details, start: Planner.suggestedDate(in: [title, details ?? ""].joined(separator: " ")))
            }
        }
    }
}

enum PlanActions {
    /// Only a failure needs saying. Success shows up in Reminders or Calendar.
    static func run(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch {
                let alert = NSAlert()
                alert.messageText = String(localized: "Couldn't add that")
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }
}

extension Note {
    /// A short title for a reminder or event: the note's first line.
    var planTitle: String {
        let firstLine = body.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? String(localized: "Thought") : String(trimmed.prefix(120))
    }
}
