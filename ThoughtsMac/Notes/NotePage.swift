import QuickLook
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// What the menus can do to the note in the front window.
@Observable
final class NotePageActions {
    let note: Note
    var isConfirmingDelete = false

    init(note: Note) { self.note = note }
}

extension FocusedValues {
    @Entry var notePage: NotePageActions?
}

/// A note, edited in place, with what the app found in it underneath.
struct NotePage: View {
    @Bindable var note: Note
    /// True in a window of its own, where there is nothing to go back to.
    var isStandalone = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(Router.self) private var router
    @State private var actions: NotePageActions
    @State private var isDeleted = false
    @State private var bodyAtOpen: String?
    @State private var controller = NoteTextController()
    @State private var draft: NoteDraft
    @State private var pageHeight: CGFloat = 0
    @FocusState private var isTitleFocused: Bool

    private var isEditing: Bool { isTitleFocused || controller.isEditing }

    init(note: Note, isStandalone: Bool = false) {
        self.note = note
        self.isStandalone = isStandalone
        _draft = State(initialValue: NoteDraft(note: note))
        _actions = State(initialValue: NotePageActions(note: note))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                NoteEditor(
                    note: note, draft: draft, controller: controller, isTitleFocused: $isTitleFocused,
                    focusesOnAppear: router.noteToFocus == note.id
                )
                AttachmentStrip(attachments: note.sortedAttachments)
                NoteLooseEnds(items: note.sortedActionItems)
                if let transcript = note.originalTranscript { OriginalTranscript(text: transcript) }
                ConnectedNotes(note: note)
            }
            .readingColumn()
            .padding(.top, 28)
            .padding(.bottom, 96)
            .frame(maxWidth: .infinity, minHeight: pageHeight, alignment: .top)
            // Clicking the empty part of the page carries on writing.
            .background { Color.clear.contentShape(.rect).onTapGesture { controller.focus(atEnd: true) } }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { pageHeight = $0 }
        .background(Color.page)
        .overlay(alignment: .bottom) {
            if controller.isEditing {
                FormattingBar(controller: controller)
                    .padding(.bottom, 20)
                    .transition(.blurReplace.combined(with: .offset(y: 8)))
            }
        }
        .animation(.snappy(duration: 0.25), value: controller.isEditing)
        .navigationTitle(note.displayTitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Ask about this note", systemImage: "text.bubble") { router.ask(about: note) }
                    .help("Ask about this note")
                Menu("More", systemImage: "ellipsis") {
                    Button(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") { note.isPinned.toggle() }
                    if !isStandalone {
                        Button("Open in New Window", systemImage: "macwindow") { openWindow(value: note.id) }
                    }
                    Divider()
                    ShareLink(item: NoteExport.plainText(note))
                    Button("Copy as Markdown", systemImage: "doc.on.doc") { save(); NoteExport.copy(note) }
                    Button("Export as Markdown…", systemImage: "square.and.arrow.down") { save(); NoteExport.save(note) }
                    Divider()
                    Button("Delete…", systemImage: "trash", role: .destructive) { actions.isConfirmingDelete = true }
                }
                .menuIndicator(.hidden)
                .help("More")
            }
        }
        .focusedSceneValue(\.noteText, controller)
        .focusedSceneValue(\.notePage, actions)
        .confirmationDialog("Delete this note?", isPresented: $actions.isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
        } message: { Text("This can't be undone.") }
        .onAppear {
            if bodyAtOpen == nil { bodyAtOpen = note.body }
            if router.noteToFocus == note.id {
                router.noteToFocus = nil
            } else {
                // A page that slides in would otherwise open with its title selected, ready to be typed over.
                Task { if isTitleFocused { isTitleFocused = false } }
            }
        }
        .onChange(of: isEditing) { _, isEditing in if !isEditing { reanalyzeIfChanged() } }
        .onDisappear { if !isDeleted { leave() } }
    }

    private func save() { draft.save() }

    private func delete() {
        isDeleted = true
        draft.discard()
        router.forget(note)
        if isStandalone { dismiss() }
        context.delete(note)
    }

    /// A page left empty was never a thought.
    private func leave() {
        guard note.modelContext != nil, !note.isDeleted else { return }
        draft.save()
        if note.isBlank {
            isDeleted = true
            router.forget(note)
            context.delete(note)
        } else {
            reanalyzeIfChanged()
        }
    }

    private func reanalyzeIfChanged() {
        draft.save()
        guard note.body != bodyAtOpen else { return }
        bodyAtOpen = note.body
        note.updatedAt = .now
        Task { await NoteProcessor.process(note) }
    }
}

private struct NoteEditor: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var note: Note
    @Bindable var draft: NoteDraft
    let controller: NoteTextController
    var isTitleFocused: FocusState<Bool>.Binding
    let focusesOnAppear: Bool

    private var title: Binding<String> {
        Binding {
            note.title
        } set: { newValue in
            let cleaned = newValue.replacing("\n", with: " ")
            guard cleaned != note.title else { return }
            note.title = cleaned
            note.titleIsManual = !cleaned.isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Title", text: title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 30, weight: .bold))
                .focused(isTitleFocused)
                // Return in the title moves on to the note.
                .onSubmit { controller.focus() }
                .accessibilityAddTraits(.isHeader)
            NoteDetailsRow(note: note)
            NoteTextEditor(text: $draft.text, revision: draft.revision, controller: controller, focusesOnAppear: focusesOnAppear)
                .padding(.top, 10)
        }
        // Saved once typing pauses, so each key press stays light.
        .task(id: draft.text) {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { draft.save() }
        }
        // The voice assistant, or another window, can change a note while it's open.
        .onChange(of: note.body) { draft.reloadIfChangedElsewhere() }
        .onChange(of: scenePhase) { if scenePhase != .active { draft.save() } }
    }
}

