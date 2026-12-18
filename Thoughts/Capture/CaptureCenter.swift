import Observation
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// One place that knows which capture screen is open. Any tab can start a capture.
@Observable
final class CaptureCenter {
    enum Cover: String, Identifiable {
        case scanner, camera, voiceNote, voiceChat
        var id: String { rawValue }
    }

    var cover: Cover?
    var isWriting = false
    var isPickingPhotos = false
    var isPickingFiles = false
    var batch: CaptureBatch?
    var problem: CaptureProblem?
    /// A large set of pages, waiting for the person to choose how to save them.
    var pageSelection: PageSelection?
    let importer = PageImporter()
    /// More pages than this go to the bulk importer instead of the review screen.
    static let bulkThreshold = 5
    private var pendingBatch: CaptureBatch?

    func write() { isWriting = true }

    func scan() {
        guard CameraSupport.canScan else {
            problem = CaptureProblem(message: String(localized: "This device can't scan documents. Add a photo or a file instead."))
            return
        }
        openCamera(.scanner)
    }

    func takePhoto() {
        guard CameraSupport.canTakePhoto else {
            problem = CaptureProblem(message: String(localized: "This device doesn't have a camera. Choose a photo from your library instead."))
            return
        }
        openCamera(.camera)
    }

    private func openCamera(_ cover: Cover) {
        Task {
            if await CameraSupport.requestAccess() {
                self.cover = cover
            } else {
                problem = CaptureProblem(
                    message: String(localized: "Thoughts needs the camera for this. You can allow it in Settings."), offersSettings: true
                )
            }
        }
    }

    func receive(_ files: [CapturedFile], source: NoteSource) {
        if files.count > Self.bulkThreshold {
            receivePages(files.map(PageInput.file), source: source)
            return
        }
        let received = files.isEmpty ? nil : CaptureBatch(source: source, files: files)
        if cover == nil {
            batch = received
        } else {
            // The review sheet can only appear once the camera has gone.
            pendingBatch = received
            cover = nil
        }
    }

    private var pendingPages: PageSelection?

    private func receivePages(_ pages: [PageInput], source: NoteSource) {
        guard !importer.isRunning else {
            problem = CaptureProblem(message: String(localized: "Pages are still importing. Try again when they're done, or stop the current import."))
            cover = nil
            return
        }
        let selection = PageSelection(source: source, pages: pages)
        if cover == nil {
            pageSelection = selection
        } else {
            pendingPages = selection
            cover = nil
        }
    }

    func coverDidDismiss() {
        if let pendingPages {
            pageSelection = pendingPages
            self.pendingPages = nil
        }
        guard let pendingBatch else { return }
        batch = pendingBatch
        self.pendingBatch = nil
    }

    func receive(photos: [PhotosPickerItem]) async {
        // Large sets load one page at a time as they're read.
        if photos.count > Self.bulkThreshold {
            receivePages(photos.map(PageInput.photo), source: .photo)
            return
        }
        var files: [CapturedFile] = []
        for (index, item) in photos.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .image
            let name = String(localized: "Photo \(index + 1)") + "." + (type.preferredFilenameExtension ?? "jpg")
            files.append(CapturedFile(filename: name, typeIdentifier: type.identifier, data: data))
        }
        if files.count < photos.count {
            problem = CaptureProblem(message: String(localized: "Some photos couldn't be loaded. If they're in iCloud, check your connection and try again."))
        }
        receive(files, source: .photo)
    }

    func receive(files result: Result<[URL], Error>) async {
        do {
            let urls = try result.get()
            // Files come back in no particular order. Names like "page-02" sort the way people expect.
            if urls.count > Self.bulkThreshold {
                let sorted = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                receivePages(sorted.map(PageInput.url), source: .file)
                return
            }
            let files = try await Task.detached { try urls.map(CaptureReader.load) }.value
            receive(files, source: .file)
        } catch {
            problem = CaptureProblem(message: error.localizedDescription)
        }
    }
}

struct CaptureProblem: Identifiable {
    let id = UUID()
    var message: String
    var offersSettings = false
}

/// Every way to bring in a page, photo or file, shared by the plus button and the empty state.
struct CaptureMenuItems: View {
    var onPick: () -> Void = {}
    @Environment(CaptureCenter.self) private var capture

    var body: some View {
        Button("Scan pages", systemImage: "doc.viewfinder") { pick(capture.scan) }
        Button("Take photo", systemImage: "camera") { pick(capture.takePhoto) }
        Button("Choose photos", systemImage: "photo.on.rectangle") { pick { capture.isPickingPhotos = true } }
        Button("Add files", systemImage: "folder") { pick { capture.isPickingFiles = true } }
    }

    private func pick(_ action: () -> Void) {
        onPick()
        action()
    }
}

/// Hosts every capture screen, so it only needs attaching once at the root.
struct CapturePresenter: ViewModifier {
    @Bindable var capture: CaptureCenter
    @State private var photoSelection: [PhotosPickerItem] = []
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $capture.isWriting) { QuickNoteSheet() }
            .sheet(item: $capture.batch) { CaptureReviewSheet(batch: $0) }
            .sheet(item: $capture.pageSelection) { PageImportSheet(selection: $0) }
            .fullScreenCover(item: $capture.cover, onDismiss: capture.coverDidDismiss) { cover in
                switch cover {
                case .scanner:
                    DocumentScanner(
                        onFinish: { capture.receive($0, source: .scan) },
                        onFailure: { capture.problem = CaptureProblem(message: $0.localizedDescription) }
                    )
                    .ignoresSafeArea()
                case .camera:
                    CameraPicker { capture.receive($0, source: .photo) }.ignoresSafeArea()
                case .voiceNote: VoiceModeView(mode: .note)
                case .voiceChat: VoiceModeView(mode: .talk)
                }
            }
            .photosPicker(
                isPresented: $capture.isPickingPhotos, selection: $photoSelection, maxSelectionCount: nil,
                selectionBehavior: .ordered, matching: .images
            )
            .onChange(of: photoSelection) { _, items in
                guard !items.isEmpty else { return }
                photoSelection = []
                Task { await capture.receive(photos: items) }
            }
            .fileImporter(
                isPresented: $capture.isPickingFiles, allowedContentTypes: CaptureReader.supportedTypes, allowsMultipleSelection: true
            ) { result in
                Task { await capture.receive(files: result) }
            }
            .alert("Couldn't add that", item: $capture.problem) { problem in
                if problem.offersSettings {
                    Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    Button("Not now", role: .cancel) {}
                } else {
                    Button("OK") {}
                }
            } message: { Text($0.message) }
    }
}
