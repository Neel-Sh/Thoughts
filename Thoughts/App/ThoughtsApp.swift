import SwiftData
import SwiftUI

@main
struct ThoughtsApp: App {
    @State private var capture = CaptureCenter()
    @State private var settings = AssistantSettings()
    @State private var router = Router()

    var body: some Scene {
        WindowGroup {
            OnboardingGate()
                .environment(capture)
                .environment(settings)
                .environment(router)
        }
        .modelContainer(for: [Note.self, Attachment.self, ActionItem.self, ChatMessage.self])
    }
}
