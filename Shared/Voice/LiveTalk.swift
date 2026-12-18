import AVFoundation
import Foundation
import Observation
import SwiftData

/// A live spoken conversation with OpenAI that can also act in the app.
///
/// Both sides can talk at any time. OpenAI decides when someone has finished a thought; this class plays the
/// replies, goes quiet when it's talked over, and carries out what the voice asks for.
@Observable
final class LiveTalk {
    private(set) var phase: VoiceSession.Phase = .preparing
    private(set) var actions: [NoteAction] = []
    /// What has been said so far, oldest first.
    private(set) var lines: [VoiceSession.Line] = []
    /// A note the voice wants to delete, waiting for a tap.
    private(set) var noteToDelete: Note?
    /// Set once the person has said goodbye and the farewell has been spoken.
    private(set) var hasEnded = false
    private var speakerLevel = 0.0
    private var microphoneLevel = 0.0

    /// How loud whoever is talking is, from 0 to 1.
    var level: Double {
        switch phase {
        case .speaking: speakerLevel
        // Leaves out the hum of a quiet room.
        case .listening: max(0, (microphoneLevel - 0.2) / 0.8)
        default: 0
        }
    }

    private let context: ModelContext
    private let onOpen: (Note) -> Void
    private let onWillDelete: (Note) async -> Void
    @ObservationIgnored private lazy var tools = makeTools()
    @ObservationIgnored private var connection: RealtimeConnection?
    @ObservationIgnored private var audio: CallAudio?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var deletionAnswer: CheckedContinuation<Bool, Never>?

    /// What was said, so a conversation can pick up after a pause.
    @ObservationIgnored private var turns: [(date: Date, turn: AssistantTurn)] = []
    @ObservationIgnored private var isHearing = false
    @ObservationIgnored private var inputDates: [String: Date] = [:]
    @ObservationIgnored private var activeResponse: String?
    /// The reply that was talked over. Audio for it can still be on its way.
    @ObservationIgnored private var mutedResponse: String?
    @ObservationIgnored private var runningTools = 0
    @ObservationIgnored private var owesResponse = false
    @ObservationIgnored private var endsAfterReply = false
    @ObservationIgnored private var lastActivity = ContinuousClock.now
    @ObservationIgnored private var startedAt = ContinuousClock.now

    /// An open line costs money and keeps the microphone on, so it closes after a long silence.
    private static let patience: Duration = .seconds(120)
    /// Longer than this and it pauses at the next quiet moment. Left by a radio, it would otherwise never stop.
    private static let longestConversation: Duration = .seconds(600)
    /// Stands in for a reply's identifier until the reply has started.
    private static let requested = "requested"

    init(
        context: ModelContext, onOpen: @escaping (Note) -> Void, onWillDelete: @escaping (Note) async -> Void
    ) {
        self.context = context
        self.onOpen = onOpen
        self.onWillDelete = onWillDelete
    }

    // MARK: Starting and stopping

