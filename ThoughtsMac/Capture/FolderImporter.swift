import ImageIO
import Observation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Reads a whole folder of pages, such as photos of old notebooks, and turns it into notes:
/// pages of one entry become one note, dated the day it was written.
///
/// Each note is saved as soon as its entry ends, so stopping partway keeps everything finished so far.
@Observable
final class FolderImporter {
    enum Phase: Equatable {
        case finding, reading, organizing
        case finished(notes: Int, pages: Int, failed: Int)
        case stopped(notes: Int)
        case failed(String)
    }

    private(set) var phase: Phase?
    private(set) var total = 0
    private(set) var completed = 0
    private(set) var notesMade = 0

    var isRunning: Bool { [.finding, .reading, .organizing].contains(phase) }

    private let context: ModelContext
    private var work: Task<Void, Never>?
    private static let pagesAtOnce = 3

    init(context: ModelContext) { self.context = context }

    func start(_ urls: [URL]) {
        guard !isRunning, !urls.isEmpty else { return }
        phase = .finding
        total = 0
        completed = 0
        notesMade = 0
        work = Task { await run(urls) }
    }

    func stop() { work?.cancel() }

    func dismiss() { if !isRunning { phase = nil } }

    // MARK: Work

    private func run(_ roots: [URL]) async {
        let access = roots.map { $0.startAccessingSecurityScopedResource() }
        defer { for (root, granted) in zip(roots, access) where granted { root.stopAccessingSecurityScopedResource() } }

        let pages: [FolderPage]
        do {
            pages = try await Task.detached { try FolderScanner.pages(in: roots) }.value
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        total = pages.count
        phase = .reading

        var entry = Entry()
        var previous: PageOrganizer.Page?
        var saved: [Note] = []
        var failed = 0
        let stamp = Date.now

        for start in stride(from: 0, to: pages.count, by: Self.pagesAtOnce) {
            guard !Task.isCancelled else { break }
            let chunk = Array(pages[start..<min(start + Self.pagesAtOnce, pages.count)])
            let results = await withTaskGroup(of: (Int, ReadPage?).self) { group in
                for (offset, page) in chunk.enumerated() {
                    group.addTask { (offset, try? await Self.read(page)) }
                }
                var results = [ReadPage?](repeating: nil, count: chunk.count)
                for await (offset, page) in group { results[offset] = page }
                return results
            }
            // Placed in reading order, even though pages are read side by side.
            for read in results {
                completed += 1
                guard let read else {
                    failed += 1
                    continue
                }
                let page = PageOrganizer.Page(text: read.text, folder: read.folder, fallbackDate: read.takenAt)
                let placement = await PageOrganizer.place(page, after: previous)
                if placement.startsNewEntry, !entry.pages.isEmpty {
                    if let note = save(entry, order: saved.count, stamp: stamp) { saved.append(note) }
                    entry = Entry()
                }
                if entry.pages.isEmpty { entry.date = placement.writtenDate ?? read.takenAt }
                entry.pages.append(read)
                previous = page
            }
        }
        if !entry.pages.isEmpty, let note = save(entry, order: saved.count, stamp: stamp) { saved.append(note) }
        try? context.save()

        guard !Task.isCancelled else {
            phase = .stopped(notes: saved.count)
            return
        }

        // Titles, colors, topics and loose ends, the same as any other note.
        phase = .organizing
        completed = 0
        total = saved.count
        for note in saved {
            guard !Task.isCancelled else { break }
            await NoteProcessor.process(note)
            completed += 1
        }
        phase = .finished(notes: saved.count, pages: pages.count - failed, failed: failed)
    }

    private struct Entry {
        var pages: [ReadPage] = []
        var date: Date?
    }

    private func save(_ entry: Entry, order: Int, stamp: Date) -> Note? {
        let body = entry.pages.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        // Undated entries keep the order they were found in, a moment apart.
        let createdAt = entry.date ?? stamp.addingTimeInterval(Double(order) / 1000)
        let note = Note(body: body, createdAt: createdAt, source: .scan)
        note.updatedAt = createdAt
        if body.isEmpty, let first = entry.pages.first {
            note.title = (first.name as NSString).deletingPathExtension
            note.titleIsManual = true
        }
        context.insert(note)
        for (index, page) in entry.pages.enumerated() {
            let attachment = Attachment(order: index, filename: page.name, typeIdentifier: page.typeIdentifier, data: page.data)
            attachment.note = note
            context.insert(attachment)
        }
        try? context.save()
        notesMade += 1
        return note
    }

    // MARK: Reading a page

    private struct ReadPage: Sendable {
        var name: String
        var folder: String
        var text: String
        var data: Data
        var typeIdentifier: String
        var takenAt: Date?
    }

    /// Photos are shrunk to a size that still reads well, so a folder of hundreds doesn't fill the disk.
    private nonisolated static func read(_ page: FolderPage) async throws -> ReadPage {
        let file = try CaptureReader.load(page.url)
        var stored = file
        var takenAt = page.createdAt
        if file.type.conforms(to: .image) {
            takenAt = photoDate(file.data) ?? takenAt
            if let smaller = try? downscaled(file.data) {
                stored = CapturedFile(filename: file.filename, typeIdentifier: UTType.jpeg.identifier, data: smaller)
            }
        }
        let text = try await CaptureReader.text(from: stored)
        return ReadPage(
            name: page.name, folder: page.folder, text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            data: stored.data, typeIdentifier: stored.typeIdentifier, takenAt: takenAt
        )
    }

    /// When the camera took the photo, from the photo itself.
    private nonisolated static func photoDate(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: raw)
    }

