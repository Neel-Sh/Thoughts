import SwiftData
import SwiftUI

/// Dictation in a sheet: say whatever is on your mind and it becomes a note. Talking has its own screen.
struct VoiceModeView: View {
    @State private var session: VoiceSession?
    /// Goes up to start again.
    @State private var attempt = 0
    @Environment(\.modelContext) private var context
    @Environment(AssistantSettings.self) private var settings
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Dictate").font(.headline)
                HStack {
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(Color.primary.opacity(0.08), in: .circle)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
                    .accessibilityLabel("Close")
                }
            }
            .padding(16)
            Group {
                if let session {
                    NoteStage(session: session, onOpen: open) { attempt += 1 }
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 520, height: 600)
        .background(Color.page)
        .task(id: attempt) {
            let session = session ?? VoiceSession(context: context, settings: settings)
            self.session = session
            session.begin(.note)
        }
        .onDisappear { session?.end() }
    }

    private func close() {
        session?.end()
        dismiss()
    }

    private func open(_ note: Note) {
        router.open(note)
        close()
    }
}

private struct NoteStage: View {
    let session: VoiceSession
    let onOpen: (Note) -> Void
    let onRestart: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            NoteWords(session: session, onOpen: onOpen)
            VoiceWaveform(listener: session.listener, isActive: session.phase == .listening)
                .frame(height: 64)
                .padding(.bottom, 20)
            VStack(spacing: 16) {
                VoiceStatus(phase: session.phase, hasSaved: session.savedNote != nil)
                VoiceControls(session: session, onRestart: onRestart, onDone: { dismiss() })
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
    }
}

// MARK: Note

private struct NoteWords: View {
    let session: VoiceSession
    let onOpen: (Note) -> Void

    var body: some View {
        ScrollView {
            Group {
                if let note = session.savedNote {
                    Button { onOpen(note) } label: {
                        NoteRow(note: note).padding(.vertical, 14).card().contentShape(.rect)
                    }
                    .buttonStyle(PressableCardStyle())
                } else if session.listener.text.isEmpty {
                    Text("Say whatever's on your mind. It doesn't need to make sense yet.").font(.title3).foregroundStyle(.secondary)
                } else {
                    Text(session.listener.text).font(.title3.weight(.medium)).lineSpacing(4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The last few seconds of your voice, drifting by while a note is recorded.
private struct VoiceWaveform: View {
    let listener: SpeechListener
    let isActive: Bool
    @State private var history = LevelHistory()

    var body: some View {
        TimelineView(.animation(paused: !isActive)) { timeline in
            let offset = history.advance(to: timeline.date, level: listener.level)
            Canvas { context, size in
                let step = size.width / Double(LevelHistory.count - 1)
                for (index, level) in history.levels.enumerated() {
                    let x = (Double(index) - offset) * step
                    let height = 4 + level * (size.height - 4)
                    // Fades where the sound comes in and where it leaves.
                    let edge = min(x, size.width - x) / (size.width * 0.18)
                    let bar = CGRect(x: x - 1.5, y: (size.height - height) / 2, width: 3, height: height)
                    context.opacity = min(max(edge, 0), 1) * (0.3 + level * 0.7)
                    context.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: .color(.primary))
                }
            }
        }
        .opacity(isActive ? 1 : 0.35)
        .animation(.smooth, value: isActive)
        .accessibilityHidden(true)
    }
}

/// Not observed: the timeline already redraws every frame.
private final class LevelHistory {
    static let count = 56
    private static let interval = 0.05
    private(set) var levels = [Double](repeating: 0, count: LevelHistory.count)
    private var last: Date?

    /// Takes a new reading every 50 ms and returns how far along the next one is, for smooth scrolling.
    func advance(to date: Date, level: Double) -> Double {
        guard let last, date.timeIntervalSince(last) < 1 else {
            last = date
            return 0
        }
        var elapsed = date.timeIntervalSince(last)
        while elapsed >= Self.interval {
            levels.removeFirst()
            levels.append(level)
            elapsed -= Self.interval
            self.last = date.addingTimeInterval(-elapsed)
        }
        return elapsed / Self.interval
    }
}

// MARK: Status and buttons

struct VoiceStatus: View {
    let phase: VoiceSession.Phase
    let hasSaved: Bool

    private var text: String {
        switch phase {
        case .idle: hasSaved ? String(localized: "Saved to your notes") : ""
        case .preparing: String(localized: "Getting ready")
        case .listening: String(localized: "Listening")
        case .thinking, .speaking: ""
        case .saving: String(localized: "Turning it into a note")
        case .paused: String(localized: "Paused. The microphone is off.")
        case .failed(let failure): failure.message
        }
    }

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .contentTransition(.opacity)
            .animation(.smooth, value: text)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

private struct VoiceControls: View {
    let session: VoiceSession
    let onRestart: () -> Void
    let onDone: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 12) {
            switch session.phase {
            case .listening:
                VoiceButton("Save note", action: session.finishNote).disabled(session.listener.text.isEmpty)
            case .paused:
                VoiceButton("Keep talking", action: onRestart)
            case .failed(let failure):
                if failure.offersSettings {
                    VoiceButton("Open Settings") { openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!) }
                } else if failure.canRetry {
                    VoiceButton("Try again", action: onRestart)
                }
            case .idle where session.savedNote != nil:
                VoiceButton("Another", isMain: false, action: onRestart)
                VoiceButton("Done", action: onDone)
            case .saving:
                ProgressView().controlSize(.large)
            default:
                Color.clear
            }
        }
        .frame(height: 56)
    }
}

/// Every button in voice mode is the same size.
struct VoiceButton: View {
    let title: LocalizedStringKey
    var isMain = true
    let action: () -> Void

    init(_ title: LocalizedStringKey, isMain: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.isMain = isMain
        self.action = action
    }

    var body: some View {
        let label = Text(title).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8).frame(width: 124, height: 28)
        if isMain {
            Button(action: action) { label }.buttonStyle(.glassProminent).foregroundStyle(Color.onAccent)
        } else {
            Button(action: action) { label }.buttonStyle(.glass).tint(nil)
        }
    }
}
