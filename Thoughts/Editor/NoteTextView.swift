import UIKit

/// The page you write on. Handles lists, checkboxes, headings, highlights and undo on top of the system text view.
final class NoteTextView: UITextView {
    enum List { case bullet, number, todo }

    /// Called after the words or their look change.
    var onChange: (() -> Void)?
    /// Called when the cursor moves or the look at the cursor changes.
    var onStateChange: (() -> Void)?

    private static let pasteboardType = "com.neelsharma.thoughts.note-text"
    private var editedRange: NSRange?
    private var isApplying = false
    private var lastSelection = NSRange(location: 0, length: 0)

    private lazy var checkboxTap = UITapGestureRecognizer(target: self, action: #selector(toggleTappedCheckbox))

    init() {
        super.init(frame: .zero, textContainer: nil)
        backgroundColor = .clear
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        allowsEditingTextAttributes = true
        supportsAdaptiveImageGlyph = false
        allowedWritingToolsResultOptions = .plainText
        textDragInteraction?.isEnabled = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        delegate = self
        textStorage.delegate = self
        textLayoutManager?.delegate = self
        checkboxTap.delegate = self
        addGestureRecognizer(checkboxTap)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) { (view: NoteTextView, _) in
            view.restyleEverything()
        }
        typingAttributes = NoteTextStyle.attributes(block: .body)
    }

    required init?(coder: NSCoder) { fatalError("Made in code only") }

    // MARK: Content

    var noteText: NoteText { NoteTextStyle.noteText(from: textStorage) }

    func load(_ note: NoteText) {
        isApplying = true
        textStorage.setAttributedString(NoteTextStyle.attributed(note))
        isApplying = false
        editedRange = nil
        undoManager?.removeAllActions(withTarget: self)
        selectedRange = NSRange(location: textStorage.length, length: 0)
        refreshTypingAttributes()
        invalidateIntrinsicContentSize()
        onStateChange?()
    }

    private func restyleEverything() {
        isApplying = true
        NoteTextStyle.restyle(textStorage, in: NSRange(location: 0, length: textStorage.length))
        isApplying = false
        editedRange = nil
        refreshTypingAttributes()
        invalidateIntrinsicContentSize()
    }

    // MARK: Paragraphs

    private var string: NSString { textStorage.string as NSString }

    private func paragraph(at location: Int) -> NSRange {
        string.paragraphRange(for: NSRange(location: min(location, string.length), length: 0))
    }

    private func paragraphs(in range: NSRange) -> [NSRange] {
        var found: [NSRange] = []
        var location = range.location
        repeat {
            let next = paragraph(at: location)
            found.append(next)
            guard next.length > 0 else { break }
            location = NSMaxRange(next)
        } while location < NSMaxRange(range)
        return found
    }

    private func marker(of paragraph: NSRange) -> ListMarker? { ListMarker(line: NoteTextStyle.plain(textStorage, in: paragraph)) }

    /// The paragraph's length without its line ending.
    private func contentEnd(of paragraph: NSRange) -> Int {
        var end = 0
        string.getParagraphStart(nil, end: nil, contentsEnd: &end, for: paragraph)
        return end
    }

    private func block(of paragraph: NSRange) -> NoteText.Block {
        NoteTextStyle.block(of: paragraph.length > 0 ? textStorage.attributes(at: paragraph.location, effectiveRange: nil) : typingAttributes)
    }

    // MARK: State at the cursor

    var currentTraits: NoteText.Traits {
        guard selectedRange.length > 0 else { return NoteTextStyle.traits(of: typingAttributes, in: NoteTextStyle.block(of: typingAttributes)) }
        // A style counts as on only when everything selected has it.
        var shared: NoteText.Traits = [.bold, .italic, .underline, .strikethrough]
        for (_, attributes) in styledRuns(in: selectedRange) {
            shared.formIntersection(NoteTextStyle.traits(of: attributes, in: NoteTextStyle.block(of: attributes)))
        }
        return shared
    }

    var currentHighlight: NoteText.Highlight? {
        guard selectedRange.length > 0 else { return NoteTextStyle.highlight(of: typingAttributes) }
        return NoteTextStyle.highlight(of: textStorage.attributes(at: selectedRange.location, effectiveRange: nil))
    }

