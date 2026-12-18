import AppKit

/// The page you write on. Handles lists, checkboxes, headings, highlights and undo on top of the system text view.
/// The Mac counterpart of the phone's text view: the same rules, with a pointer and a real keyboard.
final class NoteTextView: NSTextView {
    enum List { case bullet, number, todo }

    /// Called after the words or their look change.
    var onChange: (() -> Void)?
    /// Called when the cursor moves or the look at the cursor changes.
    var onStateChange: (() -> Void)?
    /// Takes the cursor as soon as the page is on screen.
    var focusesWhenShown = false

    private static let pasteboardType = NSPasteboard.PasteboardType("com.neelsharma.thoughts.note-text")
    private let content: NSTextContentStorage
    /// Each page keeps its own history, so undo never reaches into another note.
    private let history = UndoManager()
    private var editedRange: NSRange?
    private var isApplying = false
    private var lastSelection = NSRange(location: 0, length: 0)

    init() {
        content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layout.textContainer = container
        super.init(frame: .zero, textContainer: container)

        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
        isRichText = true
        importsGraphics = false
        allowsUndo = true
        usesFontPanel = false
        usesRuler = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isContinuousSpellCheckingEnabled = true
        allowedWritingToolsResultOptions = .plainText
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        delegate = self
        storage.delegate = self
        layout.delegate = self
        typingAttributes = NoteTextStyle.attributes(block: .body)
        setAccessibilityLabel(String(localized: "Note text"))
    }

    @available(*, unavailable)
    override init(frame: NSRect, textContainer: NSTextContainer?) { fatalError("Made in code only") }

    required init?(coder: NSCoder) { fatalError("Made in code only") }

    private var storage: NSTextStorage { content.textStorage! }

    private var selection: NSRange {
        get { selectedRange() }
        set { setSelectedRange(newValue) }
    }

    override var undoManager: UndoManager? { history }

    // MARK: Content

    var noteText: NoteText { NoteTextStyle.noteText(from: storage) }

    func load(_ note: NoteText) {
        isApplying = true
        storage.setAttributedString(NoteTextStyle.attributed(note))
        isApplying = false
        editedRange = nil
        history.removeAllActions()
        selection = NSRange(location: storage.length, length: 0)
        refreshTypingAttributes()
        invalidateIntrinsicContentSize()
        onStateChange?()
    }

    private func restyleEverything() {
        isApplying = true
        NoteTextStyle.restyle(storage, in: NSRange(location: 0, length: storage.length))
        isApplying = false
        editedRange = nil
        refreshTypingAttributes()
        invalidateIntrinsicContentSize()
    }

    // MARK: Size

    /// The page scrolls, not this view, so it is always as tall as its words.
    func height(forWidth width: CGFloat) -> CGFloat {
        let line = ceil(NoteTextStyle.font(for: .body).boundingRectForFont.height)
        guard width > 0, let layout = textLayoutManager, let container = textContainer else { return line }
        if container.size.width != width { container.size = CGSize(width: width, height: .greatestFiniteMagnitude) }
        layout.ensureLayout(for: layout.documentRange)
        return max(line, ceil(layout.usageBoundsForTextContainer.maxY))
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height(forWidth: bounds.width))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let container = textContainer, container.size.width != newSize.width, newSize.width > 0 {
            container.size = CGSize(width: newSize.width, height: .greatestFiniteMagnitude)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusesWhenShown, let window else { return }
        focusesWhenShown = false
        Task { window.makeFirstResponder(self) }
    }

    // MARK: Paragraphs

    private var string16: NSString { storage.string as NSString }

