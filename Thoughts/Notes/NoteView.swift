import QuickLook
import SwiftData
import SwiftUI

/// A note, edited in place, with what the app found in it underneath.
struct NoteView: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(Router.self) private var router
    @State private var isConfirmingDelete = false
    @State private var isDeleted = false
    @State private var bodyAtOpen: String?
    @State private var controller = NoteTextController()
    @State private var draft: NoteDraft
    @State private var pageHeight: CGFloat = 0
    @FocusState private var isTitleFocused: Bool

    private var isEditing: Bool { isTitleFocused || controller.isEditing }

    init(note: Note) {
        self.note = note
        _draft = State(initialValue: NoteDraft(note: note))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                NoteEditor(note: note, draft: draft, controller: controller, isTitleFocused: $isTitleFocused)
                AttachmentStrip(attachments: note.sortedAttachments)
                NoteLooseEnds(items: note.sortedActionItems)
                if let transcript = note.originalTranscript { OriginalTranscript(text: transcript) }
                ConnectedNotes(note: note)
            }
            .padding(.vertical, 8)
            .padding(.bottom, captureButtonClearance)
            .frame(maxWidth: .infinity, minHeight: pageHeight, alignment: .top)
            // Tapping the empty part of the page carries on writing.
            .background { Color.clear.contentShape(.rect).onTapGesture { controller.focus(atEnd: true) } }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { pageHeight = $0 }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isEditing {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) {
                        isTitleFocused = false
                        controller.endEditing()
                    }
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Ask about this note", systemImage: "text.bubble") { router.ask(about: note) }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        Button(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") { note.isPinned.toggle() }
                        ShareLink(item: [note.title, note.body].filter { !$0.isEmpty }.joined(separator: "\n\n"))
                        Divider()
                        Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                    }
                }
            }
        }
        .confirmationDialog("Delete this note?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                isDeleted = true
                draft.discard()
                dismiss()
                context.delete(note)
            }
        } message: { Text("This can't be undone.") }
        .onAppear { if bodyAtOpen == nil { bodyAtOpen = note.body } }
        .onChange(of: isEditing) { _, isEditing in if !isEditing { reanalyzeIfChanged() } }
        .onDisappear { if !isDeleted { reanalyzeIfChanged() } }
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

    private var title: Binding<String> {
        Binding {
            note.title
        } set: { newValue in
            // Return in the title moves on to the note instead of adding a line.
            if newValue.contains("\n") { controller.focus() }
            let cleaned = newValue.replacing("\n", with: "")
            guard cleaned != note.title else { return }
            note.title = cleaned
            note.titleIsManual = !cleaned.isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Title", text: title, axis: .vertical)
                .font(.title.weight(.bold))
                .focused(isTitleFocused)
                .accessibilityAddTraits(.isHeader)
            NoteDetailsRow(note: note)
            NoteTextEditor(text: $draft.text, revision: draft.revision, controller: controller)
                .padding(.top, 6)
        }
        .padding(.horizontal, 20)
        // Saved once typing pauses, so each key press stays light.
        .task(id: draft.text) {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { draft.save() }
        }
        // The voice assistant can change a note while it's open.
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content }
            VStack(alignment: .leading, spacing: 8) { content }
        }
    }

    @ViewBuilder private var content: some View {
        Menu {
            Picker("Theme", selection: theme) {
                ForEach(Theme.allCases) { option in
                    Label { Text(option.title) } icon: { Image(systemName: option.symbol) }.tag(Theme?.some(option))
                }
            }
        } label: {
            DetailPill {
                if let theme = note.theme { ThemeDot(theme: theme) }
                Text(note.theme?.title ?? "Theme")
            }
        }
        .accessibilityLabel("Theme")
        .accessibilityValue(Text(note.theme?.title ?? "None"))

        Menu {
            Picker("Mood", selection: mood) {
                ForEach(Mood.allCases.reversed()) { option in
                    Label { Text(option.title) } icon: { Image(systemName: option.symbol) }.tag(Mood?.some(option))
                }
            }
        } label: {
            DetailPill {
                Image(systemName: note.mood?.symbol ?? "circle.dashed").imageScale(.small)
                Text(note.mood?.title ?? "Mood")
            }
        }
        .accessibilityLabel("Mood")
        .accessibilityValue(Text(note.mood?.title ?? "None"))

        Text(note.createdAt, format: .dateTime.day().month().hour().minute())
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }
}

private struct DetailPill<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 6) { content }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(Color(.secondarySystemGroupedBackground), in: .capsule)
            .contentShape(.rect.inset(by: -5))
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
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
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
            try attachment.data.write(to: url, options: .completeFileProtection)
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
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
            }
            .padding(.horizontal, 16)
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
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 20)
    }
}

private struct ConnectedNotes: View {
    let note: Note
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]

    var body: some View {
        let related = NoteSearch.related(to: note, in: notes)
        if !related.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading("Connected")
                NoteCardList(notes: related)
            }
            .padding(.horizontal, 16)
        }
    }
}