    var currentBlock: NoteText.Block { block(of: paragraph(at: selectedRange.location)) }
    var currentMarker: ListMarker? { marker(of: paragraph(at: selectedRange.location)) }

    /// Runs of text in a range, leaving out bullets, checkboxes and line endings.
    private func styledRuns(in range: NSRange) -> [(NSRange, [NSAttributedString.Key: Any])] {
        var runs: [(NSRange, [NSAttributedString.Key: Any])] = []
        for paragraph in paragraphs(in: range) {
            let start = paragraph.location + (marker(of: paragraph)?.length ?? 0)
            let words = NSIntersectionRange(range, NSRange(location: start, length: max(0, contentEnd(of: paragraph) - start)))
            guard words.length > 0 else { continue }
            textStorage.enumerateAttributes(in: words) { attributes, found, _ in runs.append((found, attributes)) }
        }
        return runs
    }

    /// New words look like the ones before them, except at the start of a line, where they follow that line.
    private func refreshTypingAttributes() {
        let caret = selectedRange.location
        let paragraph = paragraph(at: caret)
        let marker = marker(of: paragraph)
        let start = paragraph.location + (marker?.length ?? 0)
        var source: [NSAttributedString.Key: Any] = [:]
        if caret > start {
            source = textStorage.attributes(at: caret - 1, effectiveRange: nil)
        } else if start < contentEnd(of: paragraph) {
            source = textStorage.attributes(at: start, effectiveRange: nil)
        } else if paragraph.length > 0 {
            source = [.noteBlock: block(of: paragraph).rawValue]
        }
        let block = NoteTextStyle.block(of: source)
        typingAttributes = NoteTextStyle.attributes(
            block: block, traits: NoteTextStyle.traits(of: source, in: block), highlight: NoteTextStyle.highlight(of: source),
            marker: marker, isFirst: paragraph.location == 0
        )
    }

    // MARK: Changing text with undo

    /// Makes one undoable change. `change` edits the text and returns where the cursor goes.
    private func perform(_ change: () -> NSRange) {
        let before = NSAttributedString(attributedString: textStorage)
        let selection = selectedRange
        inputDelegate?.textWillChange(self)
        isApplying = true
        textStorage.beginEditing()
        let newSelection = change()
        textStorage.endEditing()
        isApplying = false
        restyleEdited(including: newSelection)
        inputDelegate?.textDidChange(self)
        select(newSelection)
        registerUndo(to: before, selection: selection)
        finishChange()
    }

    private func registerUndo(to text: NSAttributedString, selection: NSRange) {
        undoManager?.registerUndo(withTarget: self) { view in
            let current = NSAttributedString(attributedString: view.textStorage)
            let currentSelection = view.selectedRange
            view.inputDelegate?.textWillChange(view)
            view.isApplying = true
            view.textStorage.setAttributedString(text)
            view.isApplying = false
            view.editedRange = nil
            view.inputDelegate?.textDidChange(view)
            view.select(selection)
            view.registerUndo(to: current, selection: currentSelection)
            view.finishChange()
        }
    }

    private func select(_ range: NSRange) {
        let length = textStorage.length
        let location = min(range.location, length)
        lastSelection = NSRange(location: location, length: min(range.length, length - location))
        selectedRange = lastSelection
        refreshTypingAttributes()
    }

    private func restyleEdited(including selection: NSRange? = nil) {
        var range = editedRange ?? selection ?? selectedRange
        if let selection { range = NSUnionRange(range, selection) }
        isApplying = true
        NoteTextStyle.restyle(textStorage, in: range)
        isApplying = false
        editedRange = nil
    }

    private func finishChange() {
        invalidateIntrinsicContentSize()
        onChange?()
        onStateChange?()
    }