    private func paragraph(at location: Int) -> NSRange {
        string16.paragraphRange(for: NSRange(location: min(location, string16.length), length: 0))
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

    private func marker(of paragraph: NSRange) -> ListMarker? { ListMarker(line: NoteTextStyle.plain(storage, in: paragraph)) }

    /// The paragraph's length without its line ending.
    private func contentEnd(of paragraph: NSRange) -> Int {
        var end = 0
        string16.getParagraphStart(nil, end: nil, contentsEnd: &end, for: paragraph)
        return end
    }

    private func block(of paragraph: NSRange) -> NoteText.Block {
        NoteTextStyle.block(of: paragraph.length > 0 ? storage.attributes(at: paragraph.location, effectiveRange: nil) : typingAttributes)
    }

    // MARK: State at the cursor

    var isEditing: Bool { window?.firstResponder === self }

    var currentTraits: NoteText.Traits {
        guard selection.length > 0 else { return NoteTextStyle.traits(of: typingAttributes, in: NoteTextStyle.block(of: typingAttributes)) }
        // A style counts as on only when everything selected has it.
        var shared: NoteText.Traits = [.bold, .italic, .underline, .strikethrough]
        for (_, attributes) in styledRuns(in: selection) {
            shared.formIntersection(NoteTextStyle.traits(of: attributes, in: NoteTextStyle.block(of: attributes)))
        }
        return shared
    }

    var currentHighlight: NoteText.Highlight? {
        guard selection.length > 0 else { return NoteTextStyle.highlight(of: typingAttributes) }
        return NoteTextStyle.highlight(of: storage.attributes(at: selection.location, effectiveRange: nil))
    }

    var currentBlock: NoteText.Block { block(of: paragraph(at: selection.location)) }
    var currentMarker: ListMarker? { marker(of: paragraph(at: selection.location)) }
    var hasSelection: Bool { selection.length > 0 }

    /// Runs of text in a range, leaving out bullets, checkboxes and line endings.
    private func styledRuns(in range: NSRange) -> [(NSRange, [NSAttributedString.Key: Any])] {
        var runs: [(NSRange, [NSAttributedString.Key: Any])] = []
        for paragraph in paragraphs(in: range) {
            let start = paragraph.location + (marker(of: paragraph)?.length ?? 0)
            let words = NSIntersectionRange(range, NSRange(location: start, length: max(0, contentEnd(of: paragraph) - start)))
            guard words.length > 0 else { continue }
            storage.enumerateAttributes(in: words) { attributes, found, _ in runs.append((found, attributes)) }
        }
        return runs
    }

    /// New words look like the ones before them, except at the start of a line, where they follow that line.
    private func refreshTypingAttributes() {
        let caret = selection.location
        let paragraph = paragraph(at: caret)
        let marker = marker(of: paragraph)
        let start = paragraph.location + (marker?.length ?? 0)
        var source: [NSAttributedString.Key: Any] = [:]
        if caret > start {
            source = storage.attributes(at: caret - 1, effectiveRange: nil)
        } else if start < contentEnd(of: paragraph) {
            source = storage.attributes(at: start, effectiveRange: nil)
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
        let before = NSAttributedString(attributedString: storage)
        let oldSelection = selection
        isApplying = true
        storage.beginEditing()
        let newSelection = change()
        storage.endEditing()
        isApplying = false
        restyleEdited(including: newSelection)
        select(newSelection)
        registerUndo(to: before, selection: oldSelection)
        finishChange()
    }

    private func registerUndo(to text: NSAttributedString, selection oldSelection: NSRange) {
        history.registerUndo(withTarget: self) { view in
            let current = NSAttributedString(attributedString: view.storage)
            let currentSelection = view.selection
            view.isApplying = true
            view.storage.setAttributedString(text)
            view.isApplying = false
            view.editedRange = nil
            view.select(oldSelection)
            view.registerUndo(to: current, selection: currentSelection)
            view.finishChange()
        }
    }

    private func select(_ range: NSRange) {
        let length = storage.length
        let location = min(range.location, length)
        lastSelection = NSRange(location: location, length: min(range.length, length - location))
        selection = lastSelection
        refreshTypingAttributes()
    }

    private func restyleEdited(including selection: NSRange? = nil) {
        var range = editedRange ?? selection ?? self.selection
        if let selection { range = NSUnionRange(range, selection) }
        isApplying = true
        NoteTextStyle.restyle(storage, in: range)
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
        while location < string16.length {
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
                        storage.replaceCharacters(in: digits, with: String(expected))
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
        guard selection.length > 0 else {
            let paragraph = paragraph(at: selection.location)
            typingAttributes = updated(typingAttributes, marker: marker(of: paragraph), isFirst: paragraph.location == 0)
            onStateChange?()
            return
        }
        let kept = selection
        let runs = styledRuns(in: kept)
        guard !runs.isEmpty else { return }
        perform {
            for (range, attributes) in runs {
                let paragraph = paragraph(at: range.location)
                storage.setAttributes(updated(attributes, marker: marker(of: paragraph), isFirst: paragraph.location == 0), range: range)
            }
            return kept
        }
    }

    // MARK: Paragraph styles

    func setBlock(_ block: NoteText.Block) {
        let start = paragraph(at: selection.location)
        if start.length == 0 {
            typingAttributes = NoteTextStyle.attributes(block: block, isFirst: start.location == 0)
            onStateChange?()
            return
        }
        var kept = selection
        perform {
            for paragraph in paragraphs(in: kept).reversed() where paragraph.length > 0 {
                var paragraph = paragraph
                if block != .body, let marker = marker(of: paragraph) {
                    removeMarker(marker, from: &paragraph, selection: &kept)
                }
                guard paragraph.length > 0 else { continue }
                // Read styles as they are now, since a heading's own bold shouldn't stay behind.
                var runs: [(NSRange, NoteText.Traits, NoteText.Highlight?)] = []
                storage.enumerateAttributes(in: paragraph) { attributes, range, _ in
                    runs.append((range, NoteTextStyle.traits(of: attributes, in: NoteTextStyle.block(of: attributes)), NoteTextStyle.highlight(of: attributes)))
                }
                for (range, traits, highlight) in runs where storage.attribute(.attachment, at: range.location, effectiveRange: nil) == nil {
                    storage.setAttributes(NoteTextStyle.attributes(block: block, traits: traits, highlight: highlight), range: range)
                }
            }
            return kept
        }
    }

    private func removeMarker(_ marker: ListMarker, from paragraph: inout NSRange, selection: inout NSRange) {
        storage.deleteCharacters(in: NSRange(location: paragraph.location, length: marker.length))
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
        var kept = selection
        let lines = paragraphs(in: kept)
        // Blank lines inside a selection stay blank.
        let targets = lines.count == 1 ? lines : lines.filter { contentEnd(of: $0) > $0.location }
        let isAlreadyOn = targets.allSatisfy { marker(of: $0)?.kind.isSameList(as: kind) == true }
        perform {
            for target in targets.reversed() {
                var paragraph = target
                let old = marker(of: paragraph)
                if let old { removeMarker(old, from: &paragraph, selection: &kept) }
                if !isAlreadyOn { insert(ListMarker(indent: old?.indent ?? 0, kind: kind), at: paragraph.location, selection: &kept) }
            }
            let end = NSMaxRange(kept)
            let newEnd = renumber(keeping: end)
            if kept.length == 0 { kept.location = newEnd } else { kept.length += newEnd - end }
            return kept
        }
    }

    private func insert(_ marker: ListMarker, at location: Int, selection: inout NSRange) {
        storage.insert(NSAttributedString(string: marker.text, attributes: NoteTextStyle.attributes(block: .body)), at: location)
        adjust(&selection, at: location, removed: 0, added: marker.length)
    }

    var canIndent: Bool { currentMarker.map { $0.indent < ListMarker.deepest } ?? false }
    var canOutdent: Bool { currentMarker.map { $0.indent > 0 } ?? false }

    func indent(by step: Int) {
        var kept = selection
        let targets = paragraphs(in: kept).filter {
            guard let marker = marker(of: $0) else { return false }
            return (0...ListMarker.deepest).contains(marker.indent + step)
        }
        guard !targets.isEmpty else { return }
        perform {
            for paragraph in targets.reversed() {
                if step > 0 {
                    storage.insert(NSAttributedString(string: "\t", attributes: NoteTextStyle.attributes(block: .body)), at: paragraph.location)
                } else {
                    storage.deleteCharacters(in: NSRange(location: paragraph.location, length: 1))
                }
                if let moved = marker(of: self.paragraph(at: paragraph.location)), case .number(let number) = moved.kind, step > 0, number != 1 {
                    // A deeper list starts counting again.
                    storage.replaceCharacters(in: NSRange(location: paragraph.location + moved.indent, length: String(number).utf16.count), with: "1")
                    adjust(&kept, at: paragraph.location, removed: String(number).utf16.count, added: 1)
                }
                adjust(&kept, at: paragraph.location, removed: step > 0 ? 0 : 1, added: step > 0 ? 1 : 0)
            }
            let end = NSMaxRange(kept)
            let newEnd = renumber(keeping: end)
            if kept.length == 0 { kept.location = newEnd } else { kept.length += newEnd - end }
            return kept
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
        let changesLines = text.contains("\n") || string16.substring(with: range).contains("\n")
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
            storage.replaceCharacters(in: range, with: text)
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
                storage.replaceCharacters(in: range, with: NSAttributedString(string: "\n", attributes: NoteTextStyle.attributes(block: block)))
                let next = NSRange(location: range.location + 1, length: end ? 1 : 0)
                if end { storage.setAttributes(NoteTextStyle.attributes(block: .body), range: next) }
                return NSRange(location: next.location, length: 0)
            }
            if !end {
                typingAttributes = NoteTextStyle.attributes(block: .body)
                onStateChange?()
            }
            return true
        }
        return false
    }

    /// Turns "- ", "1. ", "[] ", "# " and "> " at the start of a line into real formatting.
    private func startList(at location: Int, paragraph: NSRange) -> Bool {
        let typed = string16.substring(with: NSRange(location: paragraph.location, length: location - paragraph.location))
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
                storage.deleteCharacters(in: shortcut)
                let rest = self.paragraph(at: shortcut.location)
                if rest.length > 0 { storage.addAttribute(.noteBlock, value: block.rawValue, range: rest) }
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
            storage.replaceCharacters(in: shortcut, with: NSAttributedString(string: marker.text, attributes: NoteTextStyle.attributes(block: .body)))
            return NSRange(location: renumber(keeping: shortcut.location + marker.length), length: 0)
        }
        return true
    }

    private func clearMarker(_ marker: ListMarker, in paragraph: NSRange) {
        var paragraph = paragraph, kept = selection
        perform {
            removeMarker(marker, from: &paragraph, selection: &kept)
            return NSRange(location: renumber(keeping: kept.location), length: 0)
        }
    }

    override func deleteBackward(_ sender: Any?) {
        let caret = selection
        if caret.length == 0, !hasMarkedText() {
            let paragraph = paragraph(at: caret.location)
            if let marker = marker(of: paragraph), caret.location <= paragraph.location + marker.length {
                if marker.indent > 0 { indent(by: -1) } else { clearMarker(marker, in: paragraph) }
                return
            }
            if caret.location == paragraph.location, paragraph.length > 0, block(of: paragraph) != .body {
                setBlock(.body)
                return
            }
        }
        super.deleteBackward(sender)
    }

    /// Tab moves a list line in, and Shift-Tab moves it back out.
    override func insertTab(_ sender: Any?) {
        if currentMarker != nil { indent(by: 1) } else { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if currentMarker != nil { indent(by: -1) } else { super.insertBacktab(sender) }
    }

    // MARK: Checkboxes

    private func rect(for range: NSRange) -> CGRect? {
        guard let layout = textLayoutManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        var result: CGRect?
        layout.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            result = result?.union(frame) ?? frame
            return true
        }
        return result?.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    private func checkbox(at point: CGPoint) -> (paragraph: NSRange, marker: ListMarker)? {
        guard storage.length > 0 else { return nil }
        let paragraph = paragraph(at: characterIndexForInsertion(at: point))
        guard let marker = marker(of: paragraph), case .todo = marker.kind,
              let box = rect(for: NSRange(location: paragraph.location + marker.indent, length: 1)) else { return nil }
        return box.insetBy(dx: -6, dy: -4).contains(point) ? (paragraph, marker) : nil
    }

    /// Ticking a box doesn't move the cursor or start a selection.
    override func mouseDown(with event: NSEvent) {
        guard let (paragraph, marker) = checkbox(at: convert(event.locationInWindow, from: nil)), case .todo(let isDone) = marker.kind else {
            return super.mouseDown(with: event)
        }
        let kept = selection
        perform {
            storage.replaceCharacters(
                in: NSRange(location: paragraph.location + marker.indent, length: 1),
                with: NSAttributedString(string: isDone ? ListMarker.openBox : ListMarker.doneBox, attributes: NoteTextStyle.attributes(block: .body))
            )
            return kept
        }
    }

    // MARK: Copy and paste

    override func copy(_ sender: Any?) {
        guard selection.length > 0 else { return }
        let note = NoteTextStyle.noteText(from: storage.attributedSubstring(from: selection))
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(note.text, forType: .string)
        if let data = try? JSONEncoder().encode(note) { board.setData(data, forType: Self.pasteboardType) }
    }

    override func cut(_ sender: Any?) {
        guard selection.length > 0 else { return }
        copy(sender)
        replace(selection, with: NSAttributedString())
    }

    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        let note: NoteText
        if let data = board.data(forType: Self.pasteboardType), let own = try? JSONDecoder().decode(NoteText.self, from: data) {
            note = own
        } else if let data = board.data(forType: .rtf),
                  let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
                  !rich.containsAttachments(in: NSRange(location: 0, length: rich.length)) {
            note = NoteTextStyle.noteText(from: rich)
        } else if let plain = board.string(forType: .string) {
            note = NoteTextReader.read(plain)
        } else {
            return
        }
        guard !note.text.isEmpty else { return }
        replace(selection, with: NoteTextStyle.attributed(note))
    }

    override func pasteAsPlainText(_ sender: Any?) {
        guard let plain = NSPasteboard.general.string(forType: .string), !plain.isEmpty else { return }
        replace(selection, with: NSAttributedString(string: plain, attributes: typingAttributes))
    }

    // MARK: Menus

    /// Highlighting sits at the top of the right-click menu when words are selected.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard let menu, selection.length > 0 else { return menu }
        let choices = NSMenu()
        for color in NoteText.Highlight.allCases {
            let item = NSMenuItem(title: String(localized: color.title), action: #selector(pickHighlight), keyEquivalent: "")
            item.representedObject = color.rawValue
            item.target = self
            item.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [color.swatch]))
            choices.addItem(item)
        }
        if currentHighlight != nil {
            choices.addItem(.separator())
            let remove = NSMenuItem(title: String(localized: "Remove highlight"), action: #selector(pickHighlight), keyEquivalent: "")
            remove.target = self
            choices.addItem(remove)
        }
        let highlight = NSMenuItem(title: String(localized: "Highlight"), action: nil, keyEquivalent: "")
        highlight.image = NSImage(systemSymbolName: "highlighter", accessibilityDescription: nil)
        highlight.submenu = choices
        menu.insertItem(highlight, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }

    @objc private func pickHighlight(_ sender: NSMenuItem) {
        setHighlight((sender.representedObject as? String).flatMap(NoteText.Highlight.init))
    }

    // MARK: Focus

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        // The window hasn't finished changing its mind yet.
        Task { [weak self] in self?.onStateChange?() }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        Task { [weak self] in self?.onStateChange?() }
        return result
    }
}

