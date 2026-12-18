import SwiftData
import SwiftUI

/// Shows what was read from a scan, photo or file, so mistakes can be fixed before saving.
struct CaptureReviewSheet: View {
    let batch: CaptureBatch
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var isReading = true
    @State private var problem: String?
    @State private var isConfirmingDiscard = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    CapturedPages(files: batch.files)
                    if isReading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Reading the text…").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else {
                        if let problem {
                            Label(problem, systemImage: "exclamationmark.triangle")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 20)
                        }
                        TextField("Add some words about this", text: $text, axis: .vertical)
                            .font(.body)
                            .lineSpacing(3)
                            .padding(.horizontal, 20)
                            .accessibilityLabel("Text in this note")
                    }
                }
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(batch.source == .scan ? "Check the scan" : "Check the text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { isConfirmingDiscard = true }
                        .confirmationDialog("Discard this?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                            Button("Keep it", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", role: .confirm, action: save).disabled(isReading)
                }
            }
        }
        .interactiveDismissDisabled()
        .task { await read() }
    }

    private func read() async {
        let files = batch.files
        var parts: [String] = []
        var failures: [String] = []
        for file in files {
            do {
                let part = try await Task.detached { try await CaptureReader.text(from: file) }.value
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { parts.append(trimmed) }
            } catch is CancellationError {
                return
            } catch {
                failures.append((error as? CaptureReader.ReadError)?.errorDescription ?? String(localized: "“\(file.filename)” couldn't be read."))
            }
        }
        text = parts.joined(separator: "\n\n")
        if !failures.isEmpty {
            problem = failures.joined(separator: "\n")
        } else if parts.isEmpty {
            problem = String(localized: "No text found. You can still save it and add your own words.")
        }
        isReading = false
    }

    private func save() {
        let note = Note(body: text.trimmingCharacters(in: .whitespacesAndNewlines), source: batch.source)
        if note.body.isEmpty {
            note.title = batch.files.first.map { ($0.filename as NSString).deletingPathExtension } ?? ""
        }
        context.insert(note)
        for (index, file) in batch.files.enumerated() {
            let attachment = Attachment(order: index, filename: file.filename, typeIdentifier: file.typeIdentifier, data: file.data)
            attachment.note = note
            context.insert(attachment)
        }
        try? context.save()
        Task { await NoteProcessor.process(note) }
        dismiss()
    }
}

private struct CapturedPages: View {
    let files: [CapturedFile]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(files) { file in
                    FileThumbnail(id: file.id, data: file.data, typeIdentifier: file.typeIdentifier, filename: file.filename)
                        .frame(width: 132, height: 176)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
    }
}

/// A preview of an image or document, or its name when there is nothing to draw.
struct FileThumbnail: View {
    let id: UUID
    let data: Data
    let typeIdentifier: String
    let filename: String
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text").font(.title2)
                        Text(filename).font(.caption).lineLimit(3).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.secondary)
                    .padding(12)
                }
            }
            .clipShape(.rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.08)) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(filename)
            .task(id: id) {
                let data = data
                let type = CapturedFile(filename: filename, typeIdentifier: typeIdentifier, data: Data()).type
                image = await Task.detached { Thumbnail.make(from: data, type: type, maxPixels: 640) }.value
            }
    }
}
