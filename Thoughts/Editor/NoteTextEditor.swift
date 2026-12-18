import Observation
import SwiftUI

/// Connects the formatting bar and the page around it to the text view.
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
        var canUndo = false
        var canRedo = false
    }

    private(set) var format = Format()
    private(set) var isEditing = false
    @ObservationIgnored fileprivate(set) weak var view: NoteTextView?

    fileprivate func refresh() {
        guard let view else { return }
        let marker = view.currentMarker
        let list: NoteTextView.List? = switch marker?.kind {
        case .bullet: .bullet
        case .number: .number
        case .todo: .todo
        case nil: nil
        }
        let new = Format(
            traits: view.currentTraits, highlight: view.currentHighlight, block: view.currentBlock, list: list,
            canIndent: view.canIndent, canOutdent: view.canOutdent,
            canUndo: view.undoManager?.canUndo ?? false, canRedo: view.undoManager?.canRedo ?? false
        )
        if new != format { format = new }
        if view.isFirstResponder != isEditing { isEditing = view.isFirstResponder }
    }

    func focus(atEnd: Bool = false) {
        guard let view else { return }
        view.becomeFirstResponder()
        if atEnd { view.selectedRange = NSRange(location: view.textStorage.length, length: 0) }
    }

    func endEditing() { view?.resignFirstResponder() }
    func toggle(_ trait: NoteText.Traits) { view?.toggle(trait) }
    func setHighlight(_ color: NoteText.Highlight?) { view?.setHighlight(color) }
    func setBlock(_ block: NoteText.Block) { view?.setBlock(block) }
    func toggleList(_ list: NoteTextView.List) { view?.toggleList(list) }
    func indent(by step: Int) { view?.indent(by: step) }
    func undo() { view?.undoManager?.undo(); refresh() }
    func redo() { view?.undoManager?.redo(); refresh() }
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
                    Text(prompt).font(.body).foregroundStyle(.tertiary).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

private struct NoteTextRepresentable: UIViewRepresentable {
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

    func makeUIView(context: Context) -> NoteTextView {
        let view = NoteTextView()
        let coordinator = context.coordinator
        controller.view = view
        view.accessibilityLabel = String(localized: "Note text")
        view.load(text)
        coordinator.revision = revision
        view.onChange = { [weak view] in
            guard let view else { return }
            coordinator.text.wrappedValue = view.noteText
        }
        view.onStateChange = { [weak controller] in controller?.refresh() }

        let bar = UIHostingController(rootView: FormattingBar(controller: controller))
        bar.view.backgroundColor = .clear
        bar.safeAreaRegions = []
        view.inputAccessoryView = AccessoryHost(content: bar)
        if focusesOnAppear { Task { view.becomeFirstResponder() } }
        return view
    }

    func updateUIView(_ view: NoteTextView, context: Context) {
        context.coordinator.text = $text
        // While typing, the value passed in can lag behind the page, so it's only loaded when told it's new.
        guard context.coordinator.revision != revision else { return }
        context.coordinator.revision = revision
        view.load(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: NoteTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }
}

/// Sits on top of the keyboard and is as tall as the bar inside it.
private final class AccessoryHost: UIView {
    private let content: UIViewController

    init(content: UIViewController) {
        self.content = content
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 60))
        autoresizingMask = .flexibleWidth
        content.view.frame = bounds
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(content.view)
    }

    required init?(coder: NSCoder) { fatalError("Made in code only") }
}
