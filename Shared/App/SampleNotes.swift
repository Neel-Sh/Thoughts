#if DEBUG
import Foundation
import SwiftData

/// Made-up notes for trying the app. Load them in Settings, or launch with `-sampleNotes YES`.
enum SampleNotes {
    static func loadIfRequested(into context: ModelContext) async {
        guard UserDefaults.standard.bool(forKey: "sampleNotes"),
              (try? context.fetchCount(FetchDescriptor<Note>())) == 0 else { return }
        await load(into: context)
    }

    static func load(into context: ModelContext) async {
        var notes: [Note] = []
        for (daysAgo, hour, source, text) in samples {
            let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!
            let date = daysAgo == 0 ? Date.now.addingTimeInterval(-1800) : Calendar.current.date(bySettingHour: hour, minute: 12, second: 0, of: day)!
            let note = Note(body: text, createdAt: date, source: source)
            context.insert(note)
            notes.append(note)
        }
        try? context.save()
        for note in notes { await NoteProcessor.process(note) }
    }

    private static let samples: [(Int, Int, NoteSource, String)] = [
        (0, 9, .typed, "The garden app should start from the plant, not the calendar. Open it, point at a leaf, and it tells you what it needs today. I need to sketch the first screen before Friday."),
        (1, 18, .voice, "Walked home the long way. I think I've been saying yes to every meeting because I'm nervous the project will drift without me. It won't. I should block two mornings a week for actual design work."),
        (2, 21, .typed, "Called Mom. She's repotting the lemon tree and sounded really happy about it. Remember to send her the photos from the lake."),
        (4, 8, .scan, "Lecture 6: memory\n\nWe remember stories better than lists. Recall gets stronger each time you retrieve something, not each time you reread it. Read chapter 4 before the next class."),
        (6, 22, .typed, "Slept badly again. Too much coffee after lunch and my head was still at work at midnight. Try a walk instead of a second cup."),
        (10, 13, .typed, "Rent goes up in January. Cancel the two subscriptions I never open and move that money into savings."),
        (13, 20, .voice, "An idea for the garden thing: every plant keeps a diary. You could scroll back and see the day it got its first flower."),
        (19, 19, .typed, "Dinner with Priya and Sam. We laughed until the restaurant closed. I'm grateful for friends who don't need a reason to meet."),
        (24, 10, .typed, "The client presentation went better than I feared. They loved the simple version. Keep cutting."),
        (31, 23, .typed, "I'm worried I'm not learning anything new at work. Every project feels like the last one and I feel stuck and tired."),
        (38, 11, .typed, "Maybe an app that looks after plants for people who forget. Not reminders. More like a quiet friend who knows when the soil is dry."),
        (45, 17, .scan, "Grandma's soup\n\nOnions, carrots, a whole lemon. Cook the onions slowly until they're sweet. Don't forget to buy good bread."),
        (52, 7, .typed, "First run in months. My knee held up. I need to book the physio anyway."),
        (60, 21, .typed, "Finished the book on attention. The best part was the chapter on boredom: ideas show up when nothing else is competing for the room."),
        (68, 20, .typed, "Feeling overwhelmed. The launch, the move and the exam all landed in the same week. I can't do all three well."),
        (75, 12, .typed, "Painted the kitchen shelf green. It's a small thing, and I love walking past it."),
    ]
}
#endif