    /// Keeps numbered lists counting up after lines are added, moved or removed. Returns the cursor's new place.
    private func renumber(keeping caret: Int) -> Int {
        var caret = caret
        var counts: [Int: Int] = [:]
        var location = 0
        while location < string.length {
            let paragraph = paragraph(at: location)
            var length = paragraph.length
            if let marker = marker(of: paragraph) {
                counts = counts.filter { $0.key <= marker.indent }
                if case .number(let number) = marker.kind {
                    // A list keeps whatever number it was started with.
                    let expected = counts[marker.indent].map { $0 + 1 } ?? number
                    counts[marker.indent] = expected
                    if expected != number, expected < 1000 {
                        let digits = NSRange(location: paragraph.location + marker.indent, length: String(number).utf16.count)
                        textStorage.replaceCharacters(in: digits, with: String(expected))
                        let change = String(expected).utf16.count - digits.length
                        length += change
                        if caret > digits.location { caret += change }
                    }
                } else {
                    counts[marker.indent] = nil
                }
            } else {
                counts = [:]
            }
            location = paragraph.location + length
        }
        return caret
    }

    // MARK: Inline styles

    func toggle(_ trait: NoteText.Traits) {
        let turnOn = !currentTraits.contains(trait)
        updateInline { traits, _ in if turnOn { traits.insert(trait) } else { traits.remove(trait) } }
    }

    func setHighlight(_ color: NoteText.Highlight?) {
        updateInline { _, highlight in highlight = color }
    }

    private func updateInline(_ update: (inout NoteText.Traits, inout NoteText.Highlight?) -> Void) {
        func updated(_ attributes: [NSAttributedString.Key: Any], marker: ListMarker?, isFirst: Bool) -> [NSAttributedString.Key: Any] {
            let block = NoteTextStyle.block(of: attributes)
            var traits = NoteTextStyle.traits(of: attributes, in: block)
            var highlight = NoteTextStyle.highlight(of: attributes)
            update(&traits, &highlight)
            return NoteTextStyle.attributes(block: block, traits: traits, highlight: highlight, marker: marker, isFirst: isFirst)
        }
        guard selectedRange.length > 0 else {
            let paragraph = paragraph(at: selectedRange.location)
            typingAttributes = updated(typingAttributes, marker: marker(of: paragraph), isFirst: paragraph.location == 0)
            onStateChange?()
            return
        }
        let selection = selectedRange
        let runs = styledRuns(in: selection)
        guard !runs.isEmpty else { return }
        perform {
            for (range, attributes) in runs {
                let paragraph = paragraph(at: range.location)
                textStorage.setAttributes(updated(attributes, marker: marker(of: paragraph), isFirst: paragraph.location == 0), range: range)
            }
            return selection
        }
    }

    // MARK: Paragraph styles

    func setBlock(_ block: NoteText.Block) {
        let start = paragraph(at: selectedRange.location)
        if start.length == 0 {
            typingAttributes = NoteTextStyle.attributes(block: block, isFirst: start.location == 0)
            onStateChange?()
            return
        }
        var selection = selectedRange
        perform {
            for paragraph in paragraphs(in: selection).reversed() where paragraph.length > 0 {
                var paragraph = paragraph
                if block != .body, let marker = marker(of: paragraph) {
                    removeMarker(marker, from: &paragraph, selection: &selection)
                }
                guard paragraph.length > 0 else { continue }
                // Read styles as they are now, since a heading's own bold shouldn't stay behind.
                var runs: [(NSRange, NoteText.Traits, NoteText.Highlight?)] = []
                textStorage.enumerateAttributes(in: paragraph) { attributes, range, _ in
                    runs.append((range, NoteTextStyle.traits(of: attributes, in: NoteTextStyle.block(of: attributes)), NoteTextStyle.highlight(of: attributes)))
                }
                for (range, traits, highlight) in runs where textStorage.attribute(.attachment, at: range.location, effectiveRange: nil) == nil {
                    textStorage.setAttributes(NoteTextStyle.attributes(block: block, traits: traits, highlight: highlight), range: range)
                }
            }
            return selection
        }
    }

    private func removeMarker(_ marker: ListMarker, from paragraph: inout NSRange, selection: inout NSRange) {
        textStorage.deleteCharacters(in: NSRange(location: paragraph.location, length: marker.length))
        adjust(&selection, at: paragraph.location, removed: marker.length, added: 0)
        paragraph.length -= marker.length
    }

    /// Moves a selection to match a change made at the start of a line.
    private func adjust(_ selection: inout NSRange, at location: Int, removed: Int, added: Int) {
        func moved(_ position: Int) -> Int {
            if position < location { return position }
            return max(location + added, position + added - removed)
        }
        let start = moved(selection.location)
        selection = NSRange(location: start, length: max(0, moved(NSMaxRange(selection)) - start))
    }

