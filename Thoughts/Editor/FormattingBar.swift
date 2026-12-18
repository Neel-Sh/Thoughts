import SwiftUI

/// The row of tools above the keyboard. Scrolls sideways when they don't all fit.
struct FormattingBar: View {
    let controller: NoteTextController

    var body: some View {
        let format = controller.format
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                StyleMenu(block: format.block, setBlock: controller.setBlock)
                BarDivider()
                BarButton("Bold", symbol: "bold", isOn: format.traits.contains(.bold)) { controller.toggle(.bold) }
                    .disabled(format.block.isHeading)
                BarButton("Italic", symbol: "italic", isOn: format.traits.contains(.italic)) { controller.toggle(.italic) }
                HighlightMenu(current: format.highlight, setHighlight: controller.setHighlight)
                BarDivider()
                BarButton("Checklist", symbol: "checklist", isOn: format.list == .todo) { controller.toggleList(.todo) }
                BarButton("Bulleted list", symbol: "list.bullet", isOn: format.list == .bullet) { controller.toggleList(.bullet) }
                BarButton("Numbered list", symbol: "list.number", isOn: format.list == .number) { controller.toggleList(.number) }
                if format.list != nil {
                    BarButton("Move out", symbol: "decrease.indent") { controller.indent(by: -1) }.disabled(!format.canOutdent)
                    BarButton("Move in", symbol: "increase.indent") { controller.indent(by: 1) }.disabled(!format.canIndent)
                }
                BarDivider()
                BarButton("Underline", symbol: "underline", isOn: format.traits.contains(.underline)) { controller.toggle(.underline) }
                BarButton("Strikethrough", symbol: "strikethrough", isOn: format.traits.contains(.strikethrough)) { controller.toggle(.strikethrough) }
                BarDivider()
                BarButton("Undo", symbol: "arrow.uturn.backward", action: controller.undo).disabled(!format.canUndo)
                BarButton("Redo", symbol: "arrow.uturn.forward", action: controller.redo).disabled(!format.canRedo)
            }
            .padding(.horizontal, 6)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(height: 48)
        .clipShape(.capsule)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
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
        } label: {
            BarSymbol(symbol: "textformat.size", isOn: block != .body)
        }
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
                    Label {
                        Text(color.title)
                    } icon: {
                        Image(uiImage: UIImage(systemName: color == current ? "checkmark.circle.fill" : "circle.fill")!
                            .withTintColor(color.swatch, renderingMode: .alwaysOriginal))
                    }
                }
            }
            if current != nil {
                Divider()
                Button("Remove highlight", systemImage: "xmark") { setHighlight(nil) }
            }
        } label: {
            BarSymbol(symbol: "highlighter", isOn: current != nil, tint: current.map { Color(uiColor: $0.color) })
        }
        .accessibilityLabel("Highlight")
        .accessibilityValue(current.map { Text($0.title) } ?? Text("None"))
    }
}

private struct BarButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let isOn: Bool
    let action: () -> Void

    init(_ title: LocalizedStringKey, symbol: String, isOn: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) { BarSymbol(symbol: symbol, isOn: isOn) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct BarSymbol: View {
    let symbol: String
    let isOn: Bool
    var tint: Color?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.medium))
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .frame(width: 42, height: 36)
            .background(isOn ? AnyShapeStyle(tint ?? Color.primary.opacity(0.12)) : AnyShapeStyle(.clear), in: .capsule)
            .frame(height: 48)
            .contentShape(.rect)
    }
}

private struct BarDivider: View {
    var body: some View {
        Divider().frame(height: 22).padding(.horizontal, 4).accessibilityHidden(true)
    }
}

private extension NoteText.Block {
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
