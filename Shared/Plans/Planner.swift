import EventKit
import Foundation

/// Puts things from your notes into Calendar and Reminders.
///
/// Calendar is asked only for permission to add events, never to read them. Reminders has no such option,
/// so it asks for full access.
enum Planner {
    enum Problem: LocalizedError {
        case notAllowed(Kind)
        case noList(Kind)

        var errorDescription: String? {
            switch self {
            case .notAllowed(.calendar): String(localized: "Thoughts isn't allowed to add to Calendar. Turn it on in System Settings › Privacy & Security › Calendars.")
            case .notAllowed(.reminders): String(localized: "Thoughts isn't allowed to add to Reminders. Turn it on in System Settings › Privacy & Security › Reminders.")
            case .noList(.calendar): String(localized: "There's no calendar to add this to.")
            case .noList(.reminders): String(localized: "There's no Reminders list to add this to.")
            }
        }
    }

    enum Kind { case calendar, reminders }

    /// One store for the whole app, as EventKit recommends.
    static let store = EKEventStore()

    static func isAllowed(_ kind: Kind) -> Bool {
        switch kind {
        case .calendar: [.writeOnly, .fullAccess].contains(EKEventStore.authorizationStatus(for: .event))
        case .reminders: EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        }
    }

    static func isDenied(_ kind: Kind) -> Bool {
        let status = EKEventStore.authorizationStatus(for: kind == .calendar ? .event : .reminder)
        return status == .denied || status == .restricted
    }

    /// Shows the system prompt the first time. Afterwards it reports what was decided.
    @discardableResult
    static func requestAccess(to kind: Kind) async -> Bool {
        if isAllowed(kind) { return true }
        do {
            switch kind {
            case .calendar: return try await store.requestWriteOnlyAccessToEvents()
            case .reminders: return try await store.requestFullAccessToReminders()
            }
        } catch {
            return false
        }
    }

    static func addReminder(_ title: String, notes: String? = nil, due: Date? = nil) async throws {
        guard await requestAccess(to: .reminders) else { throw Problem.notAllowed(.reminders) }
        guard let list = store.defaultCalendarForNewReminders() else { throw Problem.noList(.reminders) }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.notes = notes
        reminder.calendar = list
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        }
        try store.save(reminder, commit: true)
    }

    static func addEvent(_ title: String, notes: String? = nil, start: Date, duration: TimeInterval = 3600) async throws {
        guard await requestAccess(to: .calendar) else { throw Problem.notAllowed(.calendar) }
        guard let calendar = store.defaultCalendarForNewEvents else { throw Problem.noList(.calendar) }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.notes = notes
        event.calendar = calendar
        event.startDate = start
        event.endDate = start.addingTimeInterval(duration)
        try store.save(event, span: .thisEvent, commit: true)
    }

    /// The first date mentioned in the text, such as "Friday at 3pm". Otherwise tomorrow at nine.
    static func suggestedDate(in text: String, now: Date = .now) -> Date {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        if let found = detector?.firstMatch(in: text, range: range)?.date, found > now { return found }
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        return Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }
}
