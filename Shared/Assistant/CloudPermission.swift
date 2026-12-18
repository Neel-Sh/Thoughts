import SwiftUI

extension View {
    /// Asks once before any note is sent to the cloud, then runs `onDecision` either way.
    func cloudPermission(isPresented: Binding<Bool>, onDecision: @escaping () -> Void) -> some View {
        modifier(CloudPermissionPrompt(isPresented: isPresented, onDecision: onDecision))
    }
}

private struct CloudPermissionPrompt: ViewModifier {
    @Binding var isPresented: Bool
    let onDecision: () -> Void
    @Environment(AssistantSettings.self) private var settings

    func body(content: Content) -> some View {
        content.alert("Let OpenAI answer?", isPresented: $isPresented) {
            Button("Allow") { decide(true) }
            Button("Keep on this device", role: .cancel) { decide(false) }
        } message: {
            Text("The notes that match your question, and what you say in voice mode, are sent to OpenAI. When you talk, that includes the sound of your voice. You can change this in Settings.")
        }
    }

    private func decide(_ isAllowed: Bool) {
        settings.setAllowsCloud(isAllowed)
        onDecision()
    }
}
