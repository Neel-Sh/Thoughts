import SwiftUI

/// Sizes shared by every screen, so the app keeps one rhythm.
enum Layout {
    /// Text is easiest to read in a column about this wide, however large the window gets.
    static let column: CGFloat = 680
    static let listWidth: CGFloat = 300
    /// Room around a column of content.
    static let margin: CGFloat = 40
    static let cardRadius: CGFloat = 22
}

extension Color {
    /// The app's one accent: ink on paper.
    static let ink = Color("AccentColor")
}

extension View {
    /// Centers a screen's content in a readable column with air around it.
    func readingColumn(_ width: CGFloat = Layout.column) -> some View {
        frame(maxWidth: width, alignment: .leading)
            .padding(.horizontal, Layout.margin)
            .frame(maxWidth: .infinity)
    }

    /// The paper that grouped rows sit on.
    func card(padding: CGFloat = 16) -> some View {
        self.padding(.horizontal, padding).background(Color.card, in: .rect(cornerRadius: Layout.cardRadius))
    }
}

struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

struct SectionHeading: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title).font(.title3.weight(.semibold)).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
    }
}

/// The large title at the top of a screen, in the page rather than the toolbar.
struct ScreenTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 32, weight: .bold))
            if let subtitle { Text(subtitle).font(.title3).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A row that lights up under the pointer, the way things you can click do on a Mac.
struct HoverRow<Content: View>: View {
    var isSelected = false
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        content
            .background(
                isSelected ? Color.card : Color.primary.opacity(isHovered ? 0.05 : 0),
                in: .rect(cornerRadius: 14)
            )
            .contentShape(.rect(cornerRadius: 14))
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

struct ActionItemRow: View {
    let item: ActionItem

    var body: some View {
        Button {
            withAnimation(.snappy) { item.isDone.toggle() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isDone ? .primary : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                Text(item.text)
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(item.isDone ? .isSelected : [])
        .contextMenu { PlanMenuItems(title: item.text, details: item.note?.body) }
    }
}

/// A grouped card of notes that open when clicked.
struct NoteCardList: View {
    let notes: [Note]
    let onOpen: (Note) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(notes) { note in
                Button { onOpen(note) } label: {
                    NoteRow(note: note).padding(.vertical, 12).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .noteMenu(note)
                if note.id != notes.last?.id { Divider() }
            }
        }
        .card()
    }
}
