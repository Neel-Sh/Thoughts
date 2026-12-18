import SwiftData
import SwiftUI

struct TodayView: View {
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]
    @Query(filter: #Predicate<ActionItem> { !$0.isDone }, sort: \ActionItem.createdAt, order: .reverse) private var looseEnds: [ActionItem]
    @State private var isShowingSettings = false
    @Namespace private var transition

    var body: some View {
        NavigationStack {
            Group {
                if notes.isEmpty {
                    EmptyTodayView()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 32) {
                            ResurfacedSection(notes: notes, transition: transition)
                            LooseEndsSection(items: looseEnds)
                            RecentSection(notes: Array(notes.prefix(5)))
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, captureButtonClearance)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(Date.now.formatted(.dateTime.weekday(.wide)))
            .navigationSubtitle(Date.now.formatted(.dateTime.day().month(.wide)))
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "slider.horizontal.3") { isShowingSettings = true }
                }
            }
            .navigationDestination(for: Note.self) { NoteView(note: $0) }
            .navigationDestination(for: ResurfacedLink.self) { link in
                NoteView(note: link.note).navigationTransition(.zoom(sourceID: link.note.id, in: transition))
            }
            .sheet(isPresented: $isShowingSettings) { SettingsView() }
        }
    }
}

/// Opens the same note page as any other link, but grows out of the card.
struct ResurfacedLink: Hashable { let note: Note }

private struct ResurfacedSection: View {
    let notes: [Note]
    let transition: Namespace.ID

    var body: some View {
        if let pick = Resurfacer.todaysPick(from: notes) {
            NavigationLink(value: ResurfacedLink(note: pick.note)) {
                ResurfacedCard(
                    quote: pick.note.body, theme: pick.note.theme, date: pick.note.createdAt, connection: pick.connection?.displayTitle
                )
            }
            .buttonStyle(PressableCardStyle())
            .matchedTransitionSource(id: pick.note.id, in: transition) { $0.clipShape(.rect(cornerRadius: 32)) }
        }
    }
}

private struct ResurfacedCard: View {
    let quote: String
    let theme: Theme?
    let date: Date
    let connection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("You wrote this \(date.formatted(.relative(presentation: .named, unitsStyle: .wide)))")
                .font(.subheadline)
                .foregroundStyle(.primary.opacity(0.75))
            Text(quote)
                .font(.title2.weight(.semibold))
                .lineSpacing(2)
                .lineLimit(7)
                .multilineTextAlignment(.leading)
                .padding(.top, 12)
            Spacer(minLength: 32)
            if let connection {
                Label {
                    Text("Connects to “\(connection)”").lineLimit(2)
                } icon: {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                }
                .font(.subheadline)
            }
        }
        .foregroundStyle(.primary)
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading)
        .background { ThemeField(theme: theme) }
        .clipShape(.rect(cornerRadius: 32))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the note")
    }
}

struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

private struct LooseEndsSection: View {
    let items: [ActionItem]
    @State private var isShowingAll = false

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading("Loose ends")
                VStack(spacing: 0) {
                    ForEach(isShowingAll ? items : Array(items.prefix(4))) { ActionItemRow(item: $0) }
                    if items.count > 4, !isShowingAll {
                        Button("Show all \(items.count)") { withAnimation(.snappy) { isShowingAll = true } }
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
            }
        }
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
                    .foregroundStyle(item.isDone ? .primary : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                Text(item.text)
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: item.isDone) { _, isDone in isDone }
        .accessibilityAddTraits(item.isDone ? .isSelected : [])
    }
}

private struct RecentSection: View {
    let notes: [Note]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading("Recent")
            NoteCardList(notes: notes)
        }
    }
}

struct SectionHeading: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title).font(.title3.weight(.semibold)).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
    }
}

/// A grouped card of tappable notes, for use inside scroll views.
struct NoteCardList: View {
    let notes: [Note]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(notes) { note in
                NavigationLink(value: note) {
                    NoteRow(note: note).padding(.vertical, 12).contentShape(.rect)
                }
                .buttonStyle(.plain)
                if note.id != notes.last?.id { Divider() }
            }
        }
        .padding(.horizontal, 16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
    }
}

private struct EmptyTodayView: View {
    @Environment(CaptureCenter.self) private var capture

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 6) {
                        Text("Nothing here yet").font(.headline)
                        Text("Write a thought, scan a page or say it out loud. Older notes come back here when they connect to something new.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)

                    VStack(spacing: 12) {
                        Button(action: capture.write) { EmptyTodayLabel(title: "Write something") }
                            .buttonStyle(.glassProminent)
                            .foregroundStyle(Color(.systemBackground))
                        Menu { CaptureMenuItems() } label: { EmptyTodayLabel(title: "Scan or add") }
                            .buttonStyle(.glass)
                    }
                    .buttonBorderShape(.capsule)
                    .frame(maxWidth: 240)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, captureButtonClearance)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// Fills its button, so buttons stacked together come out the same size.
private struct EmptyTodayLabel: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title).font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 36)
    }
}