    func start() {
        close()
        phase = .preparing
        lastActivity = .now
        startedAt = .now
        tasks = [
            Task { await converse() },
            Task {
                try? await Task.sleep(for: .seconds(20))
                if !Task.isCancelled, phase == .preparing { fail(AssistantError.unavailable) }
            },
            Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(10))
                    let isWaiting = phase == .listening || noteToDelete != nil
                    guard !Task.isCancelled else { return }
                    let length = ContinuousClock.now - startedAt
                    let isQuiet = isWaiting && !isHearing
                    if isQuiet, .now - lastActivity > Self.patience || length > Self.longestConversation {
                        pause()
                    } else if length > Self.longestConversation + .seconds(120) {
                        // Never quiet for two minutes past the limit: that isn't a conversation.
                        pause()
                    }
                }
            },
            Task {
                // A phone call or another app took the microphone.
                guard let name = CallAudio.interruption else { return }
                let changes = NotificationCenter.default.notifications(named: name).map { _ in () }
                for await _ in changes { if let audio, !audio.isRunning { pause() } }
            },
        ]
    }

    /// Hangs up but remembers what was said. `start()` carries on from there.
    func pause() {
        switch phase {
        case .idle, .paused, .failed: return
        default: break
        }
        close()
        phase = .paused
    }

    func close() {
        tasks.forEach { $0.cancel() }
        tasks = []
        answerDeletion(false)
        connection?.close()
        connection = nil
        audio?.stop()
        audio = nil
        (isHearing, owesResponse, endsAfterReply) = (false, false, false)
        (activeResponse, mutedResponse) = (nil, nil)
        (runningTools, speakerLevel, microphoneLevel) = (0, 0, 0)
    }

    private func fail(_ error: Error) {
        close()
        phase = .failed(VoiceSession.Failure(error))
    }

    private func converse() async {
        do {
            guard await AVAudioApplication.requestRecordPermission() else { throw SpeechListener.Problem.microphoneDenied }
            let connection = try await Cloud.openVoice()
            guard !Task.isCancelled else { return connection.close() }
            self.connection = connection
            for try await event in connection.events { try handle(event) }
            throw AssistantError.unavailable
        } catch {
            guard !Task.isCancelled else { return }
            fail(error is SpeechListener.Problem || error is AssistantError ? error : AssistantError(error))
        }
    }

    private func openAudio(_ connection: RealtimeConnection) throws {
        let audio = CallAudio(
            onSpeech: { connection.send(audio: $0) },
            onPlayback: { [weak self] in self?.playbackChanged($0) }
        )
        self.audio = audio
        try audio.start()
        tasks.append(Task { [weak self] in
            for await value in audio.microphoneLevels { self?.microphoneLevel = value }
        })
    }

    /// Tells a new line what was said on the one before it.
    private func recall(_ connection: RealtimeConnection) {
        for (_, turn) in turns.sorted(by: { $0.date < $1.date }).suffix(12) {
            connection.send(["type": "conversation.item.create", "item": [
                "type": "message", "role": turn.isFromUser ? "user" : "assistant",
                "content": [["type": turn.isFromUser ? "input_text" : "output_text", "text": turn.text]],
            ] as [String: Any]])
        }
    }

    // MARK: Events

    private func handle(_ event: RealtimeEvent) throws {
        switch event.type {
        case "session.created":
            guard let connection, audio == nil else { return }
            recall(connection)
            try openAudio(connection)
            phase = .listening

        case "input_audio_buffer.speech_started":
            lastActivity = .now
            isHearing = true
            endsAfterReply = false
            cutOff()
            phase = .listening
        case "input_audio_buffer.speech_stopped":
            lastActivity = .now
            isHearing = false
            if let item = event.itemId { inputDates[item] = .now }
            phase = .thinking

        case "conversation.item.input_audio_transcription.completed":
            guard let text = event.transcript?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            let date = event.itemId.flatMap { inputDates.removeValue(forKey: $0) } ?? .now
            record(text, isFromUser: true, at: date)

        case "response.created":
            activeResponse = event.response?.id
            if isHearing {
                // Someone started talking just as this was asked for.
                mutedResponse = activeResponse
                connection?.send(["type": "response.cancel"])
            }
        case "response.output_audio.delta":
            guard !isMuted(event), let item = event.itemId,
                  let data = event.delta.flatMap({ Data(base64Encoded: $0) }) else { return }
            audio?.play(data, item: item)
        case "response.output_audio_transcript.done":
            if let text = event.transcript, !text.isEmpty { record(text, isFromUser: false, at: .now) }
        case "response.done":
            activeResponse = nil
            try finish(event.response)

        case "error":
            // Nearly always about one event, and the conversation goes on.
            #if DEBUG
            print("Realtime error:", event.error?.code ?? "unknown")
            #endif
            if activeResponse == Self.requested { activeResponse = nil }
            settle()
        default:
            break
        }
    }

    private func isMuted(_ event: RealtimeEvent) -> Bool { mutedResponse != nil && event.responseId == mutedResponse }

    private func finish(_ response: RealtimeEvent.Response?) throws {
        if response?.status == "failed" {
            throw response?.statusDetails?.error?.code == "rate_limit_exceeded" ? AssistantError.busy : AssistantError.unavailable
        }
        // A reply that was cut short may have asked for something it never finished describing.
        let calls = (response?.output ?? []).filter { $0.type == "function_call" && $0.status == "completed" }
        if response?.status == "completed", !calls.isEmpty {
            run(calls)
        } else if owesResponse, !isHearing {
            requestResponse()
        }
        settle()
    }

    private func record(_ text: String, isFromUser: Bool, at date: Date) {
        turns.append((date, AssistantTurn(isFromUser: isFromUser, text: text)))
        // What someone said can arrive after the reply to it has begun.
        let index = lines.lastIndex { $0.date <= date }.map { $0 + 1 } ?? 0
        lines.insert(VoiceSession.Line(isFromUser: isFromUser, text: text, date: date), at: index)
        let message = ChatMessage(
            isFromUser: isFromUser, text: text, noteIDs: isFromUser ? [] : tools.takeUsedNotes(),
            providerName: isFromUser ? nil : "OpenAI"
        )
        message.createdAt = date
        context.insert(message)
        try? context.save()
    }

    private func playbackChanged(_ loudness: Double?) {
        lastActivity = .now
        speakerLevel = loudness ?? 0
        settle()
    }

    /// Works out what is happening from what is still going on.
    private func settle() {
        guard connection != nil, audio != nil, !isHearing else { return }
        let next: VoiceSession.Phase = if audio?.isPlaying == true {
            .speaking
        } else if activeResponse != nil || runningTools > 0 || owesResponse {
            .thinking
        } else {
            .listening
        }
        if phase != next { phase = next }
        if next == .listening, endsAfterReply {
            close()
            phase = .idle
            hasEnded = true
        }
    }

    // MARK: Interrupting

    /// Stops the reply without having to talk over it.
    func interrupt() {
        guard phase == .speaking else { return }
        if activeResponse != nil { connection?.send(["type": "response.cancel"]) }
        cutOff()
        settle()
    }

    private func cutOff() {
        mutedResponse = activeResponse
        // Without this, the model would believe all of its reply had been heard.
        for cut in audio?.cutOff() ?? [] {
            connection?.send([
                "type": "conversation.item.truncate", "item_id": cut.item, "content_index": 0, "audio_end_ms": cut.heardMilliseconds,
            ])
        }
        speakerLevel = 0
    }

    // MARK: Acting

    private func makeTools() -> NoteTools {
        NoteTools(
            context: context,
            onAction: { [weak self] in self?.actions.append($0) },
            onUndo: { [weak self] in self?.undoLast() },
            onOpen: onOpen,
            confirmDeletion: { [weak self] in await self?.askToDelete($0) ?? false },
            onWillDelete: { [weak self] note in
                // Nothing on screen may point at a note that's gone.
                self?.actions.removeAll { $0.note === note }
                await self?.onWillDelete(note)
            }
        )
    }

    private func run(_ calls: [RealtimeEvent.Item]) {
        runningTools += 1
        tasks.append(Task {
            var isEnding = false
            for call in calls {
                guard let id = call.callId, let name = call.name else { continue }
                let outcome = await tools.run(name, arguments: call.arguments ?? "{}")
                guard !Task.isCancelled else { return }
                isEnding = isEnding || outcome.endsConversation
                connection?.send(["type": "conversation.item.create", "item": [
                    "type": "function_call_output", "call_id": id, "output": outcome.output,
                ]])
            }
            runningTools -= 1
            lastActivity = .now
            if isHearing {
                // Being talked to: the answer to that will take these results into account.
            } else if isEnding {
                endsAfterReply = true
            } else if activeResponse != nil {
                // Only one reply can be under way at a time.
                owesResponse = true
            } else {
                requestResponse()
            }
            settle()
        })
    }

    private func requestResponse() {
        // Kept until the reply starts, so the screen doesn't flash back to listening in between.
        owesResponse = false
        activeResponse = Self.requested
        connection?.send(["type": "response.create"])
    }

    func undo(_ action: NoteAction) {
        guard let index = actions.firstIndex(where: { $0.id == action.id }), !actions[index].isUndone else { return }
        action.undo()
        actions[index].isUndone = true
        actions[index].note = nil
    }

    private func undoLast() -> String? {
        guard let action = actions.last(where: { !$0.isUndone }) else { return nil }
        undo(action)
        return "\(action.title): \(action.detail)"
    }

    private func askToDelete(_ note: Note) async -> Bool {
        answerDeletion(false)
        noteToDelete = note
        return await withCheckedContinuation { deletionAnswer = $0 }
    }

    func answerDeletion(_ isConfirmed: Bool) {
        noteToDelete = nil
        deletionAnswer?.resume(returning: isConfirmed)
        deletionAnswer = nil
    }
}
