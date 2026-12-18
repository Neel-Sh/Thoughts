import Foundation

/// Writes a note as Markdown, for sharing with other apps. `NoteTextReader` reads the same marks back.
nonisolated extension NoteText {
    var markdown: String {
        var lines: [String] = []
        var offset = 0
        for line in text.components(separatedBy: "\n") {
            lines.append(markdown(for: line, at: offset))
            offset += line.utf16.count + 1
        }
        return lines.joined(separator: "\n")
    }

    private func markdown(for line: String, at offset: Int) -> String {
        let marker = ListMarker(line: line)
        let start = offset + (marker?.length ?? 0)
        let end = offset + line.utf16.count
        let words = inline(from: start, to: end)

        if let marker {
            let lead = String(repeating: "  ", count: marker.indent)
            return switch marker.kind {
            case .bullet: lead + "- " + words
            case .number(let number): lead + "\(number). " + words
            case .todo(let isDone): lead + (isDone ? "- [x] " : "- [ ] ") + words
            }
        }
        guard !words.isEmpty else { return "" }
        let block = blocks.first { $0.start <= offset && offset < $0.start + $0.length }?.block ?? .body
        return switch block {
        case .title: "# " + words
        case .heading: "## " + words
        case .subheading: "### " + words
        case .quote: "> " + words
        case .body: words
        }
    }

    /// The words between two positions, with emphasis written around each stretch that has it.
    private func inline(from start: Int, to end: Int) -> String {
        guard end > start else { return "" }
        let units = Array(text.utf16)
        var cuts: Set<Int> = [start, end]
        for run in runs {
            for edge in [run.start, run.start + run.length] where edge > start && edge < end { cuts.insert(edge) }
        }
        let edges = cuts.sorted()
        var result = ""
        for (from, to) in zip(edges, edges.dropFirst()) {
            let piece = String(decoding: units[from..<to], as: UTF16.self)
            let run = runs.first { $0.start <= from && to <= $0.start + $0.length }
            result += Self.wrapped(piece, traits: run?.traits ?? [], isHighlighted: run?.highlight != nil)
        }
        return result
    }

    /// Marks hug the words: Markdown ignores emphasis that starts or ends with a space.
    private static func wrapped(_ piece: String, traits: Traits, isHighlighted: Bool) -> String {
        guard !traits.isEmpty || isHighlighted else { return piece }
        let lead = piece.prefix { $0 == " " }
        let trail = piece.dropFirst(lead.count).reversed().prefix { $0 == " " }
        var core = String(piece.dropFirst(lead.count).dropLast(trail.count))
        guard !core.isEmpty else { return piece }
        if traits.contains(.underline) { core = "<u>" + core + "</u>" }
        if traits.contains(.strikethrough) { core = "~~" + core + "~~" }
        if traits.contains(.italic) { core = "*" + core + "*" }
        if traits.contains(.bold) { core = "**" + core + "**" }
        if isHighlighted { core = "==" + core + "==" }
        return lead + core + String(trail)
    }
}

extension Note {
    /// The whole note as Markdown, title first.
    var markdown: String {
        [title.isEmpty ? "" : "# " + title, richBody.markdown].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