// MARK: - Delegates

extension NoteTextView: NSTextViewDelegate {
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        // No replacement means only the look is changing.
        guard let text, !hasMarkedText(), !history.isUndoing, !history.isRedoing else { return true }
        return !handle(text, in: range)
    }

    func textDidChange(_ notification: Notification) {
        guard !isApplying, !hasMarkedText(), !isWritingToolsActive else { return }
        restyleEdited()
        refreshTypingAttributes()
        finishChange()
    }

    func textViewWritingToolsDidEnd(_ textView: NSTextView) {
        restyleEverything()
        finishChange()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !isApplying, !hasMarkedText() else { return }
        if selection.length == 0, let kept = caretOutsideMarker(), kept != selection.location {
            lastSelection = NSRange(location: kept, length: 0)
            selection = lastSelection
            return
        }
        // Typing also moves the cursor; the style picked for the next words has to survive until then.
        if selection != lastSelection, editedRange == nil { refreshTypingAttributes() }
        lastSelection = selection
        onStateChange?()
    }

    /// The cursor never sits inside a bullet. Moving back from the first word goes to the line above.
    private func caretOutsideMarker() -> Int? {
        let caret = selection.location
        let paragraph = paragraph(at: caret)
        guard let marker = marker(of: paragraph), caret < paragraph.location + marker.length else { return nil }
        let start = paragraph.location + marker.length
        if lastSelection == NSRange(location: start, length: 0), caret == start - 1, paragraph.location > 0 { return paragraph.location - 1 }
        return start
    }
}

extension NoteTextView: NSTextStorageDelegate {
    nonisolated func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated { editedRange = editedRange.map { NSUnionRange($0, range) } ?? range }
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
        context.setFillColor(NSColor.tertiaryLabelColor.cgColor)
        context.addPath(CGPath(roundedRect: bar.offsetBy(dx: point.x, dy: point.y), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        context.fillPath()
        context.restoreGState()
        super.draw(at: point, in: context)
    }
}
