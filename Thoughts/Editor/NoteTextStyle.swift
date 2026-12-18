import UIKit

nonisolated extension NSAttributedString.Key {
    static let noteBlock = NSAttributedString.Key("ThoughtsBlock")
    static let noteHighlight = NSAttributedString.Key("ThoughtsHighlight")
}

/// A checkbox drawn in the text. It takes the place of one character, so positions match the plain words.
final class CheckboxAttachment: NSTextAttachment {
    let isDone: Bool
    let pointSize: CGFloat

    init(isDone: Bool, font: UIFont) {
        self.isDone = isDone
        pointSize = font.pointSize
        super.init(data: nil, ofType: nil)
        let symbol = UIImage(
            systemName: isDone ? "checkmark.circle.fill" : "circle",
            withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .medium)
        )?.withTintColor(isDone ? .label : .secondaryLabel, renderingMode: .alwaysOriginal)
        image = symbol
        if let size = symbol?.size { bounds = CGRect(x: 0, y: (font.capHeight - size.height) / 2, width: size.width, height: size.height) }
        accessibilityLabel = isDone ? String(localized: "Done") : String(localized: "To do")
    }

    required init?(coder: NSCoder) { fatalError("Checkboxes are never archived") }
}

/// Turns a note's formatting into fonts, colors and spacing, and back.
enum NoteTextStyle {
    // MARK: Attributes

    static func font(for block: NoteText.Block, traits: NoteText.Traits = []) -> UIFont {
        let base: UIFont = switch block {
        case .title: scaled(24, .bold, .title2)
        case .heading: scaled(20, .semibold, .title3)
        case .subheading: .preferredFont(forTextStyle: .headline)
        case .body, .quote: .preferredFont(forTextStyle: .body)
        }
        var symbolic = base.fontDescriptor.symbolicTraits
        if traits.contains(.bold), !block.isHeading { symbolic.insert(.traitBold) }
        if traits.contains(.italic) { symbolic.insert(.traitItalic) }
        guard symbolic != base.fontDescriptor.symbolicTraits, let descriptor = base.fontDescriptor.withSymbolicTraits(symbolic) else { return base }
        return UIFont(descriptor: descriptor, size: 0)
    }

