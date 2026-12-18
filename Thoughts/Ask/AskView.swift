import SwiftData
import SwiftUI

/// Chat with your notes.
struct AskView: View {
    @Query(sort: \ChatMessage.createdAt) private var messages: [ChatMessage]
    @Query private var notes: [Note]
    @Environment(\.modelContext) private var context
    @Environment(AssistantSettings.self) private var settings
    @Environment(Router.self) private var router
    @State private var model = AskModel()
    @State private var isConfirmingClear = false
    /// A question waiting for the person to decide where it may be answered.
    @State private var heldQuestion: String?
    @State private var isAskingPermission = false

    var body: some View {
        NavigationStack {
            MessageList(messages: messages, model: model, notes: notes, onAsk: ask, onRetry: retry)
                .background(Color(.systemGroupedBackground))
                .navigationTitle("Ask")
                .toolbarTitleDisplayMode(.inlineLarge)
                .navigationDestination(for: Note.self) { NoteView(note: $0) }
                .toolbar {
                    if !messages.isEmpty {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("New chat", systemImage: "square.and.pencil") { isConfirmingClear = true }
                                .confirmationDialog("Start a new chat?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                                    Button("Clear this chat", role: .destructive, action: clear)
                                } message: { Text("This chat will be deleted. Your notes stay.") }
                        }
                    }
                }
                .safeAreaBar(edge: .bottom) {
                    Composer(isAnswering: model.isAnswering, onSend: ask, onStop: model.stop)
                }
                .cloudPermission(isPresented: $isAskingPermission) {
                    if let heldQuestion { send(heldQuestion) }
                    heldQuestion = nil
                }
        }
    }

    private func ask(_ question: String) {
        guard !settings.needsPermission else {
            heldQuestion = question
            isAskingPermission = true
            return
        }
        send(question)
    }

    private func send(_ question: String) {
        let focus = router.focusedNote
        router.focusedNote = nil
        let history = messages.map { AssistantTurn(isFromUser: $0.isFromUser, text: $0.text) }
        context.insert(ChatMessage(isFromUser: true, text: question))
        model.ask(question, about: focus, history: history, notes: notes, settings: settings, context: context)
    }

    /// Asks the last question again after a failure, without repeating it in the chat.
    private func retry() {
        guard let last = messages.last, last.isFromUser else { return }
        let history = messages.dropLast().map { AssistantTurn(isFromUser: $0.isFromUser, text: $0.text) }
        model.ask(last.text, about: model.focus, history: history, notes: notes, settings: settings, context: context)
    }

    private func clear() {
        model.stop()
        model.problem = nil
        for message in messages { context.delete(message) }
    }
}

private struct MessageList: View {
    let messages: [ChatMessage]
    let model: AskModel
    let notes: [Note]
    let onAsk: (String) -> Void
    let onRetry: () -> Void

    var body: some View {
        if messages.isEmpty {
            AskWelcome(hasNotes: !notes.isEmpty, onAsk: onAsk)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ForEach(messages) { message in
                        if message.isFromUser {
                            QuestionBubble(text: message.text)
                        } else {
                            ReplyView(
                                text: message.text,
                                sources: message.noteIDs.compactMap { id in notes.first { $0.id == id } },
                                providerName: message.providerName
                            )
                        }
                    }
                    if model.isAnswering { PendingReply(text: model.partial) }
                    if let problem = model.problem { ProblemRow(message: problem, onRetry: onRetry) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.top, for: .alignment)
            .scrollDismissesKeyboard(.interactively)
        }
    }
}

private struct AskWelcome: View {
    let hasNotes: Bool
    let onAsk: (String) -> Void

    private let suggestions: [LocalizedStringResource] = [
        "What's been on my mind lately?", "What was I worried about last month?", "Which ideas did I never follow up on?",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(hasNotes ? "Ask your notes anything, or ask who you were a month ago." : "Once you have a few notes, you can ask about them here.")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if hasNotes {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(suggestions, id: \.key) { suggestion in
                            Button { onAsk(String(localized: suggestion)) } label: {
                                Text(suggestion)
                                    .multilineTextAlignment(.leading)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
                            }
                            .buttonStyle(PressableCardStyle())
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct QuestionBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(Color(.systemBackground))
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(Color.accentColor, in: .rect(cornerRadius: 22))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 48)
            .accessibilityLabel("You asked: \(text)")
    }
}

private struct ReplyView: View {
    let text: String
    let sources: [Note]
    let providerName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).lineSpacing(4).textSelection(.enabled)
            if !sources.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sources) { note in
                        NavigationLink(value: note) { SourceChip(title: note.displayTitle, date: note.createdAt, theme: note.theme) }
                            .buttonStyle(PressableCardStyle())
                    }
                }
            }
            if let providerName { Text(providerName).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SourceChip: View {
    let title: String
    let date: Date
    let theme: Theme?

    var body: some View {
        HStack(spacing: 8) {
            if let theme { ThemeDot(theme: theme) }
            Text(title).lineLimit(1)
            Text(date, format: .dateTime.day().month()).foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Color(.secondarySystemGroupedBackground), in: .capsule)
    }
}

private struct PendingReply: View {
    let text: String

    var body: some View {
        if text.isEmpty {
            HStack(spacing: 10) {
                ProgressView()
                Text("Looking through your notes").foregroundStyle(.secondary)
            }
        } else {
            Text(text).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ProblemRow: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            Button("Try again", action: onRetry).buttonStyle(.bordered)
        }
    }
}

private struct Composer: View {
    let isAnswering: Bool
    let onSend: (String) -> Void
    let onStop: () -> Void
    @Environment(CaptureCenter.self) private var capture
    @Environment(Router.self) private var router
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var question: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                if let note = router.focusedNote {
                    FocusedNoteChip(title: note.displayTitle) { router.focusedNote = nil }
                }
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("Ask your notes", text: $text, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($isFocused)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)
                        .frame(minHeight: 48)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
                    ComposerButton(isAnswering: isAnswering, canSend: !question.isEmpty, onSend: send, onStop: onStop) {
                        isFocused = false
                        capture.cover = .voiceChat
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .onChange(of: router.focusedNote?.id, initial: true) { _, id in if id != nil { isFocused = true } }
    }

    private func send() {
        guard !question.isEmpty else { return }
        onSend(question)
        text = ""
    }
}

/// One button with three jobs: stop while answering, send when there's text, otherwise talk.
private struct ComposerButton: View {
    let isAnswering: Bool
    let canSend: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    let onTalk: () -> Void

    private var isProminent: Bool { isAnswering || canSend }
    private var symbol: String { isAnswering ? "stop.fill" : canSend ? "arrow.up" : "waveform" }
    private var label: LocalizedStringKey { isAnswering ? "Stop" : canSend ? "Send" : "Talk instead" }

    var body: some View {
        Button {
            if isAnswering { onStop() } else if canSend { onSend() } else { onTalk() }
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isProminent ? Color(.systemBackground) : .primary)
                .frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(isProminent ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }
}

private struct FocusedNoteChip: View {
    let title: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text("About “\(title)”").lineLimit(1)
            Button("Remove", systemImage: "xmark", action: onRemove)
                .labelStyle(.iconOnly)
                .font(.caption.weight(.bold))
                .frame(width: 44, height: 40)
                .contentShape(.rect)
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .padding(.leading, 16)
        .glassEffect(.regular, in: .capsule)
    }
}
