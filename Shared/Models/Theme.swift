import Foundation

/// What a thought is about. The order is fixed: the timeline relies on it, and each theme keeps its color everywhere.
nonisolated enum Theme: String, CaseIterable, Codable, Identifiable, Sendable {
    case work, people, health, money, feelings, life, ideas, learning

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .work: "Work"
        case .people: "People"
        case .health: "Health"
        case .money: "Money"
        case .feelings: "Feelings"
        case .life: "Life"
        case .ideas: "Ideas"
        case .learning: "Learning"
        }
    }

    var symbol: String {
        switch self {
        case .work: "briefcase"
        case .people: "person.2"
        case .health: "figure.walk"
        case .money: "banknote"
        case .feelings: "heart"
        case .life: "leaf"
        case .ideas: "lightbulb"
        case .learning: "book"
        }
    }

    /// Lemmas that point at a theme when no language model is available.
    var cueWords: Set<String> {
        switch self {
        case .work: ["work", "project", "meeting", "deadline", "client", "launch", "team", "office", "manager", "ship", "roadmap", "customer", "presentation", "design", "release", "hire", "job", "career"]
        case .people: ["friend", "mom", "dad", "family", "brother", "sister", "birthday", "dinner", "call", "wedding", "partner", "kid", "grandma", "visit", "party", "together"]
        case .health: ["run", "sleep", "doctor", "gym", "workout", "eat", "knee", "walk", "stretch", "yoga", "headache", "medicine", "water", "health", "exercise", "tired", "dentist"]
        case .money: ["money", "budget", "rent", "pay", "save", "invoice", "price", "cost", "tax", "bank", "expense", "buy", "subscription", "salary", "invest"]
        case .feelings: ["feel", "worry", "anxious", "happy", "sad", "afraid", "grateful", "stress", "calm", "angry", "lonely", "proud", "overwhelm", "nervous", "miss", "love"]
        case .life: ["home", "trip", "travel", "train", "hotel", "flight", "weekend", "soup", "house", "kitchen", "garden", "clean", "cook", "recipe", "plant", "apartment", "furniture", "laundry", "grocery", "repair", "paint", "room", "shelf"]
        case .ideas: ["idea", "imagine", "app", "build", "invent", "concept", "maybe", "create", "story", "sketch", "experiment", "prototype", "explore", "possibility"]
        case .learning: ["learn", "book", "read", "study", "course", "lecture", "chapter", "class", "research", "article", "practice", "language", "exam", "theory", "history", "podcast"]
        }
    }
}

/// How a thought sounds, from low to bright.
nonisolated enum Mood: Int, CaseIterable, Codable, Identifiable, Sendable {
    case low = -2, uneasy = -1, steady = 0, good = 1, bright = 2

    var id: Int { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .low: "Low"
        case .uneasy: "Uneasy"
        case .steady: "Steady"
        case .good: "Good"
        case .bright: "Bright"
        }
    }

    var symbol: String {
        switch self {
        case .low: "cloud.rain"
        case .uneasy: "wind"
        case .steady: "circle"
        case .good: "sun.horizon"
        case .bright: "sun.max"
        }
    }
}

/// How a thought got into the app.
nonisolated enum NoteSource: String, Codable, Sendable {
    case typed, voice, scan, photo, file

    var title: LocalizedStringResource {
        switch self {
        case .typed: "Typed"
        case .voice: "Spoken"
        case .scan: "Scanned"
        case .photo: "Photo"
        case .file: "File"
        }
    }

    var symbol: String {
        switch self {
        case .typed: "pencil.line"
        case .voice: "waveform"
        case .scan: "doc.viewfinder"
        case .photo: "photo"
        case .file: "doc"
        }
    }
}
