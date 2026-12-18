import Foundation

/// What to call the person, asked during setup and kept on this device.
enum Greeting {
    static let nameKey = "userName"

    /// "Good morning, Sam", or just "Good morning" before a name is given.
    static func text(name: String?, at date: Date = .now) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let part = switch hour {
        case 5..<12: String(localized: "Good morning")
        case 12..<17: String(localized: "Good afternoon")
        case 17..<22: String(localized: "Good evening")
        default: String(localized: "Hello")
        }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? part : "\(part), \(trimmed)"
    }
}
