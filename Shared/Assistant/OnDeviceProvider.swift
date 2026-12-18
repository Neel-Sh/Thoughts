import Foundation
import FoundationModels

/// Apple's on-device model. Notes never leave the phone.
nonisolated struct OnDeviceProvider: AssistantProvider {
    let noteLimit = 5

    static var availability: SystemLanguageModel.Availability { SystemLanguageModel.default.availability }

    func reply(to request: AssistantRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session = LanguageModelSession(instructions: AssistantPrompt.system(isSpoken: request.isSpoken))
                    // The context window is small, so only the last exchange and shortened notes fit.
                    let recent = request.history.suffix(2)
                        .map { ($0.isFromUser ? "Person: " : "You: ") + $0.text.prefix(400) }
                        .joined(separator: "\n")
                    let prompt = (recent.isEmpty ? "" : "Earlier:\n\(recent)\n\n")
                        + AssistantPrompt.question(request, bodyLimit: 900)
                    for try await snapshot in session.streamResponse(to: prompt) {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func tidy(_ transcript: String) async throws -> String? {
        // Past this length the model would have to drop some of what was said.
        guard transcript.count < 5000 else { return nil }
        let session = LanguageModelSession(instructions: AssistantPrompt.tidy)
        return try await session.respond(to: transcript).content
    }
}

/// Works on every device: finds the right notes and quotes them, without writing anything new.
nonisolated struct RecallProvider: AssistantProvider {
    let noteLimit = 4

    func reply(to request: AssistantRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(answer(request))
            continuation.finish()
        }
    }

    func tidy(_ transcript: String) async throws -> String? { nil }

    private func answer(_ request: AssistantRequest) -> String {
        guard let first = request.notes.first else {
            return String(localized: "I couldn't find anything about that in your notes yet.")
        }
        let date = first.date.formatted(.dateTime.month(.wide).day())
        let sentences = LanguageTools.sentences(in: first.body)
        let words = Set(LanguageTools.contentLemmas(in: request.question))
        let quote = sentences.max { lhs, rhs in
            words.intersection(LanguageTools.contentLemmas(in: lhs)).count < words.intersection(LanguageTools.contentLemmas(in: rhs)).count
        } ?? first.title
        let opening = String(localized: "On \(date) you wrote: “\(quote)” [\(first.number)]")
        let others = request.notes.dropFirst()
        guard !others.isEmpty else { return opening }
        let markers = others.map { "[\($0.number)]" }.joined()
        return opening + "\n\n" + (others.count == 1
            ? String(localized: "One more note touches on this.")
            : String(localized: "\(others.count) more notes touch on this.")) + markers
    }
}
