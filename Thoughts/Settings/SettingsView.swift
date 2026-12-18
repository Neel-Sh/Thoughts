import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                AccessCodeSection()
                CloudAnswersSection()
                VoiceSection()
                SetupAgainSection()

                #if DEBUG
                SampleNotesSection()
                #endif
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
        }
    }
}

private struct SetupAgainSection: View {
    @AppStorage(OnboardingGate.finishedKey) private var hasFinishedSetup: Bool?
    @AppStorage(OnboardingGate.stepKey) private var setupStep = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Section {
            Button("Show setup again") {
                dismiss()
                setupStep = 0
                hasFinishedSetup = false
            }
        } footer: { Text("Your notes and settings stay as they are.") }
    }
}

/// Permission to send notes out, shown only when the backend offers cloud answers.
private struct CloudAnswersSection: View {
    @Environment(AssistantSettings.self) private var settings

    private var isAllowed: Binding<Bool> {
        Binding { settings.allowsCloud == true } set: { settings.setAllowsCloud($0) }
    }

    var body: some View {
        if settings.offersCloud {
            Section {
                Toggle("Let OpenAI answer", isOn: isAllowed)
            } footer: {
                Text("Sends the notes that match your question, and what you say in voice mode, to OpenAI. When you talk, that includes the sound of your voice. When this is off, everything stays on this device.")
            }
        }
    }
}

/// Only matters while the phone's own voice reads replies aloud.
private struct VoiceSection: View {
    @Environment(AssistantSettings.self) private var settings

    var body: some View {
        if !settings.usesLiveVoice {
            Section("Voice") {
                Text("For a more natural voice, download a premium one in Settings › Accessibility › Read & Speak.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#if DEBUG
private struct SampleNotesSection: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Section {
            Button("Add sample notes") {
                Task { await SampleNotes.load(into: context) }
                dismiss()
            }
        } footer: { Text("Only in debug builds.") }
    }
}
#endif
