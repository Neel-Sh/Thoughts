import SwiftData
import SwiftUI

struct TodayScreen: View {
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]
    @Query(filter: #Predicate<ActionItem> { !$0.isDone }, sort: \ActionItem.createdAt, order: .reverse) private var looseEnds: [ActionItem]
    @Environment(Router.self) private var router
    @AppStorage(Greeting.nameKey) private var name = ""

    var body: some View {
        Group {
            if notes.isEmpty {
                EmptyTodayView()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 36) {
                        TimelineView(.everyMinute) { context in
                            ScreenTitle(
                                title: Greeting.text(name: name, at: context.date),
                                subtitle: context.date.formatted(.dateTime.weekday(.wide).day().month(.wide))
                            )
                        }
                        ResurfacedSection(notes: notes) { router.todayPath.append($0) }
                        LooseEndsSection(items: looseEnds)
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeading("Recent")
                            NoteCardList(notes: Array(notes.prefix(5))) { router.todayPath.append($0) }
                        }
                    }
                    .readingColumn()
                    .padding(.top, 20)
                    .padding(.bottom, 56)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
        .navigationTitle("Today")
        .toolbar(removing: .title)
    }
}

private struct ResurfacedSection: View {
    let notes: [Note]
    let onOpen: (Note) -> Void

    var body: some View {
        if let pick = Resurfacer.todaysPick(from: notes) {
            Button { onOpen(pick.note) } label: {
                ResurfacedCard(
                    quote: pick.note.body, theme: pick.note.theme, date: pick.note.createdAt, connection: pick.connection?.displayTitle
                )
            }
            .buttonStyle(PressableCardStyle())
            .noteMenu(pick.note)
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
                .lineSpacing(3)
                .lineLimit(6)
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
        .padding(28)
        .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading)
        .background { ThemeField(theme: theme) }
        .clipShape(.rect(cornerRadius: 28))
        .contentShape(.rect(cornerRadius: 28))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the note")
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
                            .buttonStyle(.plain)
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .contentShape(.rect)
                    }
                }
                .padding(.vertical, 6)
                .card()
            }
        }
    }
}

private struct EmptyTodayView: View {
    @Environment(CaptureCenter.self) private var capture
    @AppStorage(Greeting.nameKey) private var name = ""

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 6) {
                Text(Greeting.text(name: name)).font(.title.weight(.bold)).padding(.bottom, 6)
                Text("Nothing here yet").font(.title3.weight(.semibold))
                Text("Write a thought, drop in a page or say it out loud. Older notes come back here when they connect to something new.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 340)

            HStack(spacing: 12) {
                Button(action: capture.write) { EmptyTodayLabel(title: "Write something") }
                    .buttonStyle(.glassProminent)
                    .foregroundStyle(Color.onAccent)
                Menu { CaptureMenuItems() } label: { EmptyTodayLabel(title: "Add or dictate") }
                    .menuStyle(.button)
                    .buttonStyle(.glass)
                    .tint(nil)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .padding(Layout.margin)
    }
}

private struct EmptyTodayLabel: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title).font(.body.weight(.medium)).frame(minWidth: 132, minHeight: 24)
    }
}
