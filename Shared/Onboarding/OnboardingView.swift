import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case welcome, name, capture, setup, plans, firstScan, firstThought
}

/// Two screens that explain the app, three that set it up, and two where you use it.
struct OnboardingView: View {
    let onFinish: () -> Void

    /// Kept on disk because the system can restart the app when a permission is changed in Settings.
    @AppStorage(OnboardingGate.stepKey) private var stepIndex = 0
    @AppStorage(Greeting.nameKey) private var name = ""
    @State private var setup = SetupModel()
    @State private var subject = WelcomeSubject.all[0]
    @State private var isGoingBack = false
    @State private var hasFirstThought = false
    @State private var startedAt = Date.now
    @Environment(CaptureCenter.self) private var capture
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var step: OnboardingStep { OnboardingStep(rawValue: stepIndex) ?? .welcome }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(canGoBack: step != .welcome, onBack: { move(by: -1) }, onSkip: finish)
                .opacity(hasFirstThought ? 0 : 1)
                .disabled(hasFirstThought)
                .accessibilityHidden(hasFirstThought)
            if step == .firstThought {
                FirstThoughtView(hasSaved: $hasFirstThought, onFinish: finish)
                    .frame(maxWidth: 560)
                    #if os(macOS)
                    // Clear of the window's bottom edge.
                    .padding(.bottom, 32)
                    #endif
                    .transition(pageTransition)
            } else {
                page.transition(pageTransition)
            }
        }
        .frame(maxWidth: Self.width)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page.ignoresSafeArea())
        .modifier(CapturePresenter(capture: capture))
        .task { await setup.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await setup.refresh() } }
        }
    }

    #if os(macOS)
    private static let width: CGFloat = 1040

    /// A Mac window is wide, so the words sit beside the artwork instead of under it.
    private var page: some View {
        HStack(spacing: 56) {
            VStack(alignment: .leading, spacing: 40) {
                VStack(alignment: .leading, spacing: 24) {
                    StepDots(current: stepIndex)
                    if step == .firstScan {
                        FirstScanCopy(since: startedAt).transition(.opacity)
                    } else {
                        OnboardingCopy(step: step, subject: subject).id(step).transition(.opacity)
                    }
                }
                // As tall as the longest step, so the button stays where it is from one step to the next.
                .frame(minHeight: 250, alignment: .bottomLeading)
                footerButtons.frame(minHeight: 150, alignment: .top)
            }
            .frame(width: 380)
            // The room kept under the button would otherwise lift the words above the middle.
            .padding(.top, 48)
            ZStack { hero.transition(pageTransition) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 56)
        // The header's height again underneath, so the page sits in the middle of the window.
        .padding(.bottom, 52)
    }
    #else
    private static let width: CGFloat = 560

    private var page: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ZStack { hero.transition(pageTransition) }
                            .frame(maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
                        StepDots(current: stepIndex).padding(.bottom, 20)
                        if step == .firstScan {
                            FirstScanCopy(since: startedAt).transition(.opacity)
                        } else {
                            OnboardingCopy(step: step, subject: subject).id(step).transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .frame(minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollClipDisabled()
                .scrollDismissesKeyboard(.interactively)
            }
            footer
        }
    }
    #endif

    @ViewBuilder private var hero: some View {
        switch step {
        case .welcome: WelcomeHero(subject: $subject)
        case .capture: CaptureHero()
        case .name: NameHero(name: $name) { move(by: 1) }
        case .setup: SetupCard(setup: setup)
        case .plans: SetupCard(setup: setup, items: SetupModel.Item.plans)
        case .firstScan: FirstScanHero(since: startedAt)
        case .firstThought: EmptyView()
        }
    }

    private var footerButtons: some View {
        VStack(spacing: 4) {
            if step == .firstScan {
                FirstScanActions(since: startedAt) { move(by: 1) }
            } else {
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(InkButtonStyle())
                    .disabled(isPrimaryDisabled)
                    .accessibilityIdentifier("onboarding-primary")
            }
            if let items = permissionItems {
                let canTurnOn = setup.canTurnOn(items)
                Button("Not now") { move(by: 1) }
                    .font(OnboardingType.button)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                    .opacity(canTurnOn ? 1 : 0)
                    .disabled(!canTurnOn)
                    .accessibilityHidden(!canTurnOn)
            }
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    #if os(iOS)
    private var footer: some View {
        footerButtons
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .background {
            // Keeps long text readable as it scrolls under the button.
            LinearGradient(
                stops: [.init(color: Color.page.opacity(0), location: 0), .init(color: Color.page, location: 0.12)],
                startPoint: .top, endPoint: .bottom
            )
                .ignoresSafeArea()
            if step == .welcome {
                // The bloom's light reaching the button, for the glass to pick up.
                Ellipse().fill(subject.theme.color.opacity(0.38)).frame(height: 54).blur(radius: 26).offset(y: 18)
                    .padding(.horizontal, 40)
                    .accessibilityHidden(true)
            }
        }
    }
    #endif

    private var primaryTitle: LocalizedStringKey {
        switch step {
        case .welcome: "Get started"
        case .name where name.trimmingCharacters(in: .whitespaces).isEmpty: "Not now"
        case .setup, .plans:
            if setup.isAsking { "Waiting for your answer" } else if setup.canTurnOn(permissionItems ?? []) { "Turn on" } else { "Continue" }
        default: "Continue"
        }
    }

    /// The permissions the current step asks for, if it asks for any.
    private var permissionItems: [SetupModel.Item]? {
        switch step {
        case .setup: SetupModel.Item.listening
        case .plans: SetupModel.Item.plans
        default: nil
        }
    }

    private var isPrimaryDisabled: Bool { permissionItems != nil && setup.isAsking }

    private func primaryAction() {
        if let items = permissionItems, setup.canTurnOn(items) {
            Task { await setup.turnOn(items) }
        } else {
            move(by: 1)
        }
    }

    private func move(by offset: Int) {
        guard let next = OnboardingStep(rawValue: stepIndex + offset) else { return }
        isGoingBack = offset < 0
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .smooth(duration: 0.45)) { stepIndex = next.rawValue }
    }

    private func finish() {
        onFinish()
        stepIndex = 0
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let distance: CGFloat = isGoingBack ? -40 : 40
        return .asymmetric(
            insertion: .offset(x: distance).combined(with: .opacity), removal: .offset(x: -distance).combined(with: .opacity)
        )
    }
}

private struct OnboardingHeader: View {
    #if os(macOS)
    static let inset: CGFloat = 56
    #else
    static let inset: CGFloat = 24
    #endif

    let canGoBack: Bool
    let onBack: () -> Void
    let onSkip: () -> Void

    var body: some View {
        HStack {
            if canGoBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.medium))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back")
                .transition(.opacity)
            }
            Spacer()
            Button(action: onSkip) {
                HStack(spacing: 6) {
                    Text("Skip")
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .padding(.leading, 18)
                .padding(.trailing, 14)
            }
            .accessibilityLabel("Skip setup")
        }
        .buttonStyle(ClearGlassButtonStyle())
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, Self.inset)
        .padding(.top, 8)
        // Above the artwork, which is allowed to spill upward.
        .zIndex(1)
    }
}