    func toggleList(_ list: List) {
        let kind: ListMarker.Kind = switch list {
        case .bullet: .bullet
        case .number: .number(1)
        case .todo: .todo(isDone: false)
        }
        var selection = selectedRange
        let lines = paragraphs(in: selection)
        // Blank lines inside a selection stay blank.
        let targets = lines.count == 1 ? lines : lines.filter { contentEnd(of: $0) > $0.location }
        let isAlreadyOn = targets.allSatisfy { marker(of: $0)?.kind.isSameList(as: kind) == true }
        perform {
            for target in targets.reversed() {
                var paragraph = target
                let old = marker(of: paragraph)
                if let old { removeMarker(old, from: &paragraph, selection: &selection) }
                if !isAlreadyOn { insert(ListMarker(indent: old?.indent ?? 0, kind: kind), at: paragraph.location, selection: &selection) }
            }
            let end = NSMaxRange(selection)
            let newEnd = renumber(keeping: end)
            if selection.length == 0 { selection.location = newEnd } else { selection.length += newEnd - end }
            return selection
        }
    }

    private func insert(_ marker: ListMarker, at location: Int, selection: inout NSRange) {
        textStorage.insert(NSAttributedString(string: marker.text, attributes: NoteTextStyle.attributes(block: .body)), at: location)
        adjust(&selection, at: location, removed: 0, added: marker.length)
    }

    var canIndent: Bool { currentMarker.map { $0.indent < ListMarker.deepest } ?? false }
    var canOutdent: Bool { currentMarker.map { $0.indent > 0 } ?? false }

    func indent(by step: Int) {
        var selection = selectedRange
        let targets = paragraphs(in: selection).filter {
            guard let marker = marker(of: $0) else { return false }
            return (0...ListMarker.deepest).contains(marker.indent + step)
        }
        guard !targets.isEmpty else { return }
        perform {
            for paragraph in targets.reversed() {
                if step > 0 {
                    textStorage.insert(NSAttributedString(string: "\t", attributes: NoteTextStyle.attributes(block: .body)), at: paragraph.location)
                } else {
                    textStorage.deleteCharacters(in: NSRange(location: paragraph.location, length: 1))
                }
                if let moved = marker(of: self.paragraph(at: paragraph.location)), case .number(let number) = moved.kind, step > 0, number != 1 {
                    // A deeper list starts counting again.
                    textStorage.replaceCharacters(in: NSRange(location: paragraph.location + moved.indent, length: String(number).utf16.count), with: "1")
                    adjust(&selection, at: paragraph.location, removed: String(number).utf16.count, added: 1)
                }
                adjust(&selection, at: paragraph.location, removed: step > 0 ? 0 : 1, added: step > 0 ? 1 : 0)
            }
            let end = NSMaxRange(selection)
            let newEnd = renumber(keeping: end)
            if selection.length == 0 { selection.location = newEnd } else { selection.length += newEnd - end }
            return selection
        }
    }

    // MARK: Typing

    /// Returns true when the change was handled here instead of by the system.
    private func handle(_ text: String, in range: NSRange) -> Bool {
        let paragraph = paragraph(at: range.location)
        let marker = marker(of: paragraph)
        if text == "\n" { return handleReturn(in: range, paragraph: paragraph, marker: marker) }
        if text == " ", range.length == 0, marker == nil, startList(at: range.location, paragraph: paragraph) { return true }
        // Removing or adding lines inside a numbered list changes the numbers after it.
        let changesLines = text.contains("\n") || string.substring(with: range).contains("\n")
        if changesLines, hasNumbers(near: range) {
            replace(range, with: NSAttributedString(string: text, attributes: typingAttributes))
            return true
        }
        return false
    }

    private func hasNumbers(near range: NSRange) -> Bool {
        paragraphs(in: NSRange(location: range.location, length: range.length + 1)).contains {
            if case .number = marker(of: $0)?.kind { true } else { false }
        }
    }

    private func replace(_ range: NSRange, with text: NSAttributedString) {
        perform {
            textStorage.replaceCharacters(in: range, with: text)
            return NSRange(location: renumber(keeping: range.location + text.length), length: 0)
        }
    }

