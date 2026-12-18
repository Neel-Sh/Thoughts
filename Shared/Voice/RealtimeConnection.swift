import Foundation

/// The parts of OpenAI's realtime events the app uses.
nonisolated struct RealtimeEvent: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        var type: String?
        var status: String?
        var name: String?
        var callId: String?
        var arguments: String?
    }

    struct Response: Decodable, Sendable {
        struct Details: Decodable, Sendable { var error: Problem? }

        var id: String?
        var status: String?
        var statusDetails: Details?
        var output: [Item]?
    }

    struct Problem: Decodable, Sendable { var code: String? }

    var type: String
    var itemId: String?
    var responseId: String?
    var delta: String?
    var transcript: String?
    var response: Response?
    var error: Problem?
}

/// An open line to OpenAI's realtime voice. What is sent goes out in order, even before the line has opened.
nonisolated final class RealtimeConnection: Sendable {
    /// Ends with an error when the line drops. Letting go of it hangs up.
    let events: AsyncThrowingStream<RealtimeEvent, Error>
    private let socket: URLSessionWebSocketTask
    private let outbox: AsyncStream<String>.Continuation

    init(_ request: URLRequest) {
        var request = request
        // Counts quiet time too, and a pause in conversation isn't a dropped line.
        request.timeoutInterval = 600
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.maximumMessageSize = 16 * 1024 * 1024
        let (messages, outbox) = AsyncStream<String>.makeStream()
        self.socket = socket
        self.outbox = outbox

        events = AsyncThrowingStream { continuation in
            let receiving = Task {
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                do {
                    while true {
                        let data = switch try await socket.receive() {
                        case .string(let text): Data(text.utf8)
                        case .data(let data): data
                        @unknown default: Data()
                        }
                        // Events the app doesn't know are skipped.
                        if let event = try? decoder.decode(RealtimeEvent.self, from: data) { continuation.yield(event) }
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                receiving.cancel()
                socket.cancel(with: .normalClosure, reason: nil)
            }
        }
        socket.resume()
        Task {
            for await message in messages {
                do { try await socket.send(.string(message)) } catch { return }
            }
        }
    }

    func close() {
        outbox.finish()
        socket.cancel(with: .normalClosure, reason: nil)
    }

    func send(_ event: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: event) else { return }
        outbox.yield(String(decoding: data, as: UTF8.self))
    }

    func send(audio: Data) {
        outbox.yield(#"{"type":"input_audio_buffer.append","audio":""# + audio.base64EncodedString() + #""}"#)
    }
}
