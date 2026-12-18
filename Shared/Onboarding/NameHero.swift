import SwiftUI

/// Asks what to call you and shows the greeting it makes as you type.
struct NameHero: View {
    @Binding var name: String
    let onSubmit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(Greeting.text(name: name))
                .font(OnboardingType.headline)
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.2), value: name)
                .lineLimit(2)
                .accessibilityLabel("Preview: \(Greeting.text(name: name))")
            TextField("Your name", text: $name)
                .textFieldStyle(.plain)
                .font(OnboardingType.body)
                .textContentType(.givenName)
                .submitLabel(.continue)
                .focused($isFocused)
                .onSubmit(onSubmit)
                .padding(.horizontal, 18)
                .frame(minHeight: 52)
                .background(Color.primary.opacity(0.05), in: .capsule)
                .accessibilityIdentifier("onboarding-name")
        }
        .padding(28)
        .background(Color.card, in: .rect(cornerRadius: 28))
        .frame(maxWidth: 420)
        .onAppear { isFocused = true }
    }
}