    private func handleReturn(in range: NSRange, paragraph: NSRange, marker: ListMarker?) -> Bool {
        let block = block(of: paragraph)
        let isEmptyLine = range.length == 0 && contentEnd(of: paragraph) == paragraph.location + (marker?.length ?? 0)

        if let marker {
            if isEmptyLine {
                // Return on an empty item steps out of the list.
                if marker.indent > 0 { indent(by: -1) } else { clearMarker(marker, in: paragraph) }
                return true
            }
            guard range.location >= paragraph.location + marker.length else { return false }
            let kind: ListMarker.Kind = switch marker.kind {
            case .bullet: .bullet
            case .number(let number): .number(number + 1)
            case .todo: .todo(isDone: false)
            }
            let next = "\n" + ListMarker(indent: marker.indent, kind: kind).text
            replace(range, with: NSAttributedString(string: next, attributes: NoteTextStyle.attributes(block: .body)))
            return true
        }
        if block == .quote, isEmptyLine {
            setBlock(.body)
            return true
        }
        if block.isHeading, NSMaxRange(range) >= contentEnd(of: paragraph), range.location > paragraph.location {
            // The line after a heading is ordinary text.
            let end = NSMaxRange(paragraph) > contentEnd(of: paragraph)
            perform {
                textStorage.replaceCharacters(in: range, with: NSAttributedString(string: "\n", attributes: NoteTextStyle.attributes(block: block)))
                let next = NSRange(location: range.location + 1, length: end ? 1 : 0)
                if end { textStorage.setAttributes(NoteTextStyle.attributes(block: .body), range: next) }
                return NSRange(location: next.location, length: 0)
            }
            return true
        }
        return false
    }

    /// Turns "- ", "1. ", "[] ", "# " and "> " at the start of a line into real formatting.
    private func startList(at location: Int, paragraph: NSRange) -> Bool {
        let typed = string.substring(with: NSRange(location: paragraph.location, length: location - paragraph.location))
        let shortcut = NSRange(location: paragraph.location, length: location - paragraph.location)
        let kind: ListMarker.Kind
        switch typed {
        case "-", "*", "•": kind = .bullet
        case "[]", "[ ]": kind = .todo(isDone: false)
        case "[x]", "[X]": kind = .todo(isDone: true)
        case "#", "##", "###", ">":
            let block: NoteText.Block = switch typed {
            case "#": .title
            case "##": .heading
            case "###": .subheading
            default: .quote
            }
            perform {
                textStorage.deleteCharacters(in: shortcut)
                let rest = self.paragraph(at: shortcut.location)
                if rest.length > 0 { textStorage.addAttribute(.noteBlock, value: block.rawValue, range: rest) }
                return NSRange(location: shortcut.location, length: 0)
            }
            if self.paragraph(at: shortcut.location).length == 0 {
                typingAttributes = NoteTextStyle.attributes(block: block, isFirst: shortcut.location == 0)
                onStateChange?()
            }
            return true
        default:
            guard let number = ListMarker(line: typed.replacing(")", with: ".") + " "), case .number = number.kind, number.indent == 0 else { return false }
            kind = number.kind
        }
        let marker = ListMarker(kind: kind)
        perform {
            textStorage.replaceCharacters(in: shortcut, with: NSAttributedString(string: marker.text, attributes: NoteTextStyle.attributes(block: .body)))
            return NSRange(location: renumber(keeping: shortcut.location + marker.length), length: 0)
        }
        return true
    }

    private func clearMarker(_ marker: ListMarker, in paragraph: NSRange) {
        var paragraph = paragraph, selection = selectedRange
        perform {
            removeMarker(marker, from: &paragraph, selection: &selection)
            return NSRange(location: renumber(keeping: selection.location), length: 0)
        }
    }

    override func deleteBackward() {
        let caret = selectedRange
        if caret.length == 0, markedTextRange == nil {
            let paragraph = paragraph(at: caret.location)
            if let marker = marker(of: paragraph), caret.location <= paragraph.location + marker.length {
                if marker.indent > 0 { indent(by: -1) } else { clearMarker(marker, in: paragraph) }
                return
            }
            if caret.location == paragraph.location, block(of: paragraph) != .body {
                setBlock(.body)
                return
            }
        }
        super.deleteBackward()
    }

