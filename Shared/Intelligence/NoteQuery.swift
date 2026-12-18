import Foundation

/// A question split into what it asks about and when, so "what was I worried about in October?" looks in October.
nonisolated struct NoteQuery: Sendable {
    let text: String
    let dates: DateInterval?
    let moods: Set<Mood>
    let words: [String]

    init(_ text: String, now: Date = .now, calendar: Calendar = .current) {
        self.text = text
        let lowered = text.lowercased()
        let match = Self.dates(in: lowered, now: now, calendar: calendar)
        dates = match?.interval
        moods = Self.moods(in: lowered)
        let remainder = match.map { lowered.replacingOccurrences(of: $0.phrase, with: " ") } ?? lowered
        words = LanguageTools.contentLemmas(in: remainder)
    }

    private static func moods(in text: String) -> Set<Mood> {
        if text.contains(/\b(worr|anxi|stress|afraid|scared|nervous|overwhelm|upset|struggl)/) { return [.low, .uneasy] }
        if text.contains(/\b(sad|down about|unhappy|hard time)/) { return [.low, .uneasy] }
        if text.contains(/\b(happy|excited|proud|grateful|thankful|enjoy|good about)/) { return [.good, .bright] }
        return []
    }

    private static func dates(in text: String, now: Date, calendar: Calendar) -> (interval: DateInterval, phrase: String)? {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        func daysAgo(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: today)! }

        func period(_ component: Calendar.Component, offset: Int) -> DateInterval? {
            calendar.date(byAdding: component, value: offset, to: now).flatMap { calendar.dateInterval(of: component, for: $0) }
        }

        let phrases: [(String, DateInterval?)] = [
            ("yesterday", DateInterval(start: daysAgo(1), end: today)),
            ("today", DateInterval(start: today, end: tomorrow)),
            ("this week", period(.weekOfYear, offset: 0)),
            ("last week", period(.weekOfYear, offset: -1)),
            ("this month", period(.month, offset: 0)),
            ("last month", period(.month, offset: -1)),
            ("this year", period(.year, offset: 0)),
            ("last year", period(.year, offset: -1)),
            ("recently", DateInterval(start: daysAgo(14), end: tomorrow)),
            ("lately", DateInterval(start: daysAgo(14), end: tomorrow)),
        ]
        for (phrase, interval) in phrases where text.contains(phrase) {
            if let interval { return (interval, phrase) }
        }

        // "in October", "last October", "October 2025". A bare "may" or "march" is usually a verb, so a lead-in is required.
        let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        for (index, name) in months.enumerated() {
            let pattern = try? Regex("\\b(?:(?:in|last|during|since|around|of|from) \(name)(?: (\\d{4}))?|\(name) (\\d{4}))\\b")
            guard let pattern, let match = text.firstMatch(of: pattern) else { continue }
            let matched = String(text[match.range])
            var year = matched.split(separator: " ").last.flatMap { Int($0) }
            if year == nil {
                let current = calendar.dateComponents([.year, .month], from: now)
                year = index + 1 > current.month! ? current.year! - 1 : current.year!
            }
            guard let start = calendar.date(from: DateComponents(year: year, month: index + 1, day: 1)),
                  let interval = calendar.dateInterval(of: .month, for: start) else { continue }
            if matched.hasPrefix("since") { return (DateInterval(start: start, end: max(start, tomorrow)), matched) }
            return (interval, matched)
        }
        return nil
    }
}
