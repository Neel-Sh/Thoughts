import Observation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// One place that knows which capture screen is open. Any screen, menu or shortcut can start a capture.
@Observable
final class CaptureCenter {
    var batch: CaptureBatch?
    var problem: CaptureProblem?
    var isPickingFiles = false
    /// Dictation, when it's open.
    var isDictating = false

    /// Whole folders of pages, read in the background.
    let folders: FolderImporter

    private let router: Router
    private let context: ModelContext

    /// More files than this at once are sorted into entries instead of becoming one note.
    static let batchLimit = 6

    init(router: Router, context: ModelContext) {
        self.router = router
        self.context = context
        folders = FolderImporter(context: context)
    }

    /// Opens a blank page in the main window, ready for typing.
    func write() {
        if let id = router.selectedNoteID, let open = note(id), open.isBlank {
            router.open(open, focus: true)
            return
        }
        let note = Note()
        context.insert(note)
        router.open(note, focus: true)
    }

    func dictate() { isDictating = true }

    private func note(_ id: UUID) -> Note? {
        try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })).first
    }

    // MARK: Files

    func receive(_ files: [CapturedFile], source: NoteSource) {
        guard !files.isEmpty else { return }
        batch = CaptureBatch(source: source, files: files)
    }

    func receive(files result: Result<[URL], Error>) async {
        do {
            // Files come back in no particular order. Names like "page-02" sort the way people expect.
            let urls = try result.get().sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            // A folder, or a pile of pages, is sorted into separate notes.
            if urls.count > Self.batchLimit || urls.contains(where: FolderScanner.isFolder) {
                folders.start(urls)
                return
            }
            let files = try await Task.detached { try urls.map(CaptureReader.load) }.value
            receive(files, source: .file)
        } catch {
            problem = CaptureProblem(message: error.localizedDescription)
        }
    }

    /// Things dropped on the window, or sent from an iPhone's camera.
    func receive(providers: [NSItemProvider], source: NoteSource = .file) {
        Task {
            var files: [CapturedFile] = []
            var words: [String] = []
            var failures = 0
            var dropped: [URL] = []
            for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                if let url = await Self.fileURL(provider) { dropped.append(url) }
            }
            if dropped.count > Self.batchLimit || dropped.contains(where: FolderScanner.isFolder) {
                folders.start(dropped)
                return
            }
            for (index, provider) in providers.enumerated() {
                switch await Self.load(provider, number: index + 1) {
                case .file(let file): files.append(file)
                case .text(let text): words.append(text)
                case nil: failures += 1
                }
            }
            if !files.isEmpty {
                receive(files, source: source)
            } else if !words.isEmpty {
                save(text: words.joined(separator: "\n\n"))
            }
            if failures > 0 {
                problem = CaptureProblem(message: String(localized: "Some of that couldn't be read. Try a PDF, image, text or RTF file."))
            }
        }
    }

    /// Words dragged in from another app become a note straight away.
    private func save(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let note = Note()
        note.richBody = NoteTextReader.read(trimmed)
        context.insert(note)
        try? context.save()
        Task { await NoteProcessor.process(note) }
        router.open(note)
    }

    private enum Loaded {
        case file(CapturedFile)
        case text(String)
    }

    private static func fileURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    private static func load(_ provider: NSItemProvider, number: Int) async -> Loaded? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let url = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
            }
            guard let url else { return nil }
            return (try? await Task.detached { try CaptureReader.load(url) }.value).map(Loaded.file)
        }
        for type in [UTType.pdf, .image, .rtf] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            let identifier = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: type) == true } ?? type.identifier
            let data = await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: identifier) { data, _ in continuation.resume(returning: data) }
            }
            guard let data else { return nil }
            let name = provider.suggestedName ?? (type == .image ? String(localized: "Photo \(number)") : String(localized: "Page \(number)"))
            let suffix = UTType(identifier)?.preferredFilenameExtension.map { "." + $0 } ?? ""
            return .file(CapturedFile(filename: name.hasSuffix(suffix) ? name : name + suffix, typeIdentifier: identifier, data: data))
        }
        if provider.canLoadObject(ofClass: String.self) {
            let text = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: String.self) { text, _ in continuation.resume(returning: text) }
            }
            return text.map(Loaded.text)
        }
        return nil
    }
}

struct CaptureProblem: Identifiable {
    let id = UUID()
    var message: String
}

/// Every way to bring something in besides typing, shared by the toolbar, the menus and the empty state.
struct CaptureMenuItems: View {
    @Environment(CaptureCenter.self) private var capture
    @Environment(TalkCenter.self) private var talk

    var body: some View {
        Button("Dictate a Thought", systemImage: "mic", action: capture.dictate)
        Button("Talk with Your Notes", systemImage: "waveform", action: talk.open)
        Divider()
        Button("Add Files or a Folder…", systemImage: "folder") { capture.isPickingFiles = true }
    }
}

/// Hosts every capture screen, so it only needs attaching once at the root.
struct CapturePresenter: ViewModifier {
    @Bindable var capture: CaptureCenter
    @State private var isTargeted = false

    static let dropTypes: [UTType] = [.fileURL, .pdf, .image, .rtf, .plainText]

    func body(content: Content) -> some View {
        content
            .sheet(item: $capture.batch) { CaptureReviewSheet(batch: $0) }
            .sheet(isPresented: $capture.isDictating) { VoiceModeView() }
            .fileImporter(
                isPresented: $capture.isPickingFiles, allowedContentTypes: CaptureReader.supportedTypes + [.folder], allowsMultipleSelection: true
            ) { result in
                Task { await capture.receive(files: result) }
            }
            // A page scanned or photographed with an iPhone nearby arrives here.
            .importsItemProviders([.pdf, .image]) { providers in
                capture.receive(providers: providers, source: .scan)
                return true
            }
            .onDrop(of: Self.dropTypes, isTargeted: $isTargeted) { providers in
                capture.receive(providers: providers)
                return true
            }
            .overlay { if isTargeted { DropHint() } }
            .overlay(alignment: .bottom) { FolderImportBar(importer: capture.folders) }
            .animation(.smooth(duration: 0.3), value: capture.folders.phase)
            .animation(.snappy(duration: 0.2), value: isTargeted)
            .alert("Couldn't add that", isPresented: Binding { capture.problem != nil } set: { if !$0 { capture.problem = nil } }) {
                Button("OK") {}
            } message: { Text(capture.problem?.message ?? "") }
    }
}

private struct DropHint: View {
    var body: some View {
        ZStack {
            Color.page.opacity(0.8)
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.doc").font(.system(size: 34, weight: .light))
                Text("Drop to add to your notes").font(.title3.weight(.semibold))
                Text("Pages, photos and whole folders are read into text on this Mac.").font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(40)
            .background { RoundedRectangle(cornerRadius: 28).strokeBorder(.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6])) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}
