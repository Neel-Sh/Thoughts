import SwiftUI

struct NoteRow: View {
    let note: Note

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(note.displayTitle).font(.headline).lineLimit(2)
                    if note.isPinned {
                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.tertiary).accessibilityLabel("Pinned")
                    }
                }
                if !note.preview.isEmpty {
                    Text(note.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                NoteMetadata(date: note.createdAt, source: note.source, theme: note.theme)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let attachment = note.sortedAttachments.first {
                FileThumbnail(
                    id: attachment.id, data: attachment.data, typeIdentifier: attachment.typeIdentifier, filename: attachment.filename
                )
                .frame(width: 44, height: 54)
            }
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }
}

private struct NoteMetadata: View {
    let date: Date
    let source: NoteSource
    let theme: Theme?

    var body: some View {
        HStack(spacing: 6) {
            if let theme {
                ThemeDot(theme: theme)
                Text(theme.title)
            }
            Text(Self.label(for: date))
            if source != .typed { Image(systemName: source.symbol).accessibilityLabel(Text(source.title)) }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }

    private static func label(for date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        let sameYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted(sameYear ? .dateTime.day().month() : .dateTime.day().month().year())
    }
}

extension View {
    /// What a right-click on a note offers, wherever the note is shown.
    func noteMenu(_ note: Note) -> some View { modifier(NoteMenu(note: note)) }
}

private struct NoteMenu: ViewModifier {
    let note: Note
    @Environment(Router.self) private var router
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.contextMenu {
            Button("Open in New Window", systemImage: "macwindow") { openWindow(value: note.id) }
            Button(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") { note.isPinned.toggle() }
            Button("Ask About This Note", systemImage: "text.bubble") { router.ask(about: note) }
            Button("Copy as Markdown", systemImage: "doc.on.doc") { NoteExport.copy(note) }
            Divider()
            PlanMenuItems(title: note.planTitle, details: note.body)
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) { router.noteToDelete = note }
        }
    }
}