    private static func scaled(_ size: CGFloat, _ weight: UIFont.Weight, _ style: UIFont.TextStyle) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
    }

    static func attributes(
        block: NoteText.Block, traits: NoteText.Traits = [], highlight: NoteText.Highlight? = nil,
        marker: ListMarker? = nil, isFirst: Bool = false
    ) -> [NSAttributedString.Key: Any] {
        var isDone = false
        if case .todo(true) = marker?.kind { isDone = true }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(for: block, traits: traits),
            .foregroundColor: isDone || block == .quote ? UIColor.secondaryLabel : UIColor.label,
            .paragraphStyle: paragraphStyle(for: block, marker: marker, isFirst: isFirst),
            .noteBlock: block.rawValue,
        ]
        if traits.contains(.underline) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if traits.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let highlight {
            attributes[.noteHighlight] = highlight.rawValue
            attributes[.backgroundColor] = highlight.color
        }
        return attributes
    }

    private static func paragraphStyle(for block: NoteText.Block, marker: ListMarker?, isFirst: Bool) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = block.isHeading ? 2 : 4
        style.paragraphSpacing = marker == nil ? 8 : 5
        if block.isHeading, !isFirst { style.paragraphSpacingBefore = block == .subheading ? 6 : 12 }
        if block == .quote {
            style.firstLineHeadIndent = 18
            style.headIndent = 18
        }
        if let marker {
            style.tabStops = []
            style.defaultTabInterval = column
            style.headIndent = CGFloat(marker.indent) * column + markerWidth(marker)
        }
        return style
    }

    /// Room for a bullet or checkbox, so every kind of list lines up.
    private static var column: CGFloat { UIFontMetrics(forTextStyle: .body).scaledValue(for: 28) }

    private static func naturalWidth(_ marker: ListMarker) -> CGFloat {
        let font = font(for: .body)
        let space = (" " as NSString).size(withAttributes: [.font: font]).width
        if case .todo(let isDone) = marker.kind { return CheckboxAttachment(isDone: isDone, font: font).bounds.width + space }
        let symbolFont = marker.kind == .bullet ? bulletFont : font
        return (marker.symbol as NSString).size(withAttributes: [.font: symbolFont]).width + space
    }

    private static func markerWidth(_ marker: ListMarker) -> CGFloat { max(column, naturalWidth(marker)) }

    // MARK: Reading what's on screen

    /// The plain words, with drawn checkboxes turned back into characters. Same length as the text on screen.
    static func plain(_ text: NSAttributedString, in range: NSRange? = nil) -> String {
        let range = range ?? NSRange(location: 0, length: text.length)
        let result = NSMutableString(string: (text.string as NSString).substring(with: range))
        text.enumerateAttribute(.attachment, in: range) { value, found, _ in
            guard let box = value as? CheckboxAttachment, found.length == 1 else { return }
            result.replaceCharacters(
                in: NSRange(location: found.location - range.location, length: 1), with: box.isDone ? ListMarker.doneBox : ListMarker.openBox
            )
        }
        return result as String
    }

    static func block(of attributes: [NSAttributedString.Key: Any]) -> NoteText.Block {
        (attributes[.noteBlock] as? String).flatMap(NoteText.Block.init) ?? .body
    }

    static func traits(of attributes: [NSAttributedString.Key: Any], in block: NoteText.Block) -> NoteText.Traits {
        var traits: NoteText.Traits = []
        let symbolic = (attributes[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
        if symbolic.contains(.traitBold), !block.isHeading { traits.insert(.bold) }
        if symbolic.contains(.traitItalic) { traits.insert(.italic) }
        if (attributes[.underlineStyle] as? Int ?? 0) != 0 { traits.insert(.underline) }
        if (attributes[.strikethroughStyle] as? Int ?? 0) != 0 { traits.insert(.strikethrough) }
        return traits
    }

    static func highlight(of attributes: [NSAttributedString.Key: Any]) -> NoteText.Highlight? {
        (attributes[.noteHighlight] as? String).flatMap(NoteText.Highlight.init)
    }

    static func noteText(from text: NSAttributedString) -> NoteText {
        var result = NoteText(text: plain(text))
        let whole = NSRange(location: 0, length: text.length)
        // Bullets and numbers have their own look, which isn't the writer's formatting.
        var markers = IndexSet()
        (result.text as NSString).enumerateSubstrings(in: whole, options: .byParagraphs) { line, range, _, _ in
            guard let line, let marker = ListMarker(line: line) else { return }
            markers.insert(integersIn: range.location..<(range.location + marker.length))
        }
        text.enumerateAttributes(in: whole) { attributes, range, _ in
            let block = block(of: attributes)
            if block != .body {
                if let last = result.blocks.last, last.block == block, last.start + last.length == range.location {
                    result.blocks[result.blocks.count - 1].length += range.length
                } else {
                    result.blocks.append(.init(start: range.location, length: range.length, block: block))
                }
            }
            let traits = traits(of: attributes, in: block), highlight = highlight(of: attributes)
            guard !traits.isEmpty || highlight != nil, !markers.contains(range.location) else { return }
            if let last = result.runs.last, last.traits == traits, last.highlight == highlight, last.start + last.length == range.location {
                result.runs[result.runs.count - 1].length += range.length
            } else {
                result.runs.append(.init(start: range.location, length: range.length, traits: traits, highlight: highlight))
            }
        }
        return result
    }

    // MARK: Drawing

    static func attributed(_ note: NoteText) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(string: note.text)
        let whole = NSRange(location: 0, length: result.length)
        for run in note.blocks {
            let range = NSIntersectionRange(whole, NSRange(location: run.start, length: run.length))
            result.addAttribute(.noteBlock, value: run.block.rawValue, range: range)
        }
        for run in note.runs {
            let range = NSIntersectionRange(whole, NSRange(location: run.start, length: run.length))
            result.addAttributes(attributes(block: .body, traits: run.traits, highlight: run.highlight).filter { $0.key != .noteBlock }, range: range)
        }
        restyle(result, in: whole)
        return result
    }

    /// Redraws whole paragraphs from their meaning. Never changes the length of the text.
    static func restyle(_ text: NSMutableAttributedString, in range: NSRange) {
        let string = text.string as NSString
        guard string.length > 0 else { return }
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: string.length))
        let target = string.paragraphRange(for: range.location >= string.length ? NSRange(location: string.length, length: 0) : clamped)
        var paragraphs: [NSRange] = []
        string.enumerateSubstrings(in: target, options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in paragraphs.append(enclosing) }
        text.beginEditing()
        for paragraph in paragraphs where paragraph.length > 0 { restyle(text, paragraph: paragraph) }
        text.endEditing()
    }

    private static func restyle(_ text: NSMutableAttributedString, paragraph: NSRange) {
        let marker = ListMarker(line: plain(text, in: paragraph))
        let original = block(of: text.attributes(at: paragraph.location, effectiveRange: nil))
        let block = marker == nil ? original : .body
        let isFirst = paragraph.location == 0
        let markerEnd = paragraph.location + (marker?.length ?? 0)

        var runs: [(NSRange, [NSAttributedString.Key: Any], [NSAttributedString.Key: Any])] = []
        text.enumerateAttributes(in: NSRange(location: markerEnd, length: NSMaxRange(paragraph) - markerEnd)) { old, range, _ in
            let new = attributes(block: block, traits: traits(of: old, in: Self.block(of: old)), highlight: highlight(of: old), marker: marker, isFirst: isFirst)
            runs.append((range, old, new))
        }
        // Leaving untouched text alone matters: rewriting it on every key press confuses autocorrect.
        for (range, old, new) in runs where !(old as NSDictionary).isEqual(to: new) { text.setAttributes(new, range: range) }

        guard let marker else { return }
        var look = attributes(block: .body, marker: marker, isFirst: isFirst)
        let font = font(for: .body)
        switch marker.kind {
        case .bullet: look[.font] = bulletFont
        case .number: look[.foregroundColor] = UIColor.secondaryLabel
        case .todo: break
        }
        set(look, on: text, range: NSRange(location: paragraph.location, length: marker.length - 1), keeping: [.attachment])
        // Stretches the space after the marker so the words start in the same column.
        var space = look
        space[.font] = font
        let extra = markerWidth(marker) - naturalWidth(marker)
        if extra > 0 { space[.kern] = extra }
        set(space, on: text, range: NSRange(location: markerEnd - 1, length: 1))

        guard case .todo(let isDone) = marker.kind else { return }
        let box = NSRange(location: paragraph.location + marker.indent, length: 1)
        if (text.string as NSString).character(at: box.location) != 0xFFFC { text.replaceCharacters(in: box, with: "\u{FFFC}") }
        let current = text.attribute(.attachment, at: box.location, effectiveRange: nil) as? CheckboxAttachment
        if current?.isDone != isDone || current?.pointSize != font.pointSize {
            text.addAttribute(.attachment, value: CheckboxAttachment(isDone: isDone, font: font), range: box)
        }
    }

    private static func set(
        _ attributes: [NSAttributedString.Key: Any], on text: NSMutableAttributedString, range: NSRange, keeping kept: Set<NSAttributedString.Key> = []
    ) {
        guard range.length > 0 else { return }
        var changes: [(NSRange, [NSAttributedString.Key: Any])] = []
        text.enumerateAttributes(in: range) { old, found, _ in
            var new = attributes
            for key in kept { new[key] = old[key] }
            if !(old as NSDictionary).isEqual(to: new) { changes.append((found, new)) }
        }
        for (found, new) in changes { text.setAttributes(new, range: found) }
    }

    private static var bulletFont: UIFont { UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17, weight: .black)) }
}

extension NoteText.Highlight {
    /// Strong enough to see, light enough to read through, in light and dark.
    var color: UIColor { Self.colors[self]! }

    /// Made once, so the same highlight always compares as equal.
    private static let colors: [NoteText.Highlight: UIColor] = Dictionary(uniqueKeysWithValues: allCases.map { highlight in
        let base = highlight.swatch
        return (highlight, UIColor { base.resolvedColor(with: $0).withAlphaComponent($0.userInterfaceStyle == .dark ? 0.42 : 0.34) })
    })

    var swatch: UIColor {
        switch self {
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .blue: .systemCyan
        case .pink: .systemPink
        case .purple: .systemPurple
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .yellow: "Yellow"
        case .green: "Green"
        case .blue: "Blue"
        case .pink: "Pink"
        case .purple: "Purple"
        }
    }
}
