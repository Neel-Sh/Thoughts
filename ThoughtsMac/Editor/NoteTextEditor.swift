import Observation
import SwiftUI

/// Connects the formatting bar, the Format menu and the page around it to the text view.
@Observable
final class NoteTextController {
    /// What the formatting bar shows as switched on.
    struct Format: Equatable {
        var traits: NoteText.Traits = []
        var highlight: NoteText.Highlight?
        var block = NoteText.Block.body
        var list: NoteTextView.List?
        var canIndent = false
        var canOutdent = false
        var hasSelection = false
    }

    private(set) var format = Format()
    private(set) var isEditing = false
    @ObservationIgnored fileprivate(set) weak var view: NoteTextView?

    fileprivate func refresh() {
        guard let view else { return }
        let list: NoteTextView.List? = switch view.currentMarker?.kind {
        case .bullet: .bullet
        case .number: .number
        case .todo: .todo
        case nil: nil
        }
        let new = Format(
            traits: view.currentTraits, highlight: view.currentHighlight, block: view.currentBlock, list: list,
            canIndent: view.canIndent, canOutdent: view.canOutdent, hasSelection: view.hasSelection
        )
        if new != format { format = new }
        if view.isEditing != isEditing { isEditing = view.isEditing }
    }

    func focus(atEnd: Bool = false) {
        guard let view else { return }
        view.window?.makeFirstResponder(view)
        if atEnd { view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0)) }
    }

    func endEditing() {
        guard let view, view.isEditing else { return }
        view.window?.makeFirstResponder(nil)
    }

    func toggle(_ trait: NoteText.Traits) { view?.toggle(trait) }
    func setHighlight(_ color: NoteText.Highlight?) { view?.setHighlight(color) }
    func setBlock(_ block: NoteText.Block) { view?.setBlock(block) }
    func toggleList(_ list: NoteTextView.List) { view?.toggleList(list) }
    func indent(by step: Int) { view?.indent(by: step) }
}

/// A page of formatted text that grows with its words.
struct NoteTextEditor: View {
    @Binding var text: NoteText
    /// Change this when the text is replaced from outside, so the page loads it again.
    var revision = 0
    let controller: NoteTextController
    var prompt: LocalizedStringKey = "Write something"
    var focusesOnAppear = false

    var body: some View {
        NoteTextRepresentable(text: $text, revision: revision, controller: controller, focusesOnAppear: focusesOnAppear)
            .overlay(alignment: .topLeading) {
                if text.text.isEmpty {
                    Text(prompt)
                        .font(.system(size: NoteTextStyle.bodySize))
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private struct NoteTextRepresentable: NSViewRepresentable {
    @Binding var text: NoteText
    let revision: Int
    let controller: NoteTextController
    let focusesOnAppear: Bool

    final class Coordinator {
        var text: Binding<NoteText>
        var revision = 0
        init(text: Binding<NoteText>) { self.text = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NoteTextView {
        let view = NoteTextView()
        let coordinator = context.coordinator
        controller.view = view
        view.load(text)
        coordinator.revision = revision
        view.onChange = { [weak view] in
            guard let view else { return }
            coordinator.text.wrappedValue = view.noteText
        }
        view.onStateChange = { [weak controller] in controller?.refresh() }
        view.focusesWhenShown = focusesOnAppear
        return view
    }

    func updateNSView(_ view: NoteTextView, context: Context) {
        context.coordinator.text = $text
        // While typing, the value passed in can lag behind the page, so it's only loaded when told it's new.
        guard context.coordinator.revision != revision else { return }
        context.coordinator.revision = revision
        view.load(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NoteTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }
}

extension FocusedValues {
    /// The page being written on in the front window, for the Format menu.
    @Entry var noteText: NoteTextController?
}
