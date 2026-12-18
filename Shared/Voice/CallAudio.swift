import AVFoundation

/// The microphone and speaker for a live conversation, sharing one engine so the phone can cancel its own echo.
/// That is what lets someone talk over a reply without the app hearing itself.
final class CallAudio {
    /// What the app was in the middle of saying when it was cut off.
    struct Cut {
        var item: String
        var heardMilliseconds: Int
    }

    private struct Piece {
        var item: String
        var buffer: AVAudioPCMBuffer
        var loudness: Double
    }

    private static let sampleRate = 24_000.0
    /// 40 ms, short enough for the orb to follow syllables and to know closely what was heard.
    private static let pieceLength = 960

    /// Loudness of the microphone, from 0 to 1.
    let microphoneLevels: AsyncStream<Double>

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: CallAudio.sampleRate, channels: 1)!
    private let levelContinuation: AsyncStream<Double>.Continuation
    nonisolated private let onSpeech: @Sendable (Data) -> Void
    /// The loudness of what is coming out now, or nil once everything has been said.
    private let onPlayback: (Double?) -> Void
    private var changes: Task<Void, Never>?

    private var queue: [Piece] = []
    private var heardFrames: [String: Int] = [:]
    /// Stopping the player reports every waiting piece as played. Those reports carry an old number and are ignored.
    private var generation = 0

    init(onSpeech: @escaping @Sendable (Data) -> Void, onPlayback: @escaping (Double?) -> Void) {
        self.onSpeech = onSpeech
        self.onPlayback = onPlayback
        (microphoneLevels, levelContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Posted when a phone call or another app takes the microphone. A Mac never hands it away like that.
    #if os(iOS)
    static let interruption: Notification.Name? = AVAudioSession.didBecomeInactiveNotification
    #else
    static let interruption: Notification.Name? = nil
    #endif

    var isPlaying: Bool { !queue.isEmpty }
    var isRunning: Bool { engine.isRunning }

    func start() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        #endif
        #if !targetEnvironment(simulator)
        try engine.inputNode.setVoiceProcessingEnabled(true)
        #endif
        engine.attach(player)
        try engine.connectNode(player, to: engine.mainMixerNode, format: format)
        try startEngine()

        // Plugging in headphones stops the engine and can change the microphone's format.
        changes = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .AVAudioEngineConfigurationChange).map({ _ in () }) {
                guard let self else { return }
                if !self.engine.isRunning { self.restart() }
            }
        }
    }

    func stop() {
        changes?.cancel()
        generation += 1
        queue = []
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        levelContinuation.finish()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func startEngine() throws {
        let node = engine.inputNode
        node.removeTap(onBus: 0)
        try SpeechTap(from: node.outputFormat(forBus: 0), levels: levelContinuation, onSpeech: onSpeech).install(on: node)
        engine.prepare()
        try engine.start()
        try player.playAudio()
    }

    private func restart() {
        generation += 1
        player.stop()
        try? startEngine()
        for piece in queue { schedule(piece) }
    }

    // MARK: Speaker

    /// Queues 16-bit samples. They arrive much faster than they're spoken.
    func play(_ data: Data, item: String) {
        var samples = [Int16](repeating: 0, count: data.count / 2)
        _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        let wasQuiet = queue.isEmpty
        for start in stride(from: 0, to: samples.count, by: Self.pieceLength) {
            let slice = samples[start..<min(start + Self.pieceLength, samples.count)]
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(slice.count)),
                  let output = buffer.floatChannelData?[0] else { continue }
            buffer.frameLength = AVAudioFrameCount(slice.count)
            for (index, sample) in slice.enumerated() { output[index] = Float(sample) / 32_768 }
            let piece = Piece(item: item, buffer: buffer, loudness: Microphone.loudness(of: buffer))
            queue.append(piece)
            schedule(piece)
        }
        if wasQuiet, let first = queue.first { onPlayback(first.loudness) }
    }

    /// Goes quiet at once and reports how much of each unfinished reply was heard.
    func cutOff() -> [Cut] {
        var items: [String] = []
        for piece in queue where !items.contains(piece.item) { items.append(piece.item) }
        let cuts = items.map { Cut(item: $0, heardMilliseconds: Int(Double(heardFrames[$0] ?? 0) / Self.sampleRate * 1000)) }
        generation += 1
        queue = []
        heardFrames = [:]
        player.stop()
        if engine.isRunning { try? player.playAudio() }
        return cuts
    }

    private func schedule(_ piece: Piece) {
        let generation = generation
        player.scheduleBuffer(piece.buffer, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in self?.didPlay(generation) }
        }
    }

    private func didPlay(_ generation: Int) {
        guard generation == self.generation, !queue.isEmpty else { return }
        let piece = queue.removeFirst()
        heardFrames[piece.item, default: 0] += Int(piece.buffer.frameLength)
        onPlayback(queue.first?.loudness)
    }
}

/// Turns microphone audio into 16-bit samples at 24 kHz. Its work happens on an audio thread.
private nonisolated final class SpeechTap: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let output: AVAudioFormat
    private let levels: AsyncStream<Double>.Continuation
    private let onSpeech: @Sendable (Data) -> Void

    init(from input: AVAudioFormat, levels: AsyncStream<Double>.Continuation, onSpeech: @escaping @Sendable (Data) -> Void) throws {
        guard input.sampleRate > 0, input.channelCount > 0,
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output) else { throw SpeechListener.Problem.noInput }
        converter.primeMethod = .none
        // Echo cancelling can add channels. The first one is the voice.
        if input.channelCount > 1 { converter.channelMap = [0] }
        self.converter = converter
        self.output = output
        self.levels = levels
        self.onSpeech = onSpeech
    }

    func install(on node: AVAudioInputNode) throws {
        // The tap keeps this object alive until it is removed.
        try node.installAudioTap(onBus: 0, bufferSize: 2048, format: node.outputFormat(forBus: 0)) { buffer, _ in
            self.handle(AVAudioPCMBuffer(copying: buffer))
        }
    }

    private func handle(_ buffer: AVAudioPCMBuffer) {
        levels.yield(Microphone.loudness(of: buffer))
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate).rounded(.up)) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return }
        var isConsumed = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            status.pointee = isConsumed ? .noDataNow : .haveData
            defer { isConsumed = true }
            return isConsumed ? nil : buffer
        }
        guard error == nil, converted.frameLength > 0, let samples = converted.int16ChannelData?[0] else { return }
        onSpeech(Data(bytes: samples, count: Int(converted.frameLength) * 2))
    }
}
