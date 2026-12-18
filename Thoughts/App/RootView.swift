import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(CaptureCenter.self) private var capture
    @Environment(Router.self) private var router
    @Environment(AssistantSettings.self) private var settings
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            Tab("Today", systemImage: "sun.max", value: Router.Destination.today) { TodayView().captureButton() }
            Tab("Notes", systemImage: "text.page", value: Router.Destination.notes) { NotesView().captureButton() }
            Tab("Timeline", systemImage: "clock", value: Router.Destination.timeline) { TimelineScreen().captureButton() }
            // No plus button here: the question field sits in that spot.
            Tab("Ask", systemImage: "text.bubble", value: Router.Destination.ask) { AskView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(CapturePresenter(capture: capture))
        .task { await finishPendingNotes() }
        .task(id: scenePhase) { if scenePhase == .active { await settings.refresh() } }
    }

    /// Analyzes anything that was saved but not read yet, for example if the app closed right after saving.
    private func finishPendingNotes() async {
        #if DEBUG
        await SampleNotes.loadIfRequested(into: context)
        #endif
        let pending = FetchDescriptor<Note>(predicate: #Predicate { $0.embeddingKind == nil })
        for note in (try? context.fetch(pending)) ?? [] { await NoteProcessor.process(note) }
    }
}
