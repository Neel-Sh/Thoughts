import SwiftData
import SwiftUI

/// A blank page with the keyboard already up. Closing it never loses words.
struct QuickNoteSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var text = NoteText()
    @State private var controller = NoteTextController()
    @State private var pageHeight: CGFloat = 0
    @State private var isConfirmingDiscard = false

    private var isEmpty: Bool { text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                NoteTextEditor(text: $text, controller: controller, prompt: "What's on your mind?", focusesOnAppear: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: pageHeight, alignment: .top)
                    .background { Color.clear.contentShape(.rect).onTapGesture { controller.focus(atEnd: true) } }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { pageHeight = $0 }
            .navigationTitle("New thought")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark", role: .cancel) {
                            if isEmpty { dismiss() } else { isConfirmingDiscard = true }
                        }
                        .confirmationDialog("Discard this thought?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                            Button("Keep writing", role: .cancel) {}
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", systemImage: "checkmark", role: .confirm, action: save)
                            .disabled(isEmpty)
                    }
                }
        }
        .interactiveDismissDisabled(!isEmpty)
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let note = Note()
        note.richBody = text.trimmed
        context.insert(note)
        try? context.save()
        Task { await NoteProcessor.process(note) }
        dismiss()
    }
}
