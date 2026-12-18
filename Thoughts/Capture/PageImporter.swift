import BackgroundTasks
import ImageIO
import Observation
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// One page waiting to be imported. Photos are loaded only when their turn comes, so 200 pages never sit in memory at once.
nonisolated enum PageInput: Sendable {
    case file(CapturedFile)
    case url(URL)
    case photo(PhotosPickerItem)

    func load() async throws -> CapturedFile {
        switch self {
        case .file(let file): return file
        case .url(let url): return try CaptureReader.load(url)
        case .photo(let item):
            guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
            return CapturedFile(filename: "", typeIdentifier: UTType.image.identifier, data: data)
        }
    }
}

/// Pages someone picked, waiting for them to choose how to save them.
struct PageSelection: Identifiable {
    let id = UUID()
    var source: NoteSource
    var pages: [PageInput]
}

/// Reads many pages in the background and saves them as they finish, so stopping early never loses finished work.
@Observable
final class PageImporter {
    enum Layout: String, CaseIterable, Identifiable {
        case notePerPage, oneNote
        var id: String { rawValue }
    }

    enum Phase: Equatable {
        case reading, organizing
        case finished(saved: Int, failed: Int)
        case stopped(saved: Int)
    }

    /// Nil when nothing is importing and there's no result to show.
    private(set) var phase: Phase?
    private(set) var total = 0
    private(set) var completed = 0
    private(set) var layout: Layout = .notePerPage

    var isRunning: Bool { phase == .reading || phase == .organizing }

    private var work: Task<Void, Never>?
    private var backgroundTask: BGContinuedProcessingTask?
    private static let pagesAtOnce = 3

    func start(_ selection: PageSelection, layout: Layout, title: String, context: ModelContext) {
        guard !isRunning, !selection.pages.isEmpty else { return }
        self.layout = layout
        total = selection.pages.count
        completed = 0
        phase = .reading
        requestBackgroundTime(pageCount: total)
        work = Task { await run(selection, title: title, context: context) }
    }

    func stop() { work?.cancel() }

    func dismissResult() {
        if !isRunning { phase = nil }
    }

    // MARK: Work

    private func run(_ selection: PageSelection, title: String, context: ModelContext) async {
        let stamp = Date.now
        var combined: Note?
        if layout == .oneNote {
            let note = Note(title: title, body: "", createdAt: stamp, source: selection.source)
            context.insert(note)
            combined = note
        }

        var saved: [Note] = []
        var failed = 0
        for start in stride(from: 0, to: selection.pages.count, by: Self.pagesAtOnce) {
            guard !Task.isCancelled else { break }
            let chunk = Array(selection.pages[start..<min(start + Self.pagesAtOnce, selection.pages.count)])
            let results = await withTaskGroup(of: (Int, ReadPage?).self) { group in
                for (offset, page) in chunk.enumerated() {
                    group.addTask { (offset, try? await Self.read(page)) }
                }
                var results = [ReadPage?](repeating: nil, count: chunk.count)
                for await (offset, page) in group { results[offset] = page }
                return results
            }
            // Saved in page order, even though pages are read side by side.
            for (offset, page) in results.enumerated() {
                let number = start + offset + 1
                guard let page else {
                    failed += 1
                    continue
                }
                if let combined {
                    if !page.text.isEmpty {
                        combined.body += (combined.body.isEmpty ? "" : "\n\n") + page.text
                    }
                    attach(page, number: number, to: combined, context: context)
                } else {
                    // Pages scanned together sort together, a second apart, in their original order.
                    let note = Note(body: page.text, createdAt: stamp.addingTimeInterval(Double(number) / 1000), source: selection.source)
                    if page.text.isEmpty {
                        note.title = String(localized: "Page \(number)")
                        note.titleIsManual = true
                    }
                    context.insert(note)
                    attach(page, number: number, to: note, context: context)
                    saved.append(note)
                }
                completed += 1
                updateBackgroundProgress()
            }
            try? context.save()
        }
        if let combined {
            if combined.isBlank { context.delete(combined) } else { saved = [combined] }
        }
        try? context.save()

        guard !Task.isCancelled else {
            finish(.stopped(saved: completed))
            return
        }

        // Titles, themes and links. Fast for one note, a few seconds each for many.
        phase = .organizing
        completed = 0
        total = saved.count
        updateBackgroundProgress()
        for note in saved {
            guard !Task.isCancelled else { break }
            await NoteProcessor.process(note)
            completed += 1
            updateBackgroundProgress()
        }
        finish(.finished(saved: layout == .oneNote ? selection.pages.count - failed : saved.count, failed: failed))
    }

    private func attach(_ page: ReadPage, number: Int, to note: Note, context: ModelContext) {
        let attachment = Attachment(
            order: number, filename: String(localized: "Page \(number)") + ".jpg", typeIdentifier: UTType.jpeg.identifier, data: page.image
        )
        attachment.note = note
        context.insert(attachment)
    }

    private func finish(_ result: Phase) {
        phase = result
        backgroundTask?.setTaskCompleted(success: { if case .finished = result { true } else { false } }())
        backgroundTask = nil
    }

    // MARK: Reading a page

    private struct ReadPage: Sendable {
        var text: String
        var image: Data
    }

    /// Shrinks the photo to a size that still reads well, then finds its text.
    private nonisolated static func read(_ input: PageInput) async throws -> ReadPage {
        let file = try await input.load()
        let image = try downscaled(file.data)
        let text = (try? await CaptureReader.text(from: CapturedFile(filename: "", typeIdentifier: UTType.jpeg.identifier, data: image))) ?? ""
        return ReadPage(text: text.trimmingCharacters(in: .whitespacesAndNewlines), image: image)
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

    // MARK: Keeping going in the background

    /// Asks iOS to let the import continue if the person leaves the app. If it says no, the import still runs while the app is open.
    private func requestBackgroundTime(pageCount: Int) {
        let identifier = "\(Bundle.main.bundleIdentifier ?? "Thoughts").pages.\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            guard let task = task as? BGContinuedProcessingTask else { return }
            MainActor.assumeIsolated {
                guard let self, self.isRunning else {
                    task.setTaskCompleted(success: true)
                    return
                }
                self.backgroundTask = task
                task.expirationHandler = { [weak self] in Task { @MainActor in self?.stop() } }
                self.updateBackgroundProgress()
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier, title: String(localized: "Importing pages"), subtitle: String(localized: "\(pageCount) pages")
        )
        request.strategy = .fail
        Task { try? await BGTaskScheduler.shared.submitTaskRequest(request) }
    }

    private func updateBackgroundProgress() {
        guard let backgroundTask else { return }
        let isOrganizing = phase == .organizing
        backgroundTask.progress.totalUnitCount = Int64(max(total, 1))
        backgroundTask.progress.completedUnitCount = Int64(completed)
        backgroundTask.updateTitle(
            isOrganizing ? String(localized: "Organizing pages") : String(localized: "Reading pages"),
            subtitle: String(localized: "\(completed) of \(total)")
        )
    }
}
