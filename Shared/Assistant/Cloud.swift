import FirebaseAppCheck
import FirebaseCore
import FirebaseFunctions
import Foundation

/// The connection to the Firebase backend in `backend/`. The AI provider, model, limits and keys all live there.
///
/// It needs `GoogleService-Info.plist` from the Firebase console. Without that file the app stays on the device.
nonisolated enum Cloud {
    private(set) static var isConnected = false

    @MainActor static func connect() {
        guard !isConnected, Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil else { return }
        AppCheck.setAppCheckProviderFactory(AppCheckFactory())
        FirebaseApp.configure()
        isConnected = true
    }

    /// What the backend tells the app about its settings.
    struct Settings: Codable, Equatable, Sendable {
        var assistant: String
        var voice: String
        /// Whether the access code that was sent along is a working one.
        var unlocked: Bool?
    }

    private static let accessCodeKey = "accessCode"

    /// The code that unlocks OpenAI, once someone has entered one. The backend checks it on every request.
    static var accessCode: String? {
        get { UserDefaults.standard.string(forKey: accessCodeKey) }
        set { UserDefaults.standard.set(newValue, forKey: accessCodeKey) }
    }

    private struct SettingsRequest: Encodable { var code: String? }

    static func settings(code: String?) async throws -> Settings {
        let function: Callable<SettingsRequest, Settings> = Functions.functions().httpsCallable("aiSettings")
        return try await function.call(SettingsRequest(code: code))
    }
}

nonisolated extension Cloud {
    private struct VoiceRequest: Encodable {
        var today: String
        var code: String?
    }

    private struct VoiceAnswer: Decodable {
        var secret: String
        var model: String
    }

    /// Opens a line straight to OpenAI with a secret from the backend that only works for a minute.
    static func openVoice() async throws -> RealtimeConnection {
        #if DEBUG
        if let stand = voiceStandIn { return RealtimeConnection(URLRequest(url: stand)) }
        #endif
        let function: Callable<VoiceRequest, VoiceAnswer> = Functions.functions().httpsCallable("voiceSession")
        let answer = try await function.call(VoiceRequest(today: Date.now.formatted(date: .complete, time: .shortened), code: accessCode))
        var address = URLComponents(string: "wss://api.openai.com/v1/realtime")!
        address.queryItems = [URLQueryItem(name: "model", value: answer.model)]
        var request = URLRequest(url: address.url!)
        request.setValue("Bearer \(answer.secret)", forHTTPHeaderField: "Authorization")
        return RealtimeConnection(request)
    }

    #if DEBUG
    /// Launch with `-voiceServer ws://127.0.0.1:8787` to try talk mode against a local stand-in for OpenAI.
    static var voiceStandIn: URL? { UserDefaults.standard.string(forKey: "voiceServer").flatMap(URL.init) }
    #endif
}

/// Proves to the backend that a request comes from this app on a real device.
/// Debug builds print a token to register in the Firebase console instead.
private nonisolated final class AppCheckFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> (any AppCheckProvider)? {
        #if DEBUG
        AppCheckDebugProvider(app: app)
        #elseif os(macOS)
        // App Attest doesn't cover Mac apps. DeviceCheck does.
        DeviceCheckProvider(app: app)
        #else
        AppAttestProvider(app: app)
        #endif
    }
}

/// Answers through the backend, which holds the prompts and picks the model.
nonisolated struct CloudProvider: AssistantProvider {
    let noteLimit = 20

    private struct Request: Encodable {
        struct Turn: Encodable {
            var isFromUser: Bool
            var text: String
        }

        struct NoteBody: Encodable {
            var number: Int
            var title: String
            var body: String
            var date: String
            var mood: String?
        }

        var kind: String
        var code = Cloud.accessCode
        var question: String?
        var history: [Turn]?
        var notes: [NoteBody]?
        var today: String?
        var isSpoken: Bool?
        var transcript: String?
    }

    private struct Answer: Decodable { var text: String }

    func reply(to request: AssistantRequest) -> AsyncThrowingStream<String, Error> {
        stream(Request(
            kind: "ask",
            question: request.question,
            history: request.history.map { .init(isFromUser: $0.isFromUser, text: $0.text) },
            notes: request.notes.map {
                .init(
                    number: $0.number, title: $0.title, body: $0.body,
                    date: $0.date.formatted(date: .complete, time: .omitted), mood: $0.mood
                )
            },
            today: Date.now.formatted(date: .complete, time: .omitted),
            isSpoken: request.isSpoken
        ))
    }

    func tidy(_ transcript: String) async throws -> String? {
        var result = ""
        for try await text in stream(Request(kind: "tidy", transcript: transcript)) { result = text }
        return result.isEmpty ? nil : result
    }

    private func stream(_ request: Request) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var function: Callable<Request, StreamResponse<String, Answer>> = Functions.functions().httpsCallable("assistant")
                    function.timeoutInterval = 180
                    var text = ""
                    for try await response in try function.stream(request) {
                        switch response {
                        case .message(let piece): text += piece
                        case .result(let answer): text = answer.text
                        }
                        continuation.yield(text)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: AssistantError(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension AssistantError {
    /// Turns a backend failure into something a person can act on.
    nonisolated init(_ error: Error) {
        let error = error as NSError
        let offline = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed]
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        if [error, underlying].contains(where: { $0?.domain == NSURLErrorDomain && offline.contains($0?.code ?? 0) }) {
            self = .offline
            return
        }
        let reason = (error.userInfo[FunctionsErrorDetailsKey] as? [String: Any])?["reason"] as? String
        self = switch reason {
        case "busy": .busy
        case "declined": .declined
        case "too-long": .tooLong
        case "limit": .limitReached
        case "locked": .locked
        default: .unavailable
        }
    }
}
