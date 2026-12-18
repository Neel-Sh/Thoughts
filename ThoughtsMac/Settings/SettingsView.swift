import Sparkle
import SwiftData
import SwiftUI

struct SettingsView: View {
    let updater: SPUUpdater

    var body: some View {
        Form {
            NameSection()
            QuickThoughtSection()
            AccessCodeSection()
            CloudAnswersSection()
            VoiceSection()
            Toggle("Automatically check for updates", isOn: Binding(
                get: { updater.automaticallyChecksForUpdates },
                set: { updater.automaticallyChecksForUpdates = $0 }
            ))
            SetupAgainSection()

            #if DEBUG
            SampleNotesSection()
            #endif
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct NameSection: View {
    @AppStorage(Greeting.nameKey) private var name = ""

    var body: some View {
        Section {
            TextField("Your name", text: $name, prompt: Text("Optional"))
        } footer: {
            Text("Used to say hello on Today. It stays on this Mac.")
        }
    }
}

private struct QuickThoughtSection: View {
    @Environment(QuickThought.self) private var quickThought
    @AppStorage(QuickThought.shortcutKey) private var usesShortcut = true
    @AppStorage(ThoughtsApp.menuBarKey) private var showsMenuBarIcon = true

    var body: some View {
        Section {
            Toggle("Open a quick thought with \(QuickThought.shortcutLabel)", isOn: $usesShortcut)
                .onChange(of: usesShortcut) { _, isOn in quickThought.setShortcut(isOn: isOn) }
            Toggle("Show Thoughts in the menu bar", isOn: $showsMenuBarIcon)
        } header: {
            Text("Quick thought")
        } footer: {
            Text("A small page that appears over any app, so a thought doesn't have to wait.")
        }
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
                Text("Sends the notes that match your question, and what you say in voice mode, to OpenAI. When you talk, that includes the sound of your voice. When this is off, everything stays on this Mac.")
            }
        }
    }
}

/// Only matters while the Mac's own voice reads replies aloud.
private struct VoiceSection: View {
    @Environment(AssistantSettings.self) private var settings

    var body: some View {
        if !settings.usesLiveVoice {
            Section("Voice") {
                Text("For a more natural voice, download a premium one in System Settings › Accessibility › Read & Speak.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SetupAgainSection: View {
    @AppStorage(OnboardingGate.finishedKey) private var hasFinishedSetup: Bool?
    @AppStorage(OnboardingGate.stepKey) private var setupStep = 0

    var body: some View {
        Section {
            Button("Show setup again") {
                setupStep = 0
                hasFinishedSetup = false
            }
        } footer: { Text("Your notes and settings stay as they are.") }
    }
}

#if DEBUG
private struct SampleNotesSection: View {
    @Environment(\.modelContext) private var context

    var body: some View {
        Section {
            Button("Add sample notes") { Task { await SampleNotes.load(into: context) } }
        } footer: { Text("Only in debug builds.") }
    }
}
#endif
