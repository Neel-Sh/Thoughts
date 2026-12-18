import SwiftData
import SwiftUI

@main
struct ThoughtsApp: App {
    static let menuBarKey = "showsMenuBarIcon"
    static let mainWindow = "main"

    private let container: ModelContainer
    @State private var router: Router
    @State private var capture: CaptureCenter
    @State private var quickThought: QuickThought
    @State private var settings = AssistantSettings()
    @AppStorage(Self.menuBarKey) private var showsMenuBarIcon = true

    init() {
        do {
            container = try NoteStore.makeContainer()
        } catch {
            fatalError("Thoughts couldn't open its notes: \(error)")
        }
        let router = Router()
        _router = State(initialValue: router)
        _capture = State(initialValue: CaptureCenter(router: router, context: container.mainContext))
        _quickThought = State(initialValue: QuickThought(context: container.mainContext))
    }

    var body: some Scene {
        Window("Thoughts", id: Self.mainWindow) {
            OnboardingGate().modifier(Shared(app: self))
        }
        .modelContainer(container)
        .defaultSize(width: 1120, height: 760)
        .commands { AppCommands(router: router, capture: capture, quickThought: quickThought) }

        // Any note can be pulled out into a window of its own.
        WindowGroup("Note", for: UUID.self) { $id in
            NoteWindow(id: id).frame(minWidth: 420, minHeight: 360).modifier(Shared(app: self))
        }
        .modelContainer(container)
        .defaultSize(width: 620, height: 720)

        Settings {
            SettingsView().modifier(Shared(app: self))
        }
        .modelContainer(container)

        MenuBarExtra("Thoughts", systemImage: "pencil.line", isInserted: $showsMenuBarIcon) {
            MenuBarItems(capture: capture, quickThought: quickThought)
        }
    }

    /// What every window needs to know about.
    private struct Shared: ViewModifier {
        let app: ThoughtsApp

        func body(content: Content) -> some View {
            content
                .environment(app.router)
                .environment(app.capture)
                .environment(app.quickThought)
                .environment(app.settings)
                .tint(.ink)
        }
    }
}

/// The few things worth reaching for when the app isn't in front.
private struct MenuBarItems: View {
    let capture: CaptureCenter
    let quickThought: QuickThought
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Quick Thought") { quickThought.show() }
        Button("New Thought") { open(); capture.write() }
        Button("Dictate a Thought") { open(); capture.dictate() }
        Divider()
        Button("Open Thoughts", action: open)
        Divider()
        Button("Quit Thoughts") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func open() {
        openWindow(id: ThoughtsApp.mainWindow)
        NSApp.activate()
    }
}
