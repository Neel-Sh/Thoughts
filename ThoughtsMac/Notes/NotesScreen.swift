import SwiftData
import SwiftUI

/// Every note in a list, with the one you're reading or writing beside it.
struct NotesScreen: View {
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]
    @Environment(Router.self) private var router
    @State private var searchText = ""
    @State private var theme: Theme?
    @FocusState private var isSearching: Bool

    private var selected: Note? { notes.first { $0.id == router.selectedNoteID } }

    var body: some View {
        HStack(spacing: 0) {
            if !router.isFocusMode {
                NotesList(
                    notes: notes.filter { theme == nil || $0.theme == theme }, searchText: searchText, hasAnyNotes: !notes.isEmpty
                )
                .frame(width: Layout.listWidth)
                .transition(.move(edge: .leading).combined(with: .opacity))
                Divider().opacity(0.6)
            }
            Group {
                if let selected {
                    NotePage(note: selected).id(selected.id)
                } else {
                    NothingSelected(hasNotes: !notes.isEmpty)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.page)
        .animation(.snappy(duration: 0.3), value: router.isFocusMode)
        .navigationTitle("Notes")
        .searchable(text: $searchText, placement: .toolbar, prompt: "Words, ideas or “last month”")
        .searchFocused($isSearching)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { ThemeFilterMenu(theme: $theme) }
        }
        .onChange(of: router.searchRequests) {
            isSearching = true
            if let words = router.pendingSearch {
                searchText = words
                router.pendingSearch = nil
            }
        }
    }
}

private struct NothingSelected: View {
    let hasNotes: Bool

    var body: some View {
        VStack(spacing: 6) {
            Text(hasNotes ? "Pick a note to read it" : "No notes yet").font(.headline)
            Text(hasNotes ? "Or press ⌘N and start a new thought." : "Everything you write, drop in or say is kept here. Press ⌘N to start.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 280)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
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
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label("Filter by theme", systemImage: theme == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
        .menuIndicator(.hidden)
        .help("Filter by theme")
        .accessibilityValue(theme.map { Text($0.title) } ?? Text("All themes"))
    }
}

private struct NotesList: View {
    let notes: [Note]
    let searchText: String
    let hasAnyNotes: Bool
    @Environment(Router.self) private var router
    @State private var results = NoteSearch.Results()

    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Top to bottom as shown, for the arrow keys.
    private var ordered: [Note] {
        isSearching ? results.matches + results.related : notes.filter(\.isPinned) + notes.filter { !$0.isPinned }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if isSearching {
                        NoteSection(title: "Matches", notes: results.matches)
                        NoteSection(title: "Similar ideas", notes: results.related)
                    } else {
                        NoteSection(title: "Pinned", notes: notes.filter(\.isPinned))
                        ForEach(NoteGroup.groups(for: notes.filter { !$0.isPinned })) { NoteSection(title: $0.title, notes: $0.notes) }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { move(by: 1, proxy: proxy) }
            .onKeyPress(.upArrow) { move(by: -1, proxy: proxy) }
        }
        .overlay {
            if !hasAnyNotes {
                EmptyList(title: "No notes yet", detail: "Everything you write, drop in or say is kept here.")
            } else if isSearching, results.isEmpty {
                EmptyList(title: "No results", detail: "Nothing matches “\(searchText)”.")
            } else if notes.isEmpty {
                EmptyList(title: "Nothing with this theme", detail: "Choose another theme, or all of them.")
            }
        }
        .task(id: SearchKey(text: searchText, count: notes.count)) {
            guard isSearching else { return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            results = NoteSearch.search(searchText, in: notes)
        }
    }

    private func move(by step: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
        let list = ordered
        guard !list.isEmpty else { return .ignored }
        let current = list.firstIndex { $0.id == router.selectedNoteID }
        let next = current.map { min(max($0 + step, 0), list.count - 1) } ?? (step > 0 ? 0 : list.count - 1)
        router.selectedNoteID = list[next].id
        proxy.scrollTo(list[next].id)
        return .handled
    }

    private struct SearchKey: Equatable {
        var text: String
        var count: Int
    }
}

private struct EmptyList: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
    }
}

private struct NoteSection: View {
    let title: LocalizedStringKey
    let notes: [Note]
    @Environment(Router.self) private var router
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(notes) { note in
                    Button { router.selectedNoteID = note.id } label: {
                        HoverRow(isSelected: note.id == router.selectedNoteID) {
                            NoteRow(note: note).padding(.horizontal, 12).padding(.vertical, 10)
                        }
                    }
                    .buttonStyle(.plain)
                    // A double-click pulls the note out into its own window.
                    .simultaneousGesture(TapGesture(count: 2).onEnded { openWindow(value: note.id) })
                    .noteMenu(note)
                    .id(note.id)
                    .accessibilityAddTraits(note.id == router.selectedNoteID ? .isSelected : [])
                }
            }
        }
    }
}
