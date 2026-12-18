import AVFoundation
import Observation
import Speech

/// Turns microphone audio into text on the device, for as long as someone keeps talking.
@Observable
final class SpeechListener {
    enum Problem: LocalizedError {
        case microphoneDenied, unsupported, noInput

        var errorDescription: String? {
            switch self {
            case .microphoneDenied: String(localized: "Thoughts needs the microphone to hear you. You can allow it in Settings.")
            case .unsupported: String(localized: "Speech to text isn't available on this device or in this language.")
            case .noInput: String(localized: "No microphone was found.")
            }
        }
    }

    private(set) var isListening = false
    /// Words that won't change any more.
    private(set) var settledText = ""
    /// The latest guess, still being refined.
    private(set) var draftText = ""
    /// Loudness from 0 to 1.
    private(set) var level: Double = 0

    var text: String { (settledText + draftText).trimmingCharacters(in: .whitespacesAndNewlines) }

    private var microphone: Microphone?
    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<Void, Never>?
    private var levelTask: Task<Void, Never>?

    func start() async throws {
        guard !isListening else { return }
        settledText = ""
        draftText = ""
        #if DEBUG
        if playScript() { return }
        #endif
        guard await AVAudioApplication.requestRecordPermission() else { throw Problem.microphoneDenied }

        let module = try await Self.makeTranscriber()
        if let installation = try await AssetInventory.assetInstallationRequest(supporting: [module.module]) {
            try await installation.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module.module]) else { throw Problem.unsupported }
        try Task.checkCancellation()

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        #endif

        let analyzer = SpeechAnalyzer(modules: [module.module])
        let microphone = try Microphone(outputFormat: format)
        self.analyzer = analyzer
        self.microphone = microphone

        resultsTask = Task { [weak self] in
            do {
                for try await update in module.updates {
                    guard let self else { return }
                    if update.isFinal {
                        self.settledText += update.text
                        self.draftText = ""
                    } else {
                        self.draftText = update.text
                    }
                }
            } catch {
                // The stream ends with an error when analysis is cancelled; what was heard is kept.
            }
        }
        levelTask = Task { [weak self] in
            for await value in microphone.levels {
                guard let self else { return }
                self.level = self.level * 0.7 + value * 0.3
            }
        }

        do {
            try await analyzer.start(inputSequence: microphone.input)
            try microphone.start()
            isListening = true
        } catch {
            await tearDown()
            throw error
        }
    }

    /// Stops the microphone and waits for the last words to settle.
    @discardableResult
    func stop() async -> String {
        guard isListening else { return text }
        isListening = false
        microphone?.stop()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        let result = text
        await tearDown()
        return result
    }

    func cancel() async {
        isListening = false
        microphone?.stop()
        await analyzer?.cancelAndFinishNow()
        await tearDown()
    }

    private func tearDown() async {
        microphone?.stop()
        microphone = nil
        resultsTask?.cancel()
        levelTask?.cancel()
        analyzer = nil
        level = 0
        isListening = false
    }

    #if DEBUG
    private var hasPlayedScript = false

    /// The simulator has no speech to text. Launch with `-voiceText "some words"` to have them "spoken" once.
    private func playScript() -> Bool {
        guard let script = UserDefaults.standard.string(forKey: "voiceText") else { return false }
        isListening = true
        guard !hasPlayedScript else { return true }
        hasPlayedScript = true
        resultsTask = Task {
            for word in script.split(separator: " ") {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                settledText += word + " "
                level = .random(in: 0.2...0.9)
            }
            level = 0
        }
        return true
    }
    #endif

    // MARK: Choosing a transcriber

    private struct Update: Sendable {
        var text: String
        var isFinal: Bool
    }

    private struct Module {
        var module: any SpeechModule
        var updates: AsyncThrowingStream<Update, Error>
    }

    /// The language download speech to text still needs, or nil when it's ready.
    static func pendingDownload() async throws -> AssetInstallationRequest? {
        try await AssetInventory.assetInstallationRequest(supporting: [makeTranscriber().module])
    }

    /// Prefers the long-form transcriber and falls back to dictation on devices without it.
    private static func makeTranscriber() async throws -> Module {
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) {
            let transcriber = SpeechTranscriber(
                locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: []
            )
            return Module(module: transcriber, updates: Self.updates(from: transcriber.results) {
                Update(text: String($0.text.characters), isFinal: $0.isFinal)
            })
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: .current) {
            let transcriber = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
            return Module(module: transcriber, updates: Self.updates(from: transcriber.results) {
                Update(text: String($0.text.characters), isFinal: $0.isFinal)
            })
        }
        throw Problem.unsupported
    }

    private static func updates<Results: AsyncSequence & Sendable>(
        from results: Results, transform: @escaping @Sendable (Results.Element) -> Update
    ) -> AsyncThrowingStream<Update, Error> where Results.Element: Sendable {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await result in results { continuation.yield(transform(result)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Captures audio, converts it for the analyzer and measures loudness. Its tap runs on an audio thread.
nonisolated final class Microphone: @unchecked Sendable {
    let input: AsyncStream<AnalyzerInput>
    let levels: AsyncStream<Double>

    private let engine = AVAudioEngine()
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    private let levelContinuation: AsyncStream<Double>.Continuation

    init(outputFormat: AVAudioFormat) throws {
        let hardwareFormat = engine.inputNode.outputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0,
              let converter = AVAudioConverter(from: hardwareFormat, to: outputFormat) else { throw SpeechListener.Problem.noInput }
        self.converter = converter
        self.outputFormat = outputFormat
        converter.primeMethod = .none
        (input, inputContinuation) = AsyncStream.makeStream()
        (levels, levelContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func start() throws {
        let node = engine.inputNode
        try node.installAudioTap(onBus: 0, bufferSize: 2048, format: node.outputFormat(forBus: 0)) { [weak self] buffer, _ in
            self?.handle(AVAudioPCMBuffer(copying: buffer))
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        inputContinuation.finish()
        levelContinuation.finish()
    }

    private func handle(_ buffer: AVAudioPCMBuffer) {
        levelContinuation.yield(Self.loudness(of: buffer))
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }
        var isConsumed = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if isConsumed {
                status.pointee = .noDataNow
                return nil
            }
            isConsumed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, converted.frameLength > 0 { inputContinuation.yield(AnalyzerInput(buffer: converted)) }
    }

    /// Maps roughly -50 dB to -10 dB onto 0 to 1.
    static func loudness(of buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let decibels = 10 * log10(Double(sum) / Double(buffer.frameLength) + 1e-9)
        return min(max((decibels + 50) / 40, 0), 1)
    }
}
