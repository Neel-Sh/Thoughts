import Observation
import SwiftData
import SwiftUI

/// The one spoken conversation the app can have. It lives above the screens, so it carries on while you
/// look something up in your notes, and ends when you say so.
@Observable
final class TalkCenter {
    private(set) var session: VoiceSession?
    var isAskingPermission = false

    private let router: Router
    private let context: ModelContext
    private let settings: AssistantSettings

    init(router: Router, context: ModelContext, settings: AssistantSettings) {
        self.router = router
        self.context = context
        self.settings = settings
    }

    /// The microphone is on, or about to be.
    var isOn: Bool {
        switch session?.phase {
        case .preparing, .listening, .thinking, .speaking: true
        default: false
        }
    }

    /// Shows the Talk screen and starts talking, from a menu or another screen.
    func open() {
        router.show(.talk)
        if !isOn { start() }
    }

    func start() {
        let session = session ?? VoiceSession(context: context, settings: settings)
        self.session = session
        Task {
            // Asked again here in case the app was opened offline. Someone who said no keeps the voice on the Mac.
            if session.live == nil, !settings.usesLiveVoice, settings.hasAccessCode, settings.allowsCloud != false {
                session.prepareToTalk()
                let isReached = await settings.refresh()
                guard self.session === session else { return }
                guard isReached else { return session.reportNoLiveVoice() }
            }
            if settings.needsPermission {
                isAskingPermission = true
            } else {
                session.begin(.talk)
            }
        }
    }

    func end() {
        session?.end()
        session = nil
    }
}

/// What a conversation needs from the window, whichever screen is showing.
struct TalkPresenter: ViewModifier {
    @Bindable var talk: TalkCenter
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        let live = talk.session?.live
        content
            .cloudPermission(isPresented: $talk.isAskingPermission) { talk.start() }
            // Nothing is deleted by voice alone.
            .alert(
                "Delete “\(live?.noteToDelete?.displayTitle ?? "")”?",
                isPresented: Binding { live?.noteToDelete != nil } set: { if !$0 { live?.answerDeletion(false) } }
            ) {
                Button("Delete", role: .destructive) { live?.answerDeletion(true) }
                Button("Keep", role: .cancel) { live?.answerDeletion(false) }
            } message: { Text("This can't be undone.") }
            .onChange(of: live?.hasEnded) { _, hasEnded in if hasEnded == true { talk.end() } }
            // The voice can open a note. The conversation carries on beside it.
            .onChange(of: talk.session?.openNotes.last?.id) { _, id in
                if let note = talk.session?.openNotes.last, note.id == id { router.open(note) }
            }
            // The menu bar keeps the app running. A closed window shouldn't leave the microphone on.
            .onDisappear(perform: talk.end)
    }
}

/// A whole screen for talking things through: the orb, and what was said underneath it.
struct TalkScreen: View {
    @Environment(TalkCenter.self) private var talk

