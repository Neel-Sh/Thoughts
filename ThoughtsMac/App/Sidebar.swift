import SwiftData
import SwiftUI

/// Where you are, and the things you keep coming back to: pinned notes and chats, recent chats and
/// the topics your notes keep returning to.
struct Sidebar: View {
    @Environment(Router.self) private var router
    @Environment(TalkCenter.self) private var talk
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Note> { $0.isPinned }, sort: \Note.updatedAt, order: .reverse) private var pinnedNotes: [Note]
    @Query(sort: \Chat.updatedAt, order: .reverse) private var chats: [Chat]
    @Query(filter: #Predicate<ActionItem> { !$0.isDone }) private var looseEnds: [ActionItem]
    @Query private var notes: [Note]
    @State private var chatToDelete: Chat?
    @State private var showsAllChats = false

    enum Item: Hashable {
        case destination(Router.Destination)
        case note(UUID)
        case chat(UUID)
        case topic(String)
    }

    private var pinnedChats: [Chat] { chats.filter(\.isPinned) }
    private var recentChats: [Chat] { chats.filter { !$0.isPinned } }

    var body: some View {
        List {
            Section {
                ForEach(Router.Destination.allCases) { destination in
                    Label(destination.title, systemImage: destination.symbol)
                        .badge(badge(for: destination))
                        .sidebarRow(.destination(destination), selected: current, action: select)
                }
            }

            if !pinnedNotes.isEmpty || !pinnedChats.isEmpty {
                Section("Pinned") {
                    ForEach(pinnedNotes) { note in
                        Label { Text(note.displayTitle).lineLimit(1) } icon: { NoteDot(theme: note.theme) }
                            .sidebarRow(.note(note.id), selected: current, action: select)
                            .noteMenu(note)
                    }
                    ForEach(pinnedChats) { chat in
                        ChatRow(chat: chat).sidebarRow(.chat(chat.id), selected: current, action: select).contextMenu { chatMenu(chat) }
                    }
                }
            }

            if !recentChats.isEmpty {
                Section("Chats") {
                    ForEach(showsAllChats ? recentChats : Array(recentChats.prefix(5))) { chat in
                        ChatRow(chat: chat).sidebarRow(.chat(chat.id), selected: current, action: select).contextMenu { chatMenu(chat) }
                    }
                    if recentChats.count > 5 {
                        Button(showsAllChats ? "Show Fewer" : "Show \(recentChats.count - 5) More") {
                            withAnimation(.snappy) { showsAllChats.toggle() }
                        }
                        .buttonStyle(.plain)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            if !topics.isEmpty {
                Section("Topics") {
                    ForEach(topics, id: \.name) { topic in
                        Label(topic.name.capitalized, systemImage: "number")
                            .badge(topic.count)
                            .sidebarRow(.topic(topic.name), selected: current, action: select)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .confirmationDialog(
            "Delete this chat?", isPresented: Binding { chatToDelete != nil } set: { if !$0 { chatToDelete = nil } },
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { if let chatToDelete { delete(chatToDelete) } }
        } message: { Text("Its messages are deleted. Your notes stay.") }
    }

    // MARK: Selection

    /// The row that matches what the window shows.
    private var current: Item {
            if router.destination == .notes, let topic = router.topic { return .topic(topic) }
            if router.destination == .notes, let id = router.selectedNoteID, pinnedNotes.contains(where: { $0.id == id }) {
                return .note(id)
            }
            if router.destination == .ask, let id = router.chatID, chats.contains(where: { $0.id == id }) { return .chat(id) }
            return .destination(router.destination)
    }

    private func select(_ item: Item) {
            switch item {
            case .destination(let destination):
                // Ask from the top opens the newest chat, or a new one when there's none.
                if destination == .ask, router.destination != .ask, router.chatID == nil { router.chatID = chats.first?.id }
                router.show(destination)
            case .note(let id):
                if let note = pinnedNotes.first(where: { $0.id == id }) { router.open(note) }
            case .chat(let id):
                router.openChat(id)
            case .topic(let topic):
                router.show(topic: topic)
            }
    }

    private func badge(for destination: Router.Destination) -> Text? {
        switch destination {
        // A conversation carries on while you look at your notes, so it shows from anywhere.
        case .talk: talk.isOn ? Text("Live") : nil
        case .today: looseEnds.isEmpty ? nil : Text("\(looseEnds.count)")
        default: nil
        }
    }

    // MARK: Topics

    private struct Topic {
        var name: String
        var count: Int
    }

    /// What your notes keep coming back to: topics in at least two notes, most common first.
    private var topics: [Topic] {
        var counts: [String: Int] = [:]
        for note in notes {
            for topic in Set(note.topics.map { $0.lowercased() }) { counts[topic, default: 0] += 1 }
        }
        return counts.filter { $0.value >= 2 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(6)
            .map { Topic(name: $0.key, count: $0.value) }
    }

    // MARK: Chats

    @ViewBuilder private func chatMenu(_ chat: Chat) -> some View {
        Button(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin") {
            withAnimation(.snappy) { chat.isPinned.toggle() }
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { chatToDelete = chat }
    }

    private func delete(_ chat: Chat) {
        let id = chat.id
        let messages = (try? context.fetch(FetchDescriptor<ChatMessage>(predicate: #Predicate { $0.chatID == id }))) ?? []
        for message in messages { context.delete(message) }
        context.delete(chat)
        if router.chatID == id { router.chatID = nil }
        try? context.save()
    }
}

private struct ChatRow: View {
    let chat: Chat

    var body: some View {
        Label {
            Text(chat.title.isEmpty ? String(localized: "New chat") : chat.title).lineLimit(1)
        } icon: {
            Image(systemName: "bubble.left")
        }
        .help(chat.updatedAt.formatted(.relative(presentation: .named)))
    }
}

/// A note's color, small enough to sit where an icon goes.
private struct NoteDot: View {
    let theme: Theme?

    var body: some View {
        Circle()
            .fill(theme?.color ?? Color.secondary.opacity(0.5))
            .frame(width: 9, height: 9)
            .frame(width: 18, height: 18)
    }
}

private extension View {
    /// A sidebar row drawn by hand. The list's own selection takes the app's accent color, which is the
    /// near-white ink in dark mode, so the selected row turned white with white text on it.
    func sidebarRow(_ item: Sidebar.Item, selected: Sidebar.Item, action: @escaping (Sidebar.Item) -> Void) -> some View {
        SidebarRow(isSelected: item == selected, action: { action(item) }) { self }
    }
}

private struct SidebarRow<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content
                .font(.body.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Color.primary.opacity(isSelected ? 0.11 : isHovered ? 0.05 : 0),
                    in: .rect(cornerRadius: 8)
                )
                .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 1, leading: 2, bottom: 1, trailing: 2))
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
