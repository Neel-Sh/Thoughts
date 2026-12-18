import SwiftData
import SwiftUI

/// Setup ends by using the app: write one thing and see what it makes of it.
struct FirstThoughtView: View {
    /// Once something is saved there is nothing left to go back to or skip.
    @Binding var hasSaved: Bool
    let onFinish: () -> Void

    @State private var text = ""
    @State private var guess: Theme?
    @State private var note: Note?
    @State private var isReading = false
    @FocusState private var isFocused: Bool
    @Environment(\.modelContext) private var context

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// A starter phrase on its own isn't a thought yet.
    private var canSave: Bool { !trimmed.isEmpty && !ThoughtComposer.openers.contains { $0.trimmingCharacters(in: .whitespaces) == trimmed } }
    /// The full reading once it's in, the quick guess until then.
    private var theme: Theme? { note?.theme ?? guess }
    private var isDone: Bool { note != nil && !isReading }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 44) {
                        ThoughtOrb(theme: theme)
                            .scaleEffect(isReading ? 0.92 : 1)
                        message
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 32)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            if isDone {
                Button("Open Thoughts", action: onFinish)
                    .buttonStyle(InkButtonStyle())
                    .frame(maxWidth: OnboardingType.buttonWidth)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            } else {
                ThoughtComposer(text: $text, isFocused: $isFocused, isReading: isReading, canSave: canSave, onSave: save)
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.4), value: isReading)
        .animation(.smooth(duration: 0.5), value: guess)
        .sensoryFeedback(.success, trigger: isDone) { $1 }
        .task(id: text) {
            // Quick word rules while typing; the full reading happens on save.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let words = text
            let theme = await Task.detached { NoteAnalyzer.rules(for: words).theme }.value
            if !Task.isCancelled { guess = theme }
        }
    }

    @ViewBuilder private var message: some View {
        if isDone {
            VStack(spacing: 12) {
                if let theme {
                    Text("Filed under \(Text(theme.title).foregroundStyle(theme.inkColor))")
                } else {
                    Text("Saved")
                }
                Text("It's in your notes now. Thoughts will bring it back when you write something that connects to it.")
                    .font(OnboardingType.body)
                    .foregroundStyle(.secondary)
            }
            .font(OnboardingType.headline)
            .multilineTextAlignment(.center)
            .transition(.blurReplace)
        } else {
            Text(isReading ? "Reading it" : "What's on your mind?")
                .font(OnboardingType.headline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func save() {
        guard canSave, !isReading else { return }
        isFocused = false
        let note = Note(body: trimmed)
        context.insert(note)
        try? context.save()
        self.note = note
        isReading = true
        withAnimation(.smooth(duration: 0.3)) { hasSaved = true }
        Task {
            await NoteProcessor.process(note)
            isReading = false
        }
        Task {
            // The note is already saved, so a slow reading carries on behind the result.
            try? await Task.sleep(for: .seconds(3))
            isReading = false
        }
    }
}

private struct ThoughtComposer: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let isReading: Bool
    let canSave: Bool
    let onSave: () -> Void

    static let openers = [
        String(localized: "I have an idea for "), String(localized: "I need to "), String(localized: "Today I learned "),
        String(localized: "I feel "),
    ]

    var body: some View {
        VStack(spacing: 0) {
            if text.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Self.openers, id: \.self) { opener in
                            Button {
                                text = opener
                                isFocused.wrappedValue = true
                            } label: {
                                Text(opener.trimmingCharacters(in: .whitespaces) + "…")
                                    .font(OnboardingType.detail.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .background(Color.chip, in: .rect(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .scrollIndicators(.hidden)
                .padding(.top, 12)
                .transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: 12) {
                TextField("Write anything", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(OnboardingType.body)
                    #if os(macOS)
                    // Return saves, the way it sends in a chat.
                    .onSubmit(onSave)
                    #endif
                    .lineLimit(1...6)
                    .focused(isFocused)
                    .disabled(isReading)
                    .padding(.vertical, 11)
                    .accessibilityIdentifier("first-thought")
                if isReading {
                    WaitingRing().frame(width: 28, height: 28).padding(8).geometryGroup().accessibilityLabel("Reading it")
                } else {
                    Button(action: onSave) {
                        Image(systemName: "arrow.up")
                            .font(OnboardingType.body.weight(.semibold))
                            .foregroundStyle(canSave ? .white : .secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                            .glassEffect(canSave ? InkButtonStyle.glass.interactive() : ClearGlassButtonStyle.glass, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSave)
                    .accessibilityLabel("Save thought")
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
        }
        .background(Color.card, in: .rect(cornerRadius: 28))
        .clipShape(.rect(cornerRadius: 28))
        .animation(.smooth(duration: 0.25), value: text.isEmpty)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }
}
