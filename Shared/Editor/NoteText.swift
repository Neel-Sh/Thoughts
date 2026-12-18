import Foundation

/// A note's words plus how they look. The words stay readable on their own ("• milk", "☐ call Sam"),
/// so search, the assistant and sharing can use them without knowing about formatting.
/// Positions count UTF-16 units, the same way text views do.
nonisolated struct NoteText: Codable, Equatable, Sendable {
    enum Block: String, Codable, CaseIterable, Sendable {
        case title, heading, subheading, body, quote

        var isHeading: Bool { self == .title || self == .heading || self == .subheading }
    }

    struct Traits: OptionSet, Codable, Hashable, Sendable {
        var rawValue: Int
        static let bold = Traits(rawValue: 1)
        static let italic = Traits(rawValue: 2)
        static let underline = Traits(rawValue: 4)
        static let strikethrough = Traits(rawValue: 8)
    }

    enum Highlight: String, Codable, CaseIterable, Sendable {
        case yellow, green, blue, pink, purple
    }

    struct Run: Codable, Equatable, Sendable {
        var start: Int
        var length: Int
        var traits: Traits = []
        var highlight: Highlight?
    }

    struct BlockRun: Codable, Equatable, Sendable {
        var start: Int
        var length: Int
        var block: Block
    }

    var text = ""
    /// Only the stretches that differ from plain text.
    var runs: [Run] = []
    /// Only the paragraphs that aren't body text.
    var blocks: [BlockRun] = []

    mutating func append(_ other: NoteText) {
        let offset = text.utf16.count
        text += other.text
        runs += other.runs.map { var run = $0; run.start += offset; return run }
        blocks += other.blocks.map { var run = $0; run.start += offset; return run }
    }

    /// Lines with words in them, without bullets or checkboxes, for titles and previews.
    var plainLines: [String] {
        text.split(whereSeparator: \.isNewline)
            .map { line in ListMarker(line: String(line)).map { String(line.dropFirst($0.text.count)) } ?? String(line) }
            .filter { !$0.allSatisfy(\.isWhitespace) }
    }

    /// Without the empty space around it, keeping formatting in place.
    var trimmed: NoteText {
        let units = Array(text.utf16)
        func isSpace(_ unit: UInt16) -> Bool { unit == 0x20 || unit == 0x0A || unit == 0x0D }
        guard let first = units.firstIndex(where: { !isSpace($0) }), let last = units.lastIndex(where: { !isSpace($0) }) else { return NoteText() }
        let kept = first..<(last + 1)
        func clip(_ start: Int, _ length: Int) -> (Int, Int)? {
            let range = (start..<(start + length)).clamped(to: kept)
            return range.isEmpty ? nil : (range.lowerBound - first, range.count)
        }
        return NoteText(
            text: String(decoding: units[kept], as: UTF16.self),
            runs: runs.compactMap { run in
                clip(run.start, run.length).map { Run(start: $0.0, length: $0.1, traits: run.traits, highlight: run.highlight) }
            },
            blocks: blocks.compactMap { run in
                clip(run.start, run.length).map { BlockRun(start: $0.0, length: $0.1, block: run.block) }
            }
        )
    }
}

/// The start of a list line: tabs for depth, then a bullet, number or checkbox, then a space.
nonisolated struct ListMarker: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case bullet, number(Int), todo(isDone: Bool)

        func isSameList(as other: Kind) -> Bool {
            switch (self, other) {
            case (.bullet, .bullet), (.number, .number), (.todo, .todo): true
            default: false
            }
        }
    }

    static let openBox = "☐"
    static let doneBox = "☑"
    static let deepest = 4

    var indent: Int
    var kind: Kind

    var text: String {
        String(repeating: "\t", count: indent) + symbol + " "
    }

    var symbol: String {
        switch kind {
        case .bullet: "•"
        case .number(let number): "\(number)."
        case .todo(let isDone): isDone ? Self.doneBox : Self.openBox
        }
    }

    /// Length in UTF-16 units.
    var length: Int { text.utf16.count }

    init(indent: Int = 0, kind: Kind) {
        self.indent = indent
        self.kind = kind
    }

    /// Reads the marker at the start of a line, if it has one.
    init?(line: String) {
        var rest = line[...]
        let tabs = rest.prefix { $0 == "\t" }
        rest = rest.dropFirst(tabs.count)
        guard let first = rest.first else { return nil }
        let kind: Kind
        switch first {
        case "•": (kind, rest) = (.bullet, rest.dropFirst())
        case "☐": (kind, rest) = (.todo(isDone: false), rest.dropFirst())
        case "☑": (kind, rest) = (.todo(isDone: true), rest.dropFirst())
        default:
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            // A leading zero would be dropped when written back, so it isn't a list number.
            guard (1...3).contains(digits.count), digits.first != "0", let number = Int(digits) else { return nil }
            rest = rest.dropFirst(digits.count)
            guard rest.first == "." else { return nil }
            (kind, rest) = (.number(number), rest.dropFirst())
        }
        guard rest.first == " " else { return nil }
        self.init(indent: tabs.count, kind: kind)
    }
}
