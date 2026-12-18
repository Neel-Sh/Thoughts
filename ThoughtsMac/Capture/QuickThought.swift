import AppKit
import Carbon.HIToolbox
import Observation
import SwiftData
import SwiftUI

/// A small page that appears over whatever you're doing, takes a thought and gets out of the way.
/// Open it from anywhere with Control-Option-Space, or from the menu bar.
@Observable
final class QuickThought {
    static let shortcutKey = "quickThoughtShortcut"
    static let shortcutLabel = "⌃⌥Space"

    var text = NoteText()
    /// Goes up when the page is emptied after saving.
    private(set) var revision = 0
    let editor = NoteTextController()

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var panel: Panel?
    @ObservationIgnored private var hotKey: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?
    /// The C callback can't carry a reference, so the one panel is found here.
    @ObservationIgnored fileprivate static weak var current: QuickThought?

    var isEmpty: Bool { text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    init(context: ModelContext) {
        self.context = context
        Self.current = self
        UserDefaults.standard.register(defaults: [Self.shortcutKey: true])
        setShortcut(isOn: UserDefaults.standard.bool(forKey: Self.shortcutKey))
    }

    // MARK: Showing

    func toggle() {
        if panel?.isVisible == true { close() } else { show() }
    }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        // In the upper part of the screen the pointer is on, like Spotlight.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.minY + area.height * 0.62 - size.height / 2))
        }
        panel.makeKeyAndOrderFront(nil)
        editor.focus(atEnd: true)
    }

    /// Closing never loses words: they're still there next time.
    func close() { panel?.orderOut(nil) }

    func save() {
        guard !isEmpty else { return }
        let note = Note()
        note.richBody = text.trimmed
        context.insert(note)
        try? context.save()
        Task { await NoteProcessor.process(note) }
        text = NoteText()
        revision += 1
        close()
    }

    private func makePanel() -> Panel {
        let panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 230),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false
        )
        panel.onClose = { [weak self] in self?.close() }
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.animationBehavior = .utilityWindow
        panel.contentView = NSHostingView(rootView: QuickThoughtView(model: self))
        return panel
    }

    /// Takes the keyboard without bringing the whole app forward.
    fileprivate final class Panel: NSPanel {
        var onClose: () -> Void = {}

        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { onClose() }
        override func resignKey() {
            super.resignKey()
            onClose()
        }
    }

    // MARK: Shortcut

    /// Listens for Control-Option-Space in every app. This needs no permission: only that one shortcut is seen.
    func setShortcut(isOn: Bool) {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        (hotKey, handler) = (nil, nil)
        guard isOn else { return }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), quickThoughtShortcutPressed, 1, &kind, nil, &handler)
        // "THTS"
        let id = EventHotKeyID(signature: 0x5448_5453, id: 1)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), id, GetEventDispatcherTarget(), 0, &hotKey)
    }
}

private nonisolated func quickThoughtShortcutPressed(_: EventHandlerCallRef?, _: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    Task { @MainActor in QuickThought.current?.toggle() }
    return noErr
}

private struct QuickThoughtView: View {
    @Bindable var model: QuickThought

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                NoteTextEditor(text: $model.text, revision: model.revision, controller: model.editor, prompt: "What's on your mind?")
                    .padding(.horizontal, 22)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background { Color.clear.contentShape(.rect).onTapGesture { model.editor.focus(atEnd: true) } }
            HStack(spacing: 12) {
                Text("Saved to your notes with ⌘Return. Esc puts it away.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Save", action: model.save)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .foregroundStyle(Color.onAccent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.isEmpty)
            }
            .padding(.leading, 22)
            .padding(.trailing, 14)
            .padding(.bottom, 14)
        }
        .frame(width: 540, height: 230)
        .background(.regularMaterial, in: .rect(cornerRadius: 26))
        .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.primary.opacity(0.1)) }
        .tint(.ink)
    }
}