    var body: some View {
        Group {
            if let session = talk.session, session.phase != .idle {
                TalkStage(session: session)
            } else {
                TalkWelcome()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .animation(.smooth(duration: 0.4), value: talk.session == nil)
    }
}

private struct TalkWelcome: View {
    @Environment(TalkCenter.self) private var talk
    @Environment(AssistantSettings.self) private var settings

    var body: some View {
        VStack(spacing: 0) {
            ThoughtOrb(theme: .ideas, size: 200).padding(.bottom, 44)
            VStack(spacing: 10) {
                Text("Talk it through").font(.system(size: 32, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(settings.usesLiveVoice
                    ? "Think out loud with your notes. Ask what you wrote, or have something written down, changed or found."
                    : "Think out loud with your notes. Ask a question and hear the answer.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            Button(action: talk.start) {
                Label("Start Talking", systemImage: "waveform").font(.body.weight(.medium)).frame(width: 150, height: 30)
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(Color.onAccent)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 32)
            VStack(spacing: 6) {
                Text(settings.usesLiveVoice
                    ? "A live conversation with OpenAI."
                    : "Answered on this Mac and read aloud.")
                if settings.canUnlock, !settings.hasAccessCode {
                    SettingsLink { Text("An access code unlocks live conversation with OpenAI") }
                        .buttonStyle(.link)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.top, 20)
        }
        .padding(Layout.margin)
        // Sits a little above the middle, where the eye rests.
        .padding(.bottom, 40)
    }
}

private struct TalkStage: View {
    let session: VoiceSession
    @State private var shownAction: UUID?
    @Environment(TalkCenter.self) private var talk

    private var action: NoteAction? { session.live?.actions.last { $0.id == shownAction } }

    var body: some View {
        VStack(spacing: 0) {
            TalkOrb(session: session).padding(.top, 28).padding(.bottom, 20)
            TalkStatus(session: session).padding(.bottom, 12)
            TalkWords(session: session)
            VStack(spacing: 14) {
                if let action, let live = session.live {
                    ActionPill(action: action, onOpen: { session.openNotes.append($0) }, onUndo: { live.undo(action) })
                        .transition(.blurReplace)
                }
                TalkControls(session: session)
            }
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .animation(.smooth(duration: 0.35), value: shownAction)
        .animation(.smooth(duration: 0.35), value: session.phase)
        .task(id: session.live?.actions.last?.id) {
            guard let id = session.live?.actions.last?.id, id != shownAction else { return }
            shownAction = id
            AccessibilityNotification.Announcement(action.map { "\($0.title): \($0.detail)" } ?? "").post()
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { shownAction = nil }
        }
    }
}

/// The glass orb, moved by whoever is talking. Clicking it cuts a reply short.
/// Reads the level on its own, so only the orb redraws as it changes.
private struct TalkOrb: View {
    let session: VoiceSession

    var body: some View {
        Button(action: session.interrupt) {
            ThoughtOrb(theme: .ideas, size: 170, level: level, isBusy: session.phase == .thinking || session.phase == .preparing)
                .contentShape(.circle)
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityElement()
        .accessibilityLabel("Conversation")
        .accessibilityHint(session.phase == .speaking ? "Interrupts the reply" : "")
    }

    private var level: Double {
        if let live = session.live { return live.level }
        return switch session.phase {
        case .listening: min(session.listener.level * 1.2, 1)
        // The Mac's own voice doesn't report how loud it is.
        case .speaking: 0.4
        default: 0
        }
    }
}

private struct TalkStatus: View {
    let session: VoiceSession

    private var text: String {
        switch session.phase {
        case .idle, .saving: ""
        case .preparing: String(localized: "Getting ready")
        case .listening: String(localized: "Listening")
        case .thinking: String(localized: "Thinking")
        case .speaking: String(localized: "Speaking")
        case .paused: String(localized: "Paused. The microphone is off.")
        case .failed(let failure): failure.message
        }
    }

    var body: some View {
        Text(text)
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440, minHeight: 20)
            .contentTransition(.opacity)
            .animation(.smooth, value: text)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// The back and forth, newest at the bottom.
private struct TalkWords: View {
    let session: VoiceSession

    /// What is being said right now, before it has been answered. The live voice sends words only when a turn ends.
    private var hearing: String? {
        guard session.live == nil, session.phase == .listening, !session.listener.text.isEmpty else { return nil }
        return session.listener.text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if session.lines.isEmpty, hearing == nil {
                    Text("Say anything. Try “What was I worried about last week?”")
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                }
                ForEach(session.lines) { line in
                    TalkLine(text: line.text, isFromUser: line.isFromUser)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if let hearing { TalkLine(text: hearing, isFromUser: true).opacity(0.55) }
            }
            .font(.title3)
            .padding(.vertical, 16)
            .readingColumn(560)
            .animation(.smooth(duration: 0.3), value: session.lines)
        }
        // A short conversation starts under the orb; a long one keeps its newest words in view.
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
        // Words fade out under the orb rather than being cut off by it.
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08)], startPoint: .top, endPoint: .bottom)
        }
    }
}

private struct TalkLine: View {
    let text: String
    let isFromUser: Bool

    var body: some View {
        if isFromUser {
            Text(text)
                .foregroundStyle(Color.onAccent)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.ink, in: .rect(cornerRadius: 20))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 80)
                .accessibilityLabel("You said: \(text)")
        } else {
            Text(text)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 40)
        }
    }
}

private struct TalkControls: View {
    let session: VoiceSession
    @Environment(TalkCenter.self) private var talk
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 12) {
            switch session.phase {
            case .paused:
                VoiceButton("End", isMain: false, action: talk.end)
                VoiceButton("Keep Talking", action: talk.start)
            case .failed(let failure):
                VoiceButton("Close", isMain: false, action: talk.end)
                if failure.offersSettings {
                    VoiceButton("Open Settings") {
                        openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                    }
                } else if failure.canRetry {
                    VoiceButton("Try Again", action: talk.start)
                }
            default:
                VoiceButton("End", isMain: false, action: talk.end)
            }
        }
        .frame(height: 44)
    }
}

/// What the voice just changed, with a moment to look at it or take it back.
private struct ActionPill: View {
    let action: NoteAction
    let onOpen: (Note) -> Void
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if let note = action.note { onOpen(note) }
            } label: {
                Label(action.title, systemImage: action.symbol).frame(minHeight: 40).contentShape(.rect)
            }
            .disabled(action.note == nil)
            Button(action.isUndone ? "Undone" : "Undo", action: onUndo)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .contentShape(.rect)
                .disabled(action.isUndone)
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.plain)
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}
