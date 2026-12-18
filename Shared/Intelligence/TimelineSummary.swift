import Foundation

/// Twelve weeks of notes, counted by theme and averaged by mood.
struct TimelineSummary {
    struct ThemeCount: Identifiable {
        let week: Date
        let theme: Theme
        let count: Int
        /// Rows run top to bottom in theme order.
        var row: Int { -Theme.allCases.firstIndex(of: theme)! }
        var id: String { "\(theme.rawValue)-\(week.timeIntervalSince1970)" }
    }

    struct WeekMood: Identifiable {
        let week: Date
        let average: Double
        var id: Date { week }
    }

    let weeks: [Date]
    let counts: [ThemeCount]
    let moods: [WeekMood]
    let latestWeek: Date
    private let notesByWeek: [Date: [Note]]

    init(notes: [Note], now: Date = .now, calendar: Calendar = .current) {
        func start(of date: Date) -> Date { calendar.dateInterval(of: .weekOfYear, for: date)!.start }
        let thisWeek = start(of: now)
        weeks = (0..<12).reversed().map { calendar.date(byAdding: .weekOfYear, value: -$0, to: thisWeek)! }
        let grouped = Dictionary(grouping: notes) { start(of: $0.createdAt) }
        notesByWeek = grouped
        counts = weeks.flatMap { week in
            Dictionary(grouping: (grouped[week] ?? []).compactMap(\.theme), by: \.self)
                .map { ThemeCount(week: week, theme: $0.key, count: $0.value.count) }
        }
        moods = weeks.compactMap { week in
            let values = (grouped[week] ?? []).compactMap { $0.mood?.rawValue }
            return values.isEmpty ? nil : WeekMood(week: week, average: Double(values.reduce(0, +)) / Double(values.count))
        }
        latestWeek = weeks.last { grouped[$0] != nil } ?? thisWeek
    }

    func notes(in week: Date) -> [Note] { notesByWeek[week] ?? [] }

    func week(nearest date: Date) -> Date {
        weeks.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) } ?? latestWeek
    }

    /// Half a week of room on each side, shared by both charts so their columns line up.
    var domain: ClosedRange<Date> { weeks.first!.addingTimeInterval(-302_400)...weeks.last!.addingTimeInterval(345_600) }
}
