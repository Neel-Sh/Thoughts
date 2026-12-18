import Charts
import SwiftData
import SwiftUI

/// What has been on your mind, week by week.
struct TimelineScreen: View {
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]
    @State private var selectedDate: Date?
    @State private var selectedWeek: Date?

    var body: some View {
        NavigationStack {
            Group {
                if notes.isEmpty {
                    ContentUnavailableView(
                        "Your timeline starts with a thought", systemImage: "clock",
                        description: Text("As you add notes, you'll see which themes fill each week and how your mood moves.")
                    )
                } else {
                    let summary = TimelineSummary(notes: notes)
                    let week = selectedWeek ?? summary.latestWeek
                    ScrollView {
                        VStack(alignment: .leading, spacing: 32) {
                            VStack(alignment: .leading, spacing: 24) {
                                ThemeChart(summary: summary, selectedWeek: week, selection: $selectedDate)
                                MoodChart(summary: summary, selectedWeek: week, selection: $selectedDate)
                            }
                            .padding(16)
                            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
                            WeekNotes(week: week, notes: summary.notes(in: week))
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, captureButtonClearance)
                    }
                    .onChange(of: selectedDate) { _, date in
                        guard let date else { return }
                        selectedWeek = summary.week(nearest: date)
                    }
                    .sensoryFeedback(.selection, trigger: selectedWeek)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Timeline")
            .navigationDestination(for: Note.self) { NoteView(note: $0) }
        }
    }
}

private let axisLabelWidth: CGFloat = 70

private struct ThemeChart: View {
    let summary: TimelineSummary
    let selectedWeek: Date
    @Binding var selection: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Themes").font(.headline).accessibilityAddTraits(.isHeader)
            Chart {
                RuleMark(x: .value("Selected week", selectedWeek))
                    .foregroundStyle(.primary.opacity(0.07))
                    .lineStyle(StrokeStyle(lineWidth: 22, lineCap: .round))
                    .accessibilityHidden(true)
                ForEach(summary.counts) { entry in
                    PointMark(x: .value("Week", entry.week, unit: .second), y: .value("Theme", entry.row))
                        .symbolSize(CGFloat(min(entry.count, 5)) * 55)
                        .foregroundStyle(entry.theme.color)
                        .accessibilityLabel(Text("\(String(localized: entry.theme.title)), week of \(entry.week.formatted(date: .abbreviated, time: .omitted))"))
                        .accessibilityValue(Text("\(entry.count) notes"))
                }
            }
            .chartXScale(domain: summary.domain)
            .chartYScale(domain: -(Double(Theme.allCases.count) - 0.5)...0.5)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: Theme.allCases.indices.map { -$0 }) { value in
                    AxisGridLine().foregroundStyle(.primary.opacity(0.06))
                    AxisValueLabel {
                        if let row = value.as(Int.self) {
                            Text(Theme.allCases[-row].title).font(.caption).foregroundStyle(Color(.secondaryLabel)).lineLimit(1).minimumScaleFactor(0.8).frame(width: axisLabelWidth, alignment: .leading)
                        }
                    }
                }
            }
            .chartXSelection(value: $selection)
            .frame(height: 264)
            // Rows are a fixed height. The notes below the charts use the full text size.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
    }
}

private struct MoodChart: View {
    let summary: TimelineSummary
    let selectedWeek: Date
    @Binding var selection: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mood").font(.headline).accessibilityAddTraits(.isHeader)
            Chart {
                RuleMark(x: .value("Selected week", selectedWeek))
                    .foregroundStyle(.primary.opacity(0.07))
                    .lineStyle(StrokeStyle(lineWidth: 22, lineCap: .round))
                    .accessibilityHidden(true)
                ForEach(summary.moods) { entry in
                    LineMark(x: .value("Week", entry.week, unit: .second), y: .value("Mood", entry.average))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(.primary)
                    PointMark(x: .value("Week", entry.week, unit: .second), y: .value("Mood", entry.average))
                        .symbolSize(entry.week == selectedWeek ? 90 : 36)
                        .foregroundStyle(.primary)
                        .accessibilityLabel(Text("Week of \(entry.week.formatted(date: .abbreviated, time: .omitted))"))
                        .accessibilityValue(Text(Mood(rawValue: Int(entry.average.rounded()))?.title ?? "Steady"))
                }
            }
            .chartXScale(domain: summary.domain)
            .chartYScale(domain: -2.3...2.3)
            .chartXAxis {
                AxisMarks(values: summary.weeks.enumerated().filter { $0.offset % 4 == 3 }.map(\.element)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(), centered: false, anchor: .top)
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: [-2, 0, 2]) { value in
                    AxisGridLine().foregroundStyle(.primary.opacity(0.06))
                    AxisValueLabel {
                        if let mood = value.as(Int.self).flatMap(Mood.init(rawValue:)) {
                            Text(mood.title).font(.caption).foregroundStyle(Color(.secondaryLabel)).lineLimit(1).minimumScaleFactor(0.8).frame(width: axisLabelWidth, alignment: .leading)
                        }
                    }
                }
            }
            .chartXSelection(value: $selection)
            .frame(height: 132)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
    }
}

private struct WeekNotes: View {
    let week: Date
    let notes: [Note]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading("Week of \(week.formatted(.dateTime.day().month(.wide)))")
            if notes.isEmpty {
                Text("No notes this week.").foregroundStyle(.secondary).padding(.horizontal, 4)
            } else {
                NoteCardList(notes: notes)
            }
        }
    }
}
