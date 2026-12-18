import AVFoundation
import Observation
import Speech

/// Asks for what the app needs and reports what actually happened.
@Observable
final class SetupModel {
    enum Item: CaseIterable {
        case microphone, camera, speech, calendar, reminders

        /// What the "Let Thoughts listen and look" step turns on.
        static let listening: [Item] = [.microphone, .camera, .speech]
        /// What the "plans" step turns on.
        static let plans: [Item] = [.calendar, .reminders]
    }

    enum State: Equatable {
        case idle, waiting, done
        case downloading(Double)
        /// Turned down before. Only Settings can change it now.
        case denied
        case failed
        case unavailable
    }

    private(set) var microphone = State.idle
    private(set) var camera = State.idle
    private(set) var speech = State.idle
    private(set) var calendar = State.idle
    private(set) var reminders = State.idle
    private var isRunning = false

    func state(of item: Item) -> State {
        switch item {
        case .microphone: microphone
        case .camera: camera
        case .speech: speech
        case .calendar: calendar
        case .reminders: reminders
        }
    }

    /// A system permission prompt is up.
    var isAsking: Bool { [microphone, camera, calendar, reminders].contains(.waiting) }

    func canTurnOn(_ items: [Item]) -> Bool { !isRunning && items.contains { [.idle, .failed].contains(state(of: $0)) } }

    /// Reads the current state without asking for anything.
    func refresh() async {
        guard !isRunning else { return }
        #if DEBUG
        if isDemo { return }
        #endif
        microphone = switch AVAudioApplication.shared.recordPermission {
        case .granted: .done
        case .denied: .denied
        default: .idle
        }
        #if os(iOS)
        if CameraSupport.canScan || CameraSupport.canTakePhoto {
            camera = switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: .done
            case .notDetermined: .idle
            default: .denied
            }
        } else {
            camera = .unavailable
        }
        #else
        // Pages are scanned with a nearby iPhone, which asks for nothing here.
        camera = .done
        #endif
        let found: State
        do {
            found = try await SpeechListener.pendingDownload() == nil ? .done : .idle
        } catch SpeechListener.Problem.unsupported {
            found = .unavailable
        } catch {
            found = .failed
        }
        if !isRunning { speech = found }
        calendar = Self.state(of: .calendar)
        reminders = Self.state(of: .reminders)
    }

    private static func state(of kind: Planner.Kind) -> State {
        Planner.isAllowed(kind) ? .done : Planner.isDenied(kind) ? .denied : .idle
    }

    func turnOn(_ items: [Item]) async { await run(items) }
    func turnOn(_ item: Item) async { await run([item]) }

    private func run(_ items: [Item]) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        for item in items where [.idle, .failed].contains(state(of: item)) {
            #if DEBUG
            if isDemo {
                await playDemo(item)
                continue
            }
            #endif
            switch item {
            case .microphone:
                microphone = .waiting
                microphone = await AVAudioApplication.requestRecordPermission() ? .done : .denied
            case .camera:
                #if os(iOS)
                camera = .waiting
                camera = await CameraSupport.requestAccess() ? .done : .denied
                #else
                camera = .done
                #endif
            case .speech:
                // Nothing to transcribe without a microphone.
                if microphone == .done { await downloadSpeech() }
            case .calendar:
                calendar = .waiting
                calendar = await Planner.requestAccess(to: .calendar) ? .done : .denied
            case .reminders:
                reminders = .waiting
                reminders = await Planner.requestAccess(to: .reminders) ? .done : .denied
            }
        }
    }

    private func downloadSpeech() async {
        speech = .downloading(0)
        do {
            if let request = try await SpeechListener.pendingDownload() {
                let progress = request.progress
                let watcher = Task {
                    while !Task.isCancelled {
                        speech = .downloading(progress.fractionCompleted)
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                }
                defer { watcher.cancel() }
                try await request.downloadAndInstall()
            }
            speech = .done
        } catch {
            speech = .failed
        }
    }

    #if DEBUG
    /// The simulator has no camera or speech to text. Launch with `-setupDemo YES` to walk through every state.
    private var isDemo: Bool { UserDefaults.standard.bool(forKey: "setupDemo") }

    private func playDemo(_ item: Item) async {
        switch item {
        case .microphone:
            microphone = .waiting
            try? await Task.sleep(for: .seconds(2))
            microphone = .done
        case .camera:
            camera = .waiting
            try? await Task.sleep(for: .seconds(2))
            camera = .done
        case .speech:
            for step in 0...20 {
                speech = .downloading(Double(step) / 20)
                try? await Task.sleep(for: .milliseconds(250))
            }
            speech = .done
        case .calendar:
            calendar = .waiting
            try? await Task.sleep(for: .seconds(1))
            calendar = .done
        case .reminders:
            reminders = .waiting
            try? await Task.sleep(for: .seconds(1))
            reminders = .done
        }
    }
    #endif
}
