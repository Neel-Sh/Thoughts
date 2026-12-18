import Foundation
import Observation
import SwiftData

/// One question at a time, streamed into the chat as it is answered.
@Observable
final class AskModel {
    private(set) var isAnswering = false
    private(set) var partial = ""
    private(set) var focus: Note?
    var problem: String?
    private var task: Task<Void, Never>?

    func ask(
        _ question: String, about focus: Note?, history: [AssistantTurn], notes: [Note], settings: AssistantSettings, context: ModelContext
    ) {
        task?.cancel()
        problem = nil
        partial = ""
        isAnswering = true
        self.focus = focus
        let name = settings.activeName
        task = Task {
            do {
                let reply = try await Conversation.ask(
                    question, history: history, notes: notes, provider: settings.provider, isSpoken: false, about: focus
                ) { self.partial = $0 }
                context.insert(ChatMessage(isFromUser: false, text: reply.text, noteIDs: reply.noteIDs, providerName: name))
                try? context.save()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
            }
            isAnswering = false
            partial = ""
        }
    }

    func stop() {
        task?.cancel()
        isAnswering = false
        partial = ""
    }
}