    private nonisolated static func downscaled(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw CocoaError(.fileReadCorruptFile) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2400,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return output as Data
    }
}

/// A quiet bar at the bottom of the window while a folder is read, and what came of it afterwards.
struct FolderImportBar: View {
    let importer: FolderImporter
    @Environment(Router.self) private var router

    var body: some View {
        if let phase = importer.phase {
            HStack(spacing: 14) {
                if importer.isRunning {
                    ProgressView(value: Double(importer.completed), total: Double(max(importer.total, 1)))
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(phase)).font(.callout.weight(.semibold))
                    if let detail = detail(phase) { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                .monospacedDigit()
                Spacer(minLength: 12)
                if importer.isRunning {
                    Button("Stop", action: importer.stop)
                } else {
                    if case .finished(let notes, _, _) = phase, notes > 0 {
                        Button("Show Timeline") {
                            router.show(.timeline)
                            importer.dismiss()
                        }
                    }
                    Button("Done", action: importer.dismiss).keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: 520)
            .glassEffect(in: .capsule)
            .padding(.bottom, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func title(_ phase: FolderImporter.Phase) -> String {
        switch phase {
        case .finding: String(localized: "Looking through the folder…")
        case .reading: String(localized: "Reading page \(importer.completed) of \(importer.total)")
        case .organizing: String(localized: "Organizing \(importer.completed) of \(importer.total) notes")
        case .finished(let notes, let pages, _): String(localized: "Added \(notes) notes from \(pages) pages")
        case .stopped(let notes): String(localized: "Stopped. \(notes) notes were kept")
        case .failed: String(localized: "Couldn't add that folder")
        }
    }

    private func detail(_ phase: FolderImporter.Phase) -> String? {
        switch phase {
        case .reading:
            PageOrganizer.usesModel
                ? String(localized: "Apple Intelligence is grouping pages into entries. \(importer.notesMade) notes so far")
                : String(localized: "\(importer.notesMade) notes so far")
        case .finished(_, _, let failed) where failed > 0: String(localized: "\(failed) files couldn't be read")
        case .failed(let message): message
        default: nil
        }
    }
}
