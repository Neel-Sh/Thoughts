import Foundation

/// Finds the structure in plain text: lists, checkboxes, headings and Markdown emphasis.
/// Used for words that arrived without formatting, such as scans, voice notes and older notes.
nonisolated enum NoteTextReader {
    static func read(_ plain: String, joinsWrappedLines: Bool = false) -> NoteText {
        var lines = plain
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}"))
        if joinsWrappedLines { lines = joinWrapped(lines) }

        var result = NoteText()
        for (index, line) in lines.enumerated() {
            if index > 0 { result.append(NoteText(text: "\n")) }
            result.append(read(line: line))
        }
        return result
    }

    // MARK: Lines

    private static func read(line: String) -> NoteText {
        let spaces = line.prefix { $0 == " " || $0 == "\t" }
        let depth = spaces.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
        let words = String(line.dropFirst(spaces.count))

        if let (kind, rest) = listItem(words) {
            var item = NoteText(text: ListMarker(indent: min(depth, ListMarker.deepest), kind: kind).text)
            item.append(emphasis(in: rest))
            return item
        }
        if let match = words.wholeMatch(of: /(#{1,6})\s+(.+?)\s*#*/) {
            let block: NoteText.Block = switch match.1.count {
            case 1: .title
            case 2: .heading
            default: .subheading
            }
            return styled(emphasis(in: String(match.2)), as: block)
        }
        if let match = words.wholeMatch(of: />\s?(.+)/) { return styled(emphasis(in: String(match.1)), as: .quote) }
        return emphasis(in: line)
    }

    private static func styled(_ text: NoteText, as block: NoteText.Block) -> NoteText {
        var text = text
        text.blocks = [.init(start: 0, length: text.text.utf16.count, block: block)]
        // Headings are already bold.
        if block.isHeading { text.runs = text.runs.map { var run = $0; run.traits.remove(.bold); return run } }
        return text
    }

    private static func listItem(_ words: String) -> (ListMarker.Kind, String)? {
        if let match = words.wholeMatch(of: /(?:[-*•]\s*)?(?:\[([ xX]?)\]|([☐☑☒]))\s*(.*)/) {
            let isDone = match.1.map { $0.lowercased() == "x" } ?? (match.2 != "☐")
            return (.todo(isDone: isDone), String(match.3))
        }
        if let match = words.wholeMatch(of: /(?:[-*+]\s+|[•‣◦▪●]\s*)(.+)/) { return (.bullet, String(match.1)) }
        if let match = words.wholeMatch(of: /([1-9]\d{0,2})[.)]\s+(.+)/), let number = Int(match.1) { return (.number(number), String(match.2)) }
        return nil
    }

    /// Scanned pages break lines where the paper ended. A line that carries on in lowercase belongs to the one before.
    private static func joinWrapped(_ lines: [String]) -> [String] {
        var joined: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let last = joined.last, last.count >= 20, let end = last.last, end.isLetter || end == ",",
               let first = trimmed.first, first.isLowercase, listItem(trimmed) == nil {
                joined[joined.count - 1] = last + " " + trimmed
            } else {
                joined.append(line.replacing(/\s+$/, with: ""))
            }
        }
        return joined
    }

    // MARK: Emphasis

    private static let traitsKey = NSAttributedString.Key("traits")
    private static let highlightKey = NSAttributedString.Key("highlight")

    /// Longest markers first, so `**` isn't read as two `*`.
    private static let patterns: [(NSRegularExpression, NoteText.Traits)] = [
        (#"\*\*(?=\S)([^\n]+?)(?<=\S)\*\*"#, .bold),
        (#"(?<!\w)__(?=\S)([^\n]+?)(?<=\S)__(?!\w)"#, .bold),
        (#"~~(?=\S)([^\n]+?)(?<=\S)~~"#, .strikethrough),
        (#"(?<!=)==(?=[^\s=])([^\n=]+?)(?<=\S)==(?!=)"#, []),
        (#"(?<![\w*])\*(?=[^\s*])([^*\n]+?)(?<=\S)\*(?![\w*])"#, .italic),
        (#"(?<![\w_])_(?=[^\s_])([^_\n]+?)(?<=\S)_(?![\w_])"#, .italic),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    private static func emphasis(in line: String) -> NoteText {
        guard line.contains(where: { "*_~=".contains($0) }) else { return NoteText(text: line) }
        let working = NSMutableAttributedString(string: line)
        for (pattern, trait) in patterns {
            let matches = pattern.matches(in: working.string, range: NSRange(location: 0, length: working.length))
            for match in matches.reversed() {
                let inner = match.range(at: 1)
                if trait.isEmpty {
                    working.addAttribute(highlightKey, value: NoteText.Highlight.yellow.rawValue, range: inner)
                } else {
                    working.enumerateAttribute(traitsKey, in: inner) { value, range, _ in
                        working.addAttribute(traitsKey, value: (value as? Int ?? 0) | trait.rawValue, range: range)
                    }
                }
                working.deleteCharacters(in: NSRange(location: NSMaxRange(inner), length: NSMaxRange(match.range) - NSMaxRange(inner)))
                working.deleteCharacters(in: NSRange(location: match.range.location, length: inner.location - match.range.location))
            }
        }
        var result = NoteText(text: working.string)
        working.enumerateAttributes(in: NSRange(location: 0, length: working.length)) { attributes, range, _ in
            let traits = NoteText.Traits(rawValue: attributes[traitsKey] as? Int ?? 0)
            let highlight = (attributes[highlightKey] as? String).flatMap(NoteText.Highlight.init)
            guard !traits.isEmpty || highlight != nil else { return }
            result.runs.append(.init(start: range.location, length: range.length, traits: traits, highlight: highlight))
        }
        return result
    }
}
