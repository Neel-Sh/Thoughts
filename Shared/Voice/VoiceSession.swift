import Foundation
import Observation
import SwiftData

/// Runs voice mode: either one long ramble that becomes a note, or a back-and-forth about your notes.
///
/// Talking is a live conversation when the backend offers one (`LiveTalk`). Otherwise each question is
/// transcribed on the device, answered, and read aloud.
@Observable
final class VoiceSession {
    enum Mode: String, CaseIterable, Identifiable {
        case note, talk
        var id: String { rawValue }
    }

    enum Phase: Equatable {
        case idle, preparing, listening, thinking, speaking, saving, paused
        case failed(Failure)
    }

    struct Failure: Equatable {
        var message: String
        var canRetry = true
        var offersSettings = false

        init(message: String) { self.message = message }

        init(_ error: Error) {
            message = error.localizedDescription
            let problem = error as? SpeechListener.Problem
            offersSettings = problem == .microphoneDenied
            canRetry = problem != .microphoneDenied && problem != .unsupported
        }
    }

    /// One thing somebody said, for screens that show the conversation.
    struct Line: Identifiable, Equatable {
        let id = UUID()
        var isFromUser: Bool
        var text: String
        var date = Date.now
    }

    var phase: Phase { live?.phase ?? ownPhase }
    /// What has been said so far, oldest first.
    var lines: [Line] { live?.lines ?? ownLines }
    private var ownLines: [Line] = []
    private(set) var live: LiveTalk?
    private(set) var savedNote: Note?
    /// Notes opened over voice mode, by a tap or by asking for them.
    var openNotes: [Note] = []
    private var ownPhase: Phase = .idle
    let listener = SpeechListener()

    private let context: ModelContext
    private let settings: AssistantSettings
    private let voice: any SpeakingVoice
    private var turns: [AssistantTurn] = []
    private var work: Task<Void, Never>?
    /// How long a pause means "your turn".
    private let pause: Duration = .milliseconds(1600)

    init(context: ModelContext, settings: AssistantSettings) {
        self.context = context
        self.settings = settings
        voice = settings.makeVoice()
    }

    func begin(_ mode: Mode) {
        work?.cancel()
        voice.stop()
        if mode == .talk, let live {
            // Picks up the conversation where it paused.
            live.start()
            return
        }
        live?.close()
        live = nil
        if mode == .talk, settings.usesLiveVoice {
            savedNote = nil
            let live = LiveTalk(
                context: context,
                onOpen: { [weak self] note in if self?.openNotes.last !== note { self?.openNotes.append(note) } },
                onWillDelete: { [weak self] in await self?.leave($0) }
            )
            self.live = live
            work = Task {
                // One microphone at a time.
                await listener.cancel()
                if !Task.isCancelled { live.start() }
            }
            return
        }
        work = Task {
            await listener.cancel()
            guard !Task.isCancelled else { return }
            savedNote = nil
            ownPhase = .preparing
            do {
                try await listener.start()
                guard !Task.isCancelled else { return }
                ownPhase = .listening
                if mode == .talk { try await converse() }
            } catch is CancellationError {
                // Replaced by a newer request or closed.
            } catch {
                ownPhase = .failed(Failure(error))
            }
        }
    }

    /// Puts everything on hold while the backend is asked who speaks.
    func prepareToTalk() {
        end()
        ownPhase = .preparing
    }

    /// Says why there is no live voice, rather than quietly answering with the phone's own.
    func reportNoLiveVoice() {
        ownPhase = .failed(Failure(message: String(localized: "Couldn't reach the live voice. Check your connection and try again.")))
    }

    /// Steps back from a note that is about to be deleted.
    private func leave(_ note: Note) async {
        guard openNotes.contains(where: { $0 === note }) else { return }
        openNotes.removeAll { $0 === note }
        // The page has to be gone first: it saves what was typed as it closes.
        try? await Task.sleep(for: .milliseconds(600))
    }

    func end() {
        work?.cancel()
        voice.stop()
        live?.close()
        live = nil
        ownPhase = .idle
        Task { await listener.cancel() }
    }

    /// Cuts the spoken reply short and goes back to listening.
    func interrupt() {
        if let live { live.interrupt() } else if phase == .speaking { voice.stop() }
    }

    // MARK: Note

    /// Keeps the words even if tidying fails: the raw transcript is saved first.
    func finishNote() {
        guard phase == .listening else { return }
        ownPhase = .saving
        work = Task {
            let transcript = await listener.stop()
            guard !transcript.isEmpty else {
                #if os(macOS)
                ownPhase = .failed(Failure(message: String(localized: "I didn't catch any words. Try again a little closer to the microphone.")))
                #else
                ownPhase = .failed(Failure(message: String(localized: "I didn't catch any words. Try again a little closer to the phone.")))
                #endif
                return
            }
            let note = Note(body: transcript, source: .voice)
            context.insert(note)
            try? context.save()

            if let tidied = try? await settings.provider.tidy(transcript), !tidied.isEmpty {
                note.originalTranscript = transcript
                note.body = tidied.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            await NoteProcessor.process(note)
            savedNote = note
            ownPhase = .idle
        }
    }

    // MARK: Talk

    private func converse() async throws {
        while !Task.isCancelled {
            let question = try await nextQuestion()
            ownPhase = .thinking

            let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
            let answer = try await Conversation.ask(
                question, history: turns, notes: notes, provider: settings.provider, isSpoken: true
            ) { _ in }
            turns += [AssistantTurn(isFromUser: true, text: question), AssistantTurn(isFromUser: false, text: answer.text)]
            ownLines += [Line(isFromUser: true, text: question), Line(isFromUser: false, text: answer.text)]
            context.insert(ChatMessage(isFromUser: true, text: question))
            context.insert(ChatMessage(isFromUser: false, text: answer.text, noteIDs: answer.noteIDs, providerName: settings.activeName))
            try? context.save()

            ownPhase = .speaking
            await voice.speak(answer.text)
            try Task.checkCancellation()
            try await listener.start()
            ownPhase = .listening
        }
    }

    /// Waits until something was said and followed by a pause.
    private func nextQuestion() async throws -> String {
        var heard = ""
        var lastChange = ContinuousClock.now
        while true {
            try await Task.sleep(for: .milliseconds(120))
            if listener.text != heard {
                heard = listener.text
                lastChange = .now
            } else if !heard.isEmpty, ContinuousClock.now - lastChange > pause {
                let question = await listener.stop()
                if !question.isEmpty { return question }
                try await listener.start()
                heard = ""
            }
        }
    }
}