    // MARK: Checkboxes

    private func checkbox(at point: CGPoint) -> (paragraph: NSRange, marker: ListMarker)? {
        guard let position = closestPosition(to: point) else { return nil }
        let paragraph = paragraph(at: offset(from: beginningOfDocument, to: position))
        guard let marker = marker(of: paragraph), case .todo = marker.kind,
              let start = self.position(from: beginningOfDocument, offset: paragraph.location + marker.indent),
              let end = self.position(from: start, offset: 1), let box = textRange(from: start, to: end) else { return nil }
        return firstRect(for: box).insetBy(dx: -12, dy: -10).contains(point) ? (paragraph, marker) : nil
    }

    @objc private func toggleTappedCheckbox(_ tap: UITapGestureRecognizer) {
        guard let (paragraph, marker) = checkbox(at: tap.location(in: self)), case .todo(let isDone) = marker.kind else { return }
        let selection = selectedRange
        perform {
            textStorage.replaceCharacters(
                in: NSRange(location: paragraph.location + marker.indent, length: 1),
                with: NSAttributedString(string: isDone ? ListMarker.openBox : ListMarker.doneBox, attributes: NoteTextStyle.attributes(block: .body))
            )
            return selection
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: Copy and paste

    override func copy(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        let note = NoteTextStyle.noteText(from: textStorage.attributedSubstring(from: selectedRange))
        var item: [String: Any] = ["public.utf8-plain-text": note.text]
        if let data = try? JSONEncoder().encode(note) { item[Self.pasteboardType] = data }
        UIPasteboard.general.setItems([item])
    }

    override func cut(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        copy(sender)
        replace(selectedRange, with: NSAttributedString())
    }

    override func paste(_ sender: Any?) {
        let pasteboard = UIPasteboard.general
        let note: NoteText
        if let data = pasteboard.data(forPasteboardType: Self.pasteboardType), let own = try? JSONDecoder().decode(NoteText.self, from: data) {
            note = own
        } else if let data = pasteboard.data(forPasteboardType: "public.rtf"),
                  let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
                  !rich.containsAttachments(in: NSRange(location: 0, length: rich.length)) {
            note = NoteTextStyle.noteText(from: rich)
        } else if let plain = pasteboard.string {
            note = NoteTextReader.read(plain)
        } else {
            return
        }
        guard !note.text.isEmpty else { return }
        replace(selectedRange, with: NoteTextStyle.attributed(note))
    }

    // MARK: Keyboard shortcuts

    override func toggleBoldface(_ sender: Any?) { toggle(.bold) }
    override func toggleItalics(_ sender: Any?) { toggle(.italic) }
    override func toggleUnderline(_ sender: Any?) { toggle(.underline) }

    override var keyCommands: [UIKeyCommand]? {
        guard currentMarker != nil else { return super.keyCommands }
        let deeper = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(indentLine))
        let shallower = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(outdentLine))
        for command in [deeper, shallower] { command.wantsPriorityOverSystemBehavior = true }
        return (super.keyCommands ?? []) + [deeper, shallower]
    }

    @objc private func indentLine() { indent(by: 1) }
    @objc private func outdentLine() { indent(by: -1) }

    // MARK: Keeping the cursor in view

    /// The page scrolls, not this view, so it has to follow the cursor itself.
    func scrollToCursor() {
        guard isFirstResponder, let end = selectedTextRange?.end else { return }
        var ancestor = superview
        while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
        guard let page = ancestor as? UIScrollView else { return }
        let caret = page.convert(caretRect(for: end), from: self)
        // Before layout the cursor has no real place yet.
        guard caret.minY.isFinite, caret.height > 4 else { return }
        let insets = page.adjustedContentInset
        let top = page.bounds.minY + insets.top + 8
        let bottom = page.bounds.maxY - insets.bottom - 16
        var offset = page.contentOffset
        if caret.maxY > bottom { offset.y += caret.maxY - bottom } else if caret.minY < top { offset.y -= top - caret.minY } else { return }
        page.setContentOffset(offset, animated: false)
    }
}

// MARK: - Delegates

