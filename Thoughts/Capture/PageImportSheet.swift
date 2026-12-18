import SwiftData
import SwiftUI

/// Asked once before a large import: how the pages should become notes.
struct PageImportSheet: View {
    let selection: PageSelection
    @Environment(CaptureCenter.self) private var capture
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var layout = PageImporter.Layout.notePerPage
    @State private var title = String(localized: "Scanned pages, \(Date.now.formatted(.dateTime.day().month()))")

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(selection.pages.count) pages").font(.largeTitle.weight(.bold))
                        Text("Each page is read on this device. You can keep using Thoughts, or leave the app, while it works.")
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 12) {
                        LayoutChoice(
                            title: "A note for each page", detail: "Best for loose pages and cards. Each one gets its own title and theme.",
                            symbol: "square.on.square", isSelected: layout == .notePerPage
                        ) { layout = .notePerPage }
                        LayoutChoice(
                            title: "One note", detail: "Best for a notebook or a document you want to keep together.",
                            symbol: "doc.text", isSelected: layout == .oneNote
                        ) { layout = .oneNote }
                    }
                    if layout == .oneNote {
                        TextField("Title", text: $title)
                            .padding(16)
                            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                            .accessibilityLabel("Note title")
                    }
                }
                .padding(20)
                .animation(.snappy, value: layout)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import", systemImage: "checkmark", role: .confirm, action: start)
                        .disabled(layout == .oneNote && title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func start() {
        capture.importer.start(selection, layout: layout, title: title.trimmingCharacters(in: .whitespaces), context: context)
        dismiss()
    }
}

private struct LayoutChoice: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let symbol: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol).font(.title3).frame(width: 28).padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .multilineTextAlignment(.leading)
            .padding(18)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color.primary, lineWidth: isSelected ? 2 : 0) }
            .contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Floats above the tab bar while pages import, and says how it went afterwards.
struct PageImportStatus: View {
    @Environment(CaptureCenter.self) private var capture
    @Environment(Router.self) private var router

    var body: some View {
        let importer = capture.importer
        if let phase = importer.phase {
            HStack(spacing: 12) {
                Group {
                    switch phase {
                    case .reading, .organizing:
                        Gauge(value: Double(importer.completed), in: 0...Double(max(importer.total, 1))) { EmptyView() }
                            .gaugeStyle(.accessoryCircularCapacity)
                            .scaleEffect(0.5)
                            .frame(width: 28, height: 28)
                            .tint(.primary)
                    case .finished(_, let failed):
                        Image(systemName: failed > 0 ? "exclamationmark.circle" : "checkmark.circle.fill")
                    case .stopped:
                        Image(systemName: "stop.circle")
                    }
                }
                .font(.title3)
                .accessibilityHidden(true)

                let label = Text(message(for: phase, importer: importer))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                if importer.isRunning {
                    label.accessibilityAddTraits(.updatesFrequently)
                } else {
                    Button {
                        router.tab = .notes
                        importer.dismissResult()
                    } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows your notes")
                }

                Button(importer.isRunning ? "Stop importing" : "Dismiss", systemImage: "xmark") {
                    if importer.isRunning { importer.stop() } else { importer.dismissResult() }
                }
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.bold))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .buttonStyle(.plain)
            }
            .padding(.leading, 14)
            .frame(minHeight: 60)
            .glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .contain)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func message(for phase: PageImporter.Phase, importer: PageImporter) -> String {
        switch phase {
        case .reading: String(localized: "Reading page \(min(importer.completed + 1, importer.total)) of \(importer.total)")
        case .organizing:
            importer.layout == .oneNote
                ? String(localized: "Organizing the note")
                : String(localized: "Organizing \(importer.completed) of \(importer.total)")
        case .finished(let saved, let failed):
            failed == 0
                ? String(localized: "\(saved) pages added")
                : String(localized: "\(saved) pages added. \(failed) couldn't be read.")
        case .stopped(let saved): String(localized: "Stopped. \(saved) pages were saved.")
        }
    }
}
