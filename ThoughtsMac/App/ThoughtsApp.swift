import Sparkle
import SwiftData
import SwiftUI

@main
struct ThoughtsApp: App {
    static let menuBarKey = "showsMenuBarIcon"
    static let mainWindow = "main"

    private let updates = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    private let container: ModelContainer
    @State private var router: Router
    @State private var capture: CaptureCenter
    @State private var quickThought: QuickThought
    @State private var settings: AssistantSettings
    @State private var talk: TalkCenter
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
        let settings = AssistantSettings()
        _settings = State(initialValue: settings)
        _talk = State(initialValue: TalkCenter(router: router, context: container.mainContext, settings: settings))
        Self.savesOnLeaving(container.mainContext)
    }

    /// SwiftData saves on its own only now and then. Quitting, or switching away, writes everything down
    /// so nothing typed in the last moments is lost.
    private static func savesOnLeaving(_ context: ModelContext) {
        let save: @Sendable (Notification) -> Void = { _ in
            MainActor.assumeIsolated {
                if context.hasChanges { try? context.save() }
                UserDefaults.standard.synchronize()
            }
        }
        for name in [NSApplication.willTerminateNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: save)
        }
    }

    var body: some Scene {
        Window("Thoughts", id: Self.mainWindow) {
            OnboardingGate().modifier(Shared(app: self))
        }
        .modelContainer(container)
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdates(updater: updates.updater)
            }
            AppCommands(router: router, capture: capture, quickThought: quickThought, talk: talk)
        }

        // Any note can be pulled out into a window of its own.
        WindowGroup("Note", for: UUID.self) { $id in
            NoteWindow(id: id).frame(minWidth: 420, minHeight: 360).modifier(Shared(app: self))
        }
        .modelContainer(container)
        .defaultSize(width: 620, height: 720)

        Settings {
            SettingsView(updater: updates.updater).modifier(Shared(app: self))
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
                .environment(app.talk)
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

private struct CheckForUpdates: View {
    let updater: SPUUpdater
    @State private var canCheck = false

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!canCheck)
            .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}