struct StepDots: View {
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases, id: \.self) { step in
                Capsule()
                    .fill(step.rawValue == current ? Color.primary : Color.primary.opacity(0.15))
                    .frame(width: step.rawValue == current ? 24 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(OnboardingStep.allCases.count)")
    }
}

private struct OnboardingCopy: View {
    let step: OnboardingStep
    let subject: WelcomeSubject

    var body: some View {
        switch step {
        case .welcome: OnboardingText(detail: "Thoughts keeps what's on your mind and brings it back when it matters again.") { welcome }
        case .capture:
            OnboardingText(
                title: "Say it, scan it or type it.",
                detail: "Each note gets a color for what it's about, so you can find your way back to it."
            )
        case .name:
            OnboardingText(
                title: "What should we call you?",
                detail: "Thoughts says hello when you open it. Your name stays on this device."
            )
        case .plans:
            OnboardingText(
                title: "Put plans where you'll see them.",
                detail: "Send a loose end to Reminders or a plan to Calendar, straight from a note."
            )
        case .setup:
            OnboardingText(
                title: "Let Thoughts listen and look.",
                detail: "Used only while you're recording or scanning. Speech becomes text on this device."
            )
        // These two write their own.
        case .firstScan, .firstThought: EmptyView()
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Somewhere to")
            Text("put your")
            Text(subject.word)
                .foregroundStyle(subject.theme.inkColor)
                .id(subject)
                .transition(.blurReplace)
        }
        .accessibilityElement()
        .accessibilityLabel("Somewhere to put your thoughts.")
    }
}

/// The headline and the line under it, the same on every step.
struct OnboardingText<Title: View>: View {
    let detail: LocalizedStringKey
    @ViewBuilder let title: Title

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            title
                .font(Self.titleFont)
                .tracking(-0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(Self.detailFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // A Mac's own text styles are sized for dense windows. Beside the artwork they need the phone's sizes.
    #if os(macOS)
    private static var titleFont: Font { .system(size: 40, weight: .semibold) }
    private static var detailFont: Font { .system(size: 17) }
    #else
    private static var titleFont: Font { .largeTitle.weight(.semibold) }
    private static var detailFont: Font { .body }
    #endif
}

extension OnboardingText where Title == Text {
    init(title: LocalizedStringKey, detail: LocalizedStringKey) {
        self.init(detail: detail) { Text(title) }
    }
}

/// Text sizes for setup. The phone's own, on both platforms.
enum OnboardingType {
    #if os(macOS)
    static let buttonHeight: CGFloat = 50
    static let buttonWidth: CGFloat = 380
    static let button = Font.system(size: 16, weight: .medium)
    static let body = Font.system(size: 16)
    static let detail = Font.system(size: 14)
    static let headline = Font.system(size: 26, weight: .semibold)
    #else
    static let buttonHeight: CGFloat = 58
    static let buttonWidth = CGFloat.infinity
    static let button = Font.body.weight(.medium)
    static let body = Font.body
    static let detail = Font.subheadline
    static let headline = Font.title.weight(.semibold)
    #endif
}

extension Theme {
    /// The theme's color, deepened enough to read as large text on the page background.
    var inkColor: Color { color.mix(with: .primary, by: 0.22) }
}

/// Black Liquid Glass, for the one main action on a screen.
struct InkButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    static let glass = Glass.regular.tint(Color(light: 0x000000, dark: 0x2C2C32).opacity(0.9))

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(OnboardingType.button.weight(.semibold))
            .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.6))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: OnboardingType.buttonHeight)
            .contentShape(.capsule)
            .glassEffect(Self.glass.interactive(isEnabled), in: .capsule)
            .animation(.smooth(duration: 0.2), value: isEnabled)
    }
}

/// Clear Liquid Glass, for everything beside the main action.
struct ClearGlassButtonStyle: ButtonStyle {
    var isWide = false

    /// On a pale page, clear glass brightens to solid white. A trace of shade keeps it see-through.
    static let glass = Glass.clear.tint(Color.primary.opacity(0.045))

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(OnboardingType.button)
            .foregroundStyle(.primary)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: isWide ? 52 : 44)
            .contentShape(.capsule)
            .glassEffect(Self.glass.interactive(), in: .capsule)
    }
}