private struct NoteDetailsRow: View {
    @Bindable var note: Note

    private var theme: Binding<Theme?> {
        Binding { note.theme } set: { note.theme = $0; note.themeIsManual = true }
    }

    private var mood: Binding<Mood?> {
        Binding { note.mood } set: { note.mood = $0; note.moodIsManual = true }
    }

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Theme", selection: theme) {
                    ForEach(Theme.allCases) { option in
                        Label { Text(option.title) } icon: { Image(systemName: option.symbol) }.tag(Theme?.some(option))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                DetailPill {
                    if let theme = note.theme { ThemeDot(theme: theme) }
                    Text(note.theme?.title ?? "Theme")
                }
            }
            .pillMenu()
            .accessibilityLabel("Theme")
            .accessibilityValue(Text(note.theme?.title ?? "None"))

            Menu {
                Picker("Mood", selection: mood) {
                    ForEach(Mood.allCases.reversed()) { option in
                        Label { Text(option.title) } icon: { Image(systemName: option.symbol) }.tag(Mood?.some(option))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                DetailPill {
                    Image(systemName: note.mood?.symbol ?? "circle.dashed").imageScale(.small)
                    Text(note.mood?.title ?? "Mood")
                }
            }
            .pillMenu()
            .accessibilityLabel("Mood")
            .accessibilityValue(Text(note.mood?.title ?? "None"))

            Text(note.createdAt, format: .dateTime.day().month().hour().minute())
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            if note.isPinned {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(.tertiary).accessibilityLabel("Pinned")
            }
        }
    }
}

private extension View {
    /// A menu that looks like its label and nothing more.
    func pillMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

private struct DetailPill<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) { content }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(Color.card, in: .capsule)
            .overlay { Capsule().strokeBorder(.primary.opacity(isHovered ? 0.14 : 0)) }
            .contentShape(.capsule)
            .onHover { isHovered = $0 }
    }
}

private struct AttachmentStrip: View {
    let attachments: [Attachment]
    @State private var previewURL: URL?

    var body: some View {
        if !attachments.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(attachments) { attachment in
                        Button { open(attachment) } label: {
                            FileThumbnail(
                                id: attachment.id, data: attachment.data, typeIdentifier: attachment.typeIdentifier, filename: attachment.filename
                            )
                            .frame(width: 132, height: 176)
                        }
                        .buttonStyle(PressableCardStyle())
                        .help(attachment.filename)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .quickLookPreview($previewURL)
        }
    }

    /// Quick Look needs a file on disk, so write a temporary copy.
    private func open(_ attachment: Attachment) {
        let folder = URL.temporaryDirectory.appending(path: attachment.id.uuidString)
        let name = URL(filePath: attachment.filename).lastPathComponent
        let url = folder.appending(path: name.isEmpty ? "Attachment" : name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try attachment.data.write(to: url)
            previewURL = url
        } catch {
            previewURL = nil
        }
    }
}

private struct NoteLooseEnds: View {
    let items: [ActionItem]

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading("Loose ends")
                VStack(spacing: 0) { ForEach(items) { ActionItemRow(item: $0) } }
                    .padding(.vertical, 6)
                    .card()
            }
        }
    }
}

private struct OriginalTranscript: View {
    let text: String
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup("What you said", isExpanded: $isExpanded) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
        }
        .font(.subheadline.weight(.medium))
    }
}

private struct ConnectedNotes: View {
    let note: Note
    @Environment(Router.self) private var router
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]

    var body: some View {
        let related = NoteSearch.related(to: note, in: notes)
        if !related.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading("Connected")
                NoteCardList(notes: related) { router.open($0) }
            }
        }
    }
}

/// Ways a note leaves the app.
enum NoteExport {
    static func plainText(_ note: Note) -> String {
        [note.title, note.body].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func copy(_ note: Note) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(note.markdown, forType: .string)
    }

    static func save(_ note: Note) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = note.displayTitle.replacing(/[\/:]/, with: "-") + ".md"
        panel.canCreateDirectories = true
        let markdown = note.markdown
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? markdown.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// A note in a window of its own, to keep beside other work.
struct NoteWindow: View {
    let id: UUID?
    @Query private var notes: [Note]

    init(id: UUID?) {
        self.id = id
        let wanted = id ?? UUID()
        _notes = Query(filter: #Predicate<Note> { $0.id == wanted })
    }

    var body: some View {
        if let note = notes.first {
            NotePage(note: note, isStandalone: true).id(note.id)
        } else {
            ContentUnavailableView("This note is gone", systemImage: "text.page", description: Text("It may have been deleted in another window."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.page)
        }
    }
}
