import SwiftUI

extension View {
    /// Floats the plus button over a screen, above the tab bar.
    func captureButton() -> some View { modifier(CaptureButtonOverlay()) }
}

/// Space a scrolling screen leaves at its end so its last row can clear the plus button.
let captureButtonClearance: CGFloat = 88

private struct CaptureButtonOverlay: ViewModifier {
    @State private var isOpen = false
    @Environment(CaptureCenter.self) private var capture

    func body(content: Content) -> some View {
        content
            .overlay {
                // Softens the page so the choices stand out. Tapping anywhere closes them.
                Color(.systemBackground)
                    .opacity(isOpen ? 0.7 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(isOpen)
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .bottomTrailing) {
                HStack(alignment: .bottom, spacing: 12) {
                    PageImportStatus().opacity(isOpen ? 0 : 1)
                    CaptureButton(isOpen: $isOpen)
                }
                .padding(.leading, 20)
                .padding(.trailing, 20)
                .padding(.bottom, 12)
                .animation(.snappy, value: capture.importer.phase)
            }
            // Stays behind the keyboard instead of riding on top of it.
            .ignoresSafeArea(.keyboard)
            .onDisappear { isOpen = false }
    }

    private func close() {
        withAnimation(.snappy(duration: 0.25)) { isOpen = false }
    }
}

/// One plus button that opens into camera, voice and write.
private struct CaptureButton: View {
    @Binding var isOpen: Bool
    @Environment(CaptureCenter.self) private var capture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(alignment: .trailing, spacing: 12) {
                if isOpen {
                    Menu {
                        CaptureMenuItems(onPick: closeAfterMenu)
                    } label: {
                        CaptureChoiceLabel(title: "Camera", symbol: "camera")
                    }
                    .modifier(CaptureChoiceGlass(id: "camera", namespace: glass))

                    Button { pick { capture.cover = .voiceNote } } label: {
                        CaptureChoiceLabel(title: "Voice", symbol: "waveform")
                    }
                    .modifier(CaptureChoiceGlass(id: "voice", namespace: glass))

                    Button { pick(capture.write) } label: {
                        CaptureChoiceLabel(title: "Write", symbol: "pencil.line")
                    }
                    .modifier(CaptureChoiceGlass(id: "write", namespace: glass))
                }

                Button(action: toggle) {
                    Image(systemName: "plus")
                        .font(.title2.weight(.semibold))
                        .rotationEffect(.degrees(isOpen ? 45 : 0))
                        .foregroundStyle(Color(.systemBackground))
                        .frame(width: 60, height: 60)
                        .contentShape(.circle)
                }
                .glassEffect(.regular.tint(.accentColor).interactive(), in: .circle)
                .glassEffectID("plus", in: glass)
                .accessibilityLabel(isOpen ? "Close" : "New thought")
                .accessibilityIdentifier("capture")
            }
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(.impact(weight: .light), trigger: isOpen)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isOpen ? .isModal : [])
        .accessibilityAction(.escape, close)
    }

    private var animation: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .bouncy(duration: 0.4, extraBounce: 0.05) }

    private func toggle() { withAnimation(animation) { isOpen.toggle() } }
    private func close() { withAnimation(.snappy(duration: 0.25)) { isOpen = false } }

    /// The Camera button has to stay on screen until its menu has finished closing.
    /// Removing it sooner cancels the picker the menu just asked for.
    private func closeAfterMenu() {
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            close()
        }
    }

    private func pick(_ action: () -> Void) {
        close()
        action()
    }
}

private struct CaptureChoiceLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    /// The same for every choice, so they line up as one set.
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 148

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 24)
        }
        .foregroundStyle(.primary)
        .padding(.leading, 20)
        .padding(.trailing, 18)
        .frame(width: width)
        .frame(minHeight: 52)
        .contentShape(.capsule)
    }
}

private struct CaptureChoiceGlass: ViewModifier {
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        content
            .glassEffect(.regular.interactive(), in: .capsule)
            .glassEffectID(id, in: namespace)
            .glassEffectTransition(.matchedGeometry)
    }
}
