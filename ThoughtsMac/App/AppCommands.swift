import SwiftUI

/// The menu bar. Everything the app can do is here with a shortcut, so the window itself can stay quiet.
struct AppCommands: Commands {
    let router: Router
    let capture: CaptureCenter
    let quickThought: QuickThought
    let talk: TalkCenter
    @FocusedValue(\.noteText) private var editor
    @FocusedValue(\.notePage) private var page
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Thought") { openMain(); capture.write() }.keyboardShortcut("n")
            Button("Quick Thought") { quickThought.show() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Dictate a Thought") { openMain(); capture.dictate() }.keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Talk with Your Notes") { openMain(); talk.open() }.keyboardShortcut("t", modifiers: [.command, .option])
            Divider()
            Button("Add Files or a Folder…") { openMain(); capture.isPickingFiles = true }.keyboardShortcut("o", modifiers: [.command, .shift])
        }
        // "Import from iPhone" scans or photographs a page with a phone nearby.
        ImportFromDevicesCommands()

        CommandGroup(before: .sidebar) {
            ForEach(Array(Router.Destination.allCases.enumerated()), id: \.element) { index, destination in
                Button { openMain(); router.show(destination) } label: { Text(destination.title) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
            Button("Search Notes") { openMain(); router.search() }.keyboardShortcut("f")
            Button(router.isFocusMode ? "Leave Focus" : "Focus on the Page") { router.isFocusMode.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Divider()
        }

        CommandMenu("Format") {
            Group {
                Button("Bold") { editor?.toggle(.bold) }.keyboardShortcut("b")
                Button("Italic") { editor?.toggle(.italic) }.keyboardShortcut("i")
                Button("Underline") { editor?.toggle(.underline) }.keyboardShortcut("u")
                Button("Strikethrough") { editor?.toggle(.strikethrough) }.keyboardShortcut("x", modifiers: [.command, .shift])
                Menu("Highlight") {
                    ForEach(NoteText.Highlight.allCases, id: \.self) { color in
                        Button { editor?.setHighlight(color) } label: {
                            Label { Text(color.title) } icon: { Image(nsImage: color.menuImage()) }
                        }
                    }
                    Divider()
                    Button("Remove Highlight") { editor?.setHighlight(nil) }
                }
                Divider()
                Button("Title") { editor?.setBlock(.title) }.keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Heading") { editor?.setBlock(.heading) }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Subheading") { editor?.setBlock(.subheading) }.keyboardShortcut("j", modifiers: [.command, .shift])
                Button("Body") { editor?.setBlock(.body) }.keyboardShortcut("b", modifiers: [.command, .shift])
                Button("Quote") { editor?.setBlock(.quote) }.keyboardShortcut("'", modifiers: [.command, .shift])
                Divider()
                Button("Checklist") { editor?.toggleList(.todo) }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Bulleted List") { editor?.toggleList(.bullet) }.keyboardShortcut("7", modifiers: [.command, .shift])
                Button("Numbered List") { editor?.toggleList(.number) }.keyboardShortcut("9", modifiers: [.command, .shift])
                Button("Move In") { editor?.indent(by: 1) }.keyboardShortcut("]")
                Button("Move Out") { editor?.indent(by: -1) }.keyboardShortcut("[")
            }
            .disabled(editor == nil)
        }

        CommandMenu("Note") {
            Group {
                Button(page?.note.isPinned == true ? "Unpin" : "Pin") { page?.note.isPinned.toggle() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Ask About This Note") {
                    guard let note = page?.note else { return }
                    openMain()
                    router.ask(about: note)
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                Button("Open in New Window") { if let note = page?.note { openWindow(value: note.id) } }
                    .keyboardShortcut("o", modifiers: [.command, .option])
                Divider()
                Button("Copy as Markdown") { if let note = page?.note { NoteExport.copy(note) } }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                Button("Export as Markdown…") { if let note = page?.note { NoteExport.save(note) } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button("Delete…") { page?.isConfirmingDelete = true }.keyboardShortcut(.delete)
            }
            .disabled(page == nil)
        }
    }

    private func openMain() { openWindow(id: ThoughtsApp.mainWindow) }
}
