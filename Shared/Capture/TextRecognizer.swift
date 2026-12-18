import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Reads printed and handwritten text from images, on the device.
nonisolated enum TextRecognizer {
    static func text(in imageData: Data) async throws -> String {
        try await PageReader.read(imageData).text
    }
}

/// A file on its way to becoming a note.
nonisolated struct CapturedFile: Identifiable, Sendable {
    let id = UUID()
    var filename: String
    var typeIdentifier: String
    var data: Data

    var type: UTType { UTType(typeIdentifier) ?? .data }
}

/// Everything picked up in one go, before it is read and saved.
nonisolated struct CaptureBatch: Identifiable, Sendable {
    let id = UUID()
    var source: NoteSource
    var files: [CapturedFile]
}

nonisolated enum CaptureReader {
    enum ReadError: LocalizedError {
        case unsupported(String)
        case tooLarge(String)
        case locked(String)

        var errorDescription: String? {
            switch self {
            case .unsupported(let name): String(localized: "“\(name)” isn't a type Thoughts can read. Try a PDF, image, text or RTF file.")
            case .tooLarge(let name): String(localized: "“\(name)” is larger than 50 MB. Try a smaller file.")
            case .locked(let name): String(localized: "“\(name)” is locked with a password. Unlock it and add it again.")
            }
        }
    }

    static let supportedTypes: [UTType] = [.pdf, .image, .plainText, .rtf, .text]
    private static let maximumSize = 50_000_000

    /// Copies a picked file out of its provider's sandbox.
    static func load(_ url: URL) throws -> CapturedFile {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }

        let values = try url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
        let name = url.lastPathComponent
        let type = values.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data
        guard supportedTypes.contains(where: type.conforms) else { throw ReadError.unsupported(name) }
        guard (values.fileSize ?? 0) <= maximumSize else { throw ReadError.tooLarge(name) }

        var result: Result<Data, Error>?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, error: &coordinationError) { readable in
            result = Result { try Data(contentsOf: readable) }
        }
        if let coordinationError { throw coordinationError }
        guard let data = try result?.get() else { throw CocoaError(.fileReadUnknown) }
        return CapturedFile(filename: name, typeIdentifier: type.identifier, data: data)
    }

    static func text(from file: CapturedFile) async throws -> String {
        if file.type.conforms(to: .image) { return try await TextRecognizer.text(in: file.data) }
        if file.type.conforms(to: .pdf) { return try await pdfText(file) }
        if file.type.conforms(to: .rtf) {
            return try NSAttributedString(
                data: file.data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil
            ).string
        }
        if file.type.conforms(to: .text) {
            if let text = String(data: file.data, encoding: .utf8) ?? String(data: file.data, encoding: .utf16) { return text }
            return String(decoding: file.data, as: UTF8.self)
        }
        throw ReadError.unsupported(file.filename)
    }

    /// Uses the PDF's own text where a page has it, and reads scanned pages as images.
    private static func pdfText(_ file: CapturedFile) async throws -> String {
        guard let document = PDFDocument(data: file.data) else { throw ReadError.unsupported(file.filename) }
        guard !document.isLocked else { throw ReadError.locked(file.filename) }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !embedded.isEmpty {
                pages.append(embedded)
                continue
            }
            let bounds = page.bounds(for: .mediaBox)
            let scale = min(2200 / max(bounds.width, bounds.height, 1), 3)
            let image = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
            if let data = image.jpegData(compressionQuality: 0.9) {
                pages.append(try await TextRecognizer.text(in: data))
            }
        }
        return pages.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

nonisolated enum Thumbnail {
    /// Decodes a small version without loading the full image into memory.
    static func make(from data: Data, type: UTType, maxPixels: CGFloat) -> PlatformImage? {
        if type.conforms(to: .pdf) {
            guard let page = PDFDocument(data: data)?.page(at: 0) else { return nil }
            let bounds = page.bounds(for: .cropBox)
            let scale = maxPixels / max(bounds.width, bounds.height, 1)
            return page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .cropBox)
        }
        guard type.conforms(to: .image), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { PlatformImage(cgImage: $0) }
    }
}
