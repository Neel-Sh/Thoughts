import SwiftData
import SwiftUI

/// Shows setup the first time, then the app. Anyone who already has notes goes straight in.
struct OnboardingGate: View {
    static let finishedKey = "hasFinishedSetup"
    static let stepKey = "setupStep"

    /// Nil until someone finishes setup; false when they ask to see it again from Settings.
    @AppStorage(Self.finishedKey) private var hasFinished: Bool?
    @Environment(\.modelContext) private var context
    @State private var startedWithNotes: Bool?

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            if hasFinished == true || (hasFinished == nil && startedWithNotes == true) {
                RootView().transition(.opacity)
            } else if hasFinished == false || startedWithNotes == false {
                OnboardingView { withAnimation(.smooth(duration: 0.5)) { hasFinished = true } }
                    .transition(.opacity)
            }
        }
        .onAppear {
            guard startedWithNotes == nil else { return }
            // Decided once, so saving the first thought during setup doesn't end it early.
            var hasNotes = ((try? context.fetchCount(FetchDescriptor<Note>())) ?? 0) > 0
            #if DEBUG
            hasNotes = hasNotes || UserDefaults.standard.bool(forKey: "sampleNotes")
            #endif
            // Notes saved partway through setup don't count: pick up where it stopped.
            startedWithNotes = hasNotes && UserDefaults.standard.integer(forKey: Self.stepKey) == 0
        }
    }
}
