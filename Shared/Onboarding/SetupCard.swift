import SwiftUI

/// The rows one setup step turns on.
struct SetupCard: View {
    let setup: SetupModel
    var items = SetupModel.Item.listening

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                if item != items.first { Divider().padding(.leading, 60) }
                SetupRow(title: Self.title(item), detail: Self.detail(item), item: item, setup: setup)
            }
        }
        .padding(.vertical, 6)
        .background(Color.card, in: .rect(cornerRadius: 28))
        .frame(maxWidth: 420)
        .sensoryFeedback(.success, trigger: items.count { setup.state(of: $0) == .done }) { $1 > $0 }
    }

    private static func title(_ item: SetupModel.Item) -> LocalizedStringKey {
        switch item {
        case .microphone: "Microphone"
        case .camera: "Camera"
        case .speech: "Speech to text"
        case .calendar: "Calendar"
        case .reminders: "Reminders"
        }
    }

    private static func detail(_ item: SetupModel.Item) -> LocalizedStringKey {
        switch item {
        case .microphone: "For voice notes and talking"
        case .camera: cameraDetail
        case .speech: "Downloads your language"
        case .calendar: "Adds plans from your notes. Never reads them"
        case .reminders: "Turns loose ends into reminders"
        }
    }

    #if os(macOS)
    private static let cameraDetail: LocalizedStringKey = "Pages are scanned with your iPhone"
    #else
    private static let cameraDetail: LocalizedStringKey = "For scanning pages and photos"
    #endif
}

private struct SetupRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let item: SetupModel.Item
    let setup: SetupModel
    @Environment(\.openURL) private var openURL

    private var state: SetupModel.State { setup.state(of: item) }

    private var status: LocalizedStringKey {
        switch state {
        case .idle: detail
        case .waiting: "Waiting for your answer"
        case .downloading(let fraction): "Downloading, \(fraction.formatted(.percent.precision(.fractionLength(0))))"
        case .done: item == .camera ? Self.cameraReady : "Ready"
        case .denied: Self.denied
        case .failed: Self.failed
        case .unavailable: "Not available on this device"
        }
    }

    #if os(macOS)
    /// A Mac has no scanner of its own. A nearby iPhone does the looking, so there is nothing to allow.
    private static let cameraReady: LocalizedStringKey = "Ready. Scan with your iPhone from the File menu"
    private static let denied: LocalizedStringKey = "Off. Click to allow it in System Settings"
    private static let failed: LocalizedStringKey = "Couldn't download. Click to try again"
    private var settings: URL {
        let pane = switch item {
        case .calendar: "Privacy_Calendars"
        case .reminders: "Privacy_Reminders"
        default: "Privacy_Microphone"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
    #else
    private static let cameraReady: LocalizedStringKey = "Ready"
    private static let denied: LocalizedStringKey = "Off. Tap to allow it in Settings"
    private static let failed: LocalizedStringKey = "Couldn't download. Tap to try again"
    private var settings: URL { URL(string: UIApplication.openSettingsURLString)! }
    #endif

    private var isTappable: Bool { [.idle, .denied, .failed].contains(state) }

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 16) {
                StatusRing(state: state).frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(OnboardingType.body.weight(.semibold))
                    Text(status).font(OnboardingType.detail).foregroundStyle(.secondary).monospacedDigit()
                        .contentTransition(.numericText())
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 72)
            .contentShape(.rect)
            .animation(.smooth(duration: 0.3), value: state)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(isTappable)
        .accessibilityElement(children: .combine)
    }

    private func tap() {
        if state == .denied {
            openURL(settings)
        } else {
            Task { await setup.turnOn(item) }
        }
    }
}

/// Empty, waiting, partly there, done.
struct StatusRing: View {
    let state: SetupModel.State
    private let line: CGFloat = 3

    static let green = Color(light: 0x4BA34D, dark: 0x57B85A)
    static let blue = Color(light: 0x2B5CFF, dark: 0x5C86FF)

    var body: some View {
        ZStack {
            switch state {
            case .idle, .denied, .failed, .unavailable:
                track.opacity(state == .unavailable ? 0.5 : 1)
            case .waiting:
                WaitingRing().transition(.opacity)
            case .downloading(let fraction):
                track
                Circle()
                    .trim(from: 0, to: max(fraction, 0.02))
                    .stroke(Self.green, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(line / 2)
            case .done:
                DoneMark().transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .accessibilityHidden(true)
    }

    private var track: some View {
        Circle().stroke(Color.primary.opacity(0.16), lineWidth: line).padding(line / 2)
    }
}

/// Ten dashes with the lit half moving around, one dash at a time.
struct WaitingRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { timeline in
            let head = reduceMotion ? 0 : Int(timeline.date.timeIntervalSinceReferenceDate * 10) % 10
            ZStack {
                ForEach(0..<10) { dash in
                    Circle()
                        .trim(from: 0.027, to: 0.073)
                        .stroke(StatusRing.blue.opacity((dash - head + 10) % 10 < 5 ? 1 : 0.28), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(Double(dash) * 36 - 108))
                }
            }
            .padding(1.5)
        }
    }
}

private struct DoneMark: View {
    @State private var isDrawn = false

    var body: some View {
        Circle().fill(StatusRing.green).overlay {
            Check()
                .trim(from: 0, to: isDrawn ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .onAppear { withAnimation(.smooth(duration: 0.3).delay(0.1)) { isDrawn = true } }
    }

    private struct Check: Shape {
        func path(in rect: CGRect) -> Path {
            Path {
                $0.move(to: CGPoint(x: rect.width * 0.32, y: rect.height * 0.51))
                $0.addLine(to: CGPoint(x: rect.width * 0.44, y: rect.height * 0.63))
                $0.addLine(to: CGPoint(x: rect.width * 0.68, y: rect.height * 0.38))
            }
        }
    }
}
