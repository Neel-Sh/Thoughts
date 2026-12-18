import SwiftData
import SwiftUI

struct NotesView: View {
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]
    @State private var searchText = ""
    @State private var theme: Theme?

    var body: some View {
        NavigationStack {
            NotesList(notes: notes.filter { theme == nil || $0.theme == theme }, searchText: searchText, hasAnyNotes: !notes.isEmpty)
                .navigationTitle("Notes")
                .navigationDestination(for: Note.self) { NoteView(note: $0) }
                .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Words, ideas or “last month”")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { ThemeFilterMenu(theme: $theme) }
                }
        }
    }
}

private struct ThemeFilterMenu: View {
    @Binding var theme: Theme?

    var body: some View {
        Menu {
            Picker("Theme", selection: $theme) {
                Text("All themes").tag(Theme?.none)
                ForEach(Theme.allCases) { option in
                    Label { Text(option.title) } icon: { Image(systemName: option.symbol) }.tag(Theme?.some(option))
                }
            }
        } label: {
            Label("Filter by theme", systemImage: "line.3.horizontal.decrease")
        }
        .accessibilityValue(theme.map { Text($0.title) } ?? Text("All themes"))
    }
}

private struct NotesList: View {
    let notes: [Note]
    let searchText: String
    let hasAnyNotes: Bool
    @State private var results = NoteSearch.Results()

    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        List {
            if isSearching {
                NoteSection(title: "Matches", notes: results.matches)
                NoteSection(title: "Similar ideas", notes: results.related)
            } else {
                NoteSection(title: "Pinned", notes: notes.filter(\.isPinned))
                ForEach(NoteGroup.groups(for: notes.filter { !$0.isPinned })) { NoteSection(title: $0.title, notes: $0.notes) }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.bottom, captureButtonClearance, for: .scrollContent)
        .overlay {
            if !hasAnyNotes {
                ContentUnavailableView("No notes yet", systemImage: "text.page", description: Text("Everything you write, scan or say is kept here."))
            } else if isSearching, results.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else if notes.isEmpty {
                ContentUnavailableView("Nothing with this theme", systemImage: "line.3.horizontal.decrease")
            }
        }
        .task(id: SearchKey(text: searchText, count: notes.count)) {
            guard isSearching else { return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            results = NoteSearch.search(searchText, in: notes)
        }
    }

    private struct SearchKey: Equatable {
        var text: String
        var count: Int
    }
}

private struct NoteSection: View {
    let title: LocalizedStringKey
    let notes: [Note]
    @Environment(\.modelContext) private var context
    @State private var noteToDelete: Note?

    var body: some View {
        if !notes.isEmpty {
            Section(title) {
                ForEach(notes) { note in
                    NavigationLink(value: note) { NoteRow(note: note) }
                        .swipeActions(edge: .leading) {
                            Button(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") { note.isPinned.toggle() }
                                .tint(.gray)
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { noteToDelete = note }.tint(.red)
                        }
                }
            }
            .confirmationDialog("Delete this note?", item: $noteToDelete, titleVisibility: .visible) { note in
                Button("Delete", role: .destructive) { context.delete(note) }
            } message: { _ in Text("This can't be undone.") }
        }
    }
}
