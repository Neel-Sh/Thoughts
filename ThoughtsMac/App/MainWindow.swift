import SwiftData
import SwiftUI

/// The main window: where you are on the left, and that screen beside it.
struct MainWindow: View {
    @Environment(CaptureCenter.self) private var capture
    @Environment(Router.self) private var router
    @Environment(AssistantSettings.self) private var settings
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var columns = NavigationSplitViewVisibility.automatic

    var body: some View {
        @Bindable var router = router
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar().navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            switch router.destination {
            case .today:
                NavigationStack(path: $router.todayPath) { TodayScreen().opensNotes() }
            case .notes:
                NavigationStack { NotesScreen() }
            case .timeline:
                NavigationStack(path: $router.timelinePath) { TimelineScreen().opensNotes() }
            case .ask:
                NavigationStack(path: $router.askPath) { AskScreen().opensNotes() }
            }
        }
        .toolbar {
            // Beside the sidebar on every screen, so it's always in the same place.
            ToolbarItem(placement: .navigation) { CaptureButton() }
        }
        .frame(minWidth: 820, minHeight: 540)
        .modifier(CapturePresenter(capture: capture))
        .confirmationDialog(
            "Delete this note?", isPresented: Binding { router.noteToDelete != nil } set: { if !$0 { router.noteToDelete = nil } },
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                guard let note = router.noteToDelete else { return }
                router.forget(note)
                context.delete(note)
            }
        } message: { Text("This can't be undone.") }
        .onChange(of: router.isFocusMode) { _, isOn in
            withAnimation(.snappy(duration: 0.3)) { columns = isOn ? .detailOnly : .automatic }
        }
        .task { await finishPendingNotes() }
        .task(id: scenePhase) { if scenePhase == .active { await settings.refresh() } }
    }

    /// Analyzes anything that was saved but not read yet, for example if the app closed right after saving.
    private func finishPendingNotes() async {
        #if DEBUG
        await SampleNotes.loadIfRequested(into: context)
        #endif
        for note in (try? context.fetch(NoteStore.needsReading)) ?? [] where !note.isBlank { await NoteProcessor.process(note) }
    }
}

private extension View {
    /// A note opened from this screen slides in over it, with a way back.
    func opensNotes() -> some View {
        navigationDestination(for: Note.self) { NotePage(note: $0).id($0.id) }
    }
}

private struct Sidebar: View {
    @Environment(Router.self) private var router

    private var selection: Binding<Router.Destination?> {
        Binding { router.destination } set: { if let destination = $0 { router.show(destination) } }
    }

    var body: some View {
        List(selection: selection) {
            ForEach(Router.Destination.allCases) { destination in
                Label(destination.title, systemImage: destination.symbol).tag(destination)
            }
        }
        .listStyle(.sidebar)
    }
}

/// One button for a new thought. Holding it down offers the other ways in.
private struct CaptureButton: View {
    @Environment(CaptureCenter.self) private var capture

    var body: some View {
        Menu {
            Button("New Thought", systemImage: "square.and.pencil", action: capture.write)
            CaptureMenuItems()
        } label: {
            Label("New thought", systemImage: "square.and.pencil")
        } primaryAction: {
            capture.write()
        }
        .help("New thought  ⌘N")
    }
}
