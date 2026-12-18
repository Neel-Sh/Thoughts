import SwiftUI

/// The row in Settings that unlocks OpenAI with a code. Without one, everything is answered on the device.
struct AccessCodeSection: View {
    @Environment(AssistantSettings.self) private var settings
    @State private var isEntering = false

    var body: some View {
        if settings.canUnlock {
            Section {
                if settings.hasAccessCode {
                    LabeledContent("OpenAI") { Text("Unlocked") }
                    Button("Remove Access Code", role: .destructive, action: settings.removeAccessCode)
                } else {
                    Button("Unlock OpenAI…") { isEntering = true }
                }
            } header: {
                Text("Assistant")
            } footer: {
                Text(settings.hasAccessCode
                    ? "Removing the code goes back to answering on this device."
                    : "Thoughts answers with Apple Intelligence, on this device. If you were given an access code, it adds OpenAI for fuller answers and live conversation.")
            }
            .sheet(isPresented: $isEntering) { AccessCodeSheet() }
        }
    }
}

private struct AccessCodeSheet: View {
    @State private var code = ""
    @State private var isChecking = false
    @State private var problem: LocalizedStringKey?
    @FocusState private var isFocused: Bool
    @Environment(AssistantSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    private var canSubmit: Bool { !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isChecking }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Unlock OpenAI").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Paste the access code you were sent.").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                TextField("Access code", text: $code)
                    .textFieldStyle(.plain)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    .submitLabel(.done)
                    #endif
                    .focused($isFocused)
                    .onSubmit(submit)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 12))
                if let problem {
                    Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Once unlocked, the notes that match a question, and what you say in voice mode, are sent to OpenAI. When you talk, that includes the sound of your voice. You can turn this off in Settings.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action: submit) {
                    if isChecking { ProgressView().controlSize(.small) } else { Text("Unlock") }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 420)
        #else
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.medium])
        #endif
        .onAppear { isFocused = true }
        .onChange(of: code) { problem = nil }
    }

    private func submit() {
        guard canSubmit else { return }
        isChecking = true
        Task {
            let result = await settings.unlock(with: code)
            isChecking = false
            switch result {
            case .unlocked: dismiss()
            case .wrongCode: problem = "That code doesn't work. Check it and try again."
            case .unreachable: problem = "Couldn't check the code. Make sure you're online and try again."
            }
        }
    }
}