extension NoteTextView: UITextViewDelegate {
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard markedTextRange == nil, undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return true }
        return !handle(text, in: range)
    }

    func textViewDidChange(_ textView: UITextView) {
        guard !isApplying, markedTextRange == nil, !isWritingToolsActive else { return }
        restyleEdited()
        refreshTypingAttributes()
        finishChange()
    }

    func textViewWritingToolsDidEnd(_ textView: UITextView) {
        restyleEverything()
        finishChange()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isApplying, markedTextRange == nil else { return }
        if selectedRange.length == 0, let kept = caretOutsideMarker(), kept != selectedRange.location {
            lastSelection = NSRange(location: kept, length: 0)
            selectedRange = lastSelection
            return
        }
        // Typing also moves the cursor; the style picked for the next words has to survive until then.
        if selectedRange != lastSelection, editedRange == nil { refreshTypingAttributes() }
        lastSelection = selectedRange
        onStateChange?()
        scrollToCursor()
    }

    /// The cursor never sits inside a bullet. Moving back from the first word goes to the line above.
    private func caretOutsideMarker() -> Int? {
        let caret = selectedRange.location
        let paragraph = paragraph(at: caret)
        guard let marker = marker(of: paragraph), caret < paragraph.location + marker.length else { return nil }
        let start = paragraph.location + marker.length
        if lastSelection == NSRange(location: start, length: 0), caret == start - 1, paragraph.location > 0 { return paragraph.location - 1 }
        return start
    }

    func textViewDidBeginEditing(_ textView: UITextView) { onStateChange?() }
    func textViewDidEndEditing(_ textView: UITextView) { onStateChange?() }

    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard range.length > 0 else { return UIMenu(children: suggestedActions) }
        var choices: [UIMenuElement] = NoteText.Highlight.allCases.map { color in
            UIAction(
                title: String(localized: color.title), image: UIImage(systemName: "circle.fill")?.withTintColor(color.swatch, renderingMode: .alwaysOriginal)
            ) { [weak self] _ in self?.setHighlight(color) }
        }
        if currentHighlight != nil {
            choices.append(UIAction(title: String(localized: "Remove"), image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
                self?.setHighlight(nil)
            })
        }
        let highlight = UIMenu(title: String(localized: "Highlight"), image: UIImage(systemName: "highlighter"), children: choices)
        return UIMenu(children: [highlight] + suggestedActions)
    }
}

extension NoteTextView: NSTextStorageDelegate {
    nonisolated func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorage.EditActions, range: NSRange, changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated { editedRange = editedRange.map { NSUnionRange($0, range) } ?? range }
    }
}

extension NoteTextView: UIGestureRecognizerDelegate {
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        gesture === checkboxTap ? checkbox(at: gesture.location(in: self)) != nil : super.gestureRecognizerShouldBegin(gesture)
    }

    /// Ticking a box shouldn't also open the keyboard.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gesture === checkboxTap && other is UITapGestureRecognizer
    }
}

extension NoteTextView: NSTextLayoutManagerDelegate {
    nonisolated func textLayoutManager(
        _ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in element: NSTextElement
    ) -> NSTextLayoutFragment {
        if let paragraph = element as? NSTextParagraph, paragraph.attributedString.length > 0,
           paragraph.attributedString.attribute(.noteBlock, at: 0, effectiveRange: nil) as? String == NoteText.Block.quote.rawValue {
            return QuoteFragment(textElement: element, range: element.elementRange)
        }
        return NSTextLayoutFragment(textElement: element, range: element.elementRange)
    }
}

/// A quoted paragraph, with a bar down its leading edge.
private nonisolated final class QuoteFragment: NSTextLayoutFragment {
    private var bar: CGRect {
        let words = textLineFragments.reduce(CGRect.null) { $0.union($1.typographicBounds) }
        return CGRect(x: -layoutFragmentFrame.minX, y: words.minY, width: 3, height: words.height)
    }

    override var renderingSurfaceBounds: CGRect { super.renderingSurfaceBounds.union(bar) }

    override func draw(at point: CGPoint, in context: CGContext) {
        context.saveGState()
        context.setFillColor(UIColor.tertiaryLabel.cgColor)
        context.addPath(CGPath(roundedRect: bar.offsetBy(dx: point.x, dy: point.y), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        context.fillPath()
        context.restoreGState()
        super.draw(at: point, in: context)
    }
}
