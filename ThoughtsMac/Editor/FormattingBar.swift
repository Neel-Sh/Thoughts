import SwiftUI

/// The row of tools that floats under the page while you write. Everything here is also in the Format menu.
struct FormattingBar: View {
    let controller: NoteTextController

    var body: some View {
        let format = controller.format
        HStack(spacing: 2) {
            StyleMenu(block: format.block, setBlock: controller.setBlock)
            BarDivider()
            BarButton("Bold", symbol: "bold", shortcut: "⌘B", isOn: format.traits.contains(.bold)) { controller.toggle(.bold) }
                .disabled(format.block.isHeading)
            BarButton("Italic", symbol: "italic", shortcut: "⌘I", isOn: format.traits.contains(.italic)) { controller.toggle(.italic) }
            BarButton("Underline", symbol: "underline", shortcut: "⌘U", isOn: format.traits.contains(.underline)) { controller.toggle(.underline) }
            BarButton("Strikethrough", symbol: "strikethrough", shortcut: "⇧⌘X", isOn: format.traits.contains(.strikethrough)) {
                controller.toggle(.strikethrough)
            }
            HighlightMenu(current: format.highlight, setHighlight: controller.setHighlight)
            BarDivider()
            BarButton("Checklist", symbol: "checklist", shortcut: "⇧⌘L", isOn: format.list == .todo) { controller.toggleList(.todo) }
            BarButton("Bulleted list", symbol: "list.bullet", shortcut: "⇧⌘7", isOn: format.list == .bullet) { controller.toggleList(.bullet) }
            BarButton("Numbered list", symbol: "list.number", shortcut: "⇧⌘9", isOn: format.list == .number) { controller.toggleList(.number) }
            if format.list != nil {
                BarButton("Move out", symbol: "decrease.indent", shortcut: "⇧⇥") { controller.indent(by: -1) }.disabled(!format.canOutdent)
                BarButton("Move in", symbol: "increase.indent", shortcut: "⇥") { controller.indent(by: 1) }.disabled(!format.canIndent)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy(duration: 0.2), value: format.list != nil)
    }
}

private struct StyleMenu: View {
    let block: NoteText.Block
    let setBlock: (NoteText.Block) -> Void

    var body: some View {
        Menu {
            Picker("Text style", selection: Binding(get: { block }, set: { setBlock($0) })) {
                ForEach(NoteText.Block.allCases, id: \.self) { option in
                    Label { Text(option.title) } icon: { Image(systemName: option.symbol) }.tag(option)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            BarSymbol(symbol: "textformat.size", isOn: block != .body)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Text style")
        .accessibilityLabel("Text style")
        .accessibilityValue(Text(block.title))
    }
}

private struct HighlightMenu: View {
    let current: NoteText.Highlight?
    let setHighlight: (NoteText.Highlight?) -> Void

    var body: some View {
        Menu {
            ForEach(NoteText.Highlight.allCases, id: \.self) { color in
                Button { setHighlight(color) } label: {
                    Label { Text(color.title) } icon: { Image(nsImage: color.menuImage(isOn: color == current)) }
                }
            }
            if current != nil {
                Divider()
                Button("Remove highlight", systemImage: "xmark") { setHighlight(nil) }
            }
        } label: {
            BarSymbol(symbol: "highlighter", isOn: current != nil, tint: current.map { Color(nsColor: $0.color) })
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Highlight")
        .accessibilityLabel("Highlight")
        .accessibilityValue(current.map { Text($0.title) } ?? Text("None"))
    }
}

private struct BarButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let shortcut: String
    let isOn: Bool
    let action: () -> Void

    init(_ title: LocalizedStringKey, symbol: String, shortcut: String, isOn: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.shortcut = shortcut
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) { BarSymbol(symbol: symbol, isOn: isOn) }
            .buttonStyle(.plain)
            .help(Text("\(Text(title))  \(Text(verbatim: shortcut))"))
            .accessibilityLabel(title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct BarSymbol: View {
    let symbol: String
    let isOn: Bool
    var tint: Color?
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .frame(width: 34, height: 30)
            .background(
                isOn ? AnyShapeStyle(tint ?? Color.primary.opacity(0.12)) : AnyShapeStyle(Color.primary.opacity(isHovered && isEnabled ? 0.06 : 0)),
                in: .capsule
            )
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}

private struct BarDivider: View {
    var body: some View {
        Divider().frame(height: 18).padding(.horizontal, 5).accessibilityHidden(true)
    }
}

extension NoteText.Block {
    var title: LocalizedStringResource {
        switch self {
        case .title: "Title"
        case .heading: "Heading"
        case .subheading: "Subheading"
        case .body: "Body"
        case .quote: "Quote"
        }
    }

    var symbol: String {
        switch self {
        case .title: "textformat.size.larger"
        case .heading: "textformat.size"
        case .subheading: "textformat.size.smaller"
        case .body: "text.alignleft"
        case .quote: "text.quote"
        }
    }
}

extension NoteText.Highlight {
    /// A dot in the highlight's own color. Menus would otherwise draw it in the text color.
    func menuImage(isOn: Bool = false) -> NSImage {
        let image = NSImage(systemSymbolName: isOn ? "checkmark.circle.fill" : "circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [swatch]))
        return image ?? NSImage()
    }
}
