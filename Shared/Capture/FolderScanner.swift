import Foundation
import UniformTypeIdentifiers

/// One file found inside a folder someone added.
nonisolated struct FolderPage: Sendable {
    var url: URL
    /// The subfolder it was in, relative to the folder that was added. Empty at the top level.
    var folder: String
    var name: String
    var createdAt: Date?
}

/// Finds every page in the folders someone added, in the order a person would read them:
/// folder by folder, and within a folder by name, so "Page 2" comes before "Page 10".
nonisolated enum FolderScanner {
    /// Enough for years of journals, small enough that a mistaken pick of the home folder stops quickly.
    static let maximumPages = 2_000

    enum Problem: LocalizedError {
        case empty
        case tooMany(Int)

        var errorDescription: String? {
            switch self {
            case .empty: String(localized: "There's nothing in that folder Thoughts can read. Try photos, PDFs or text files.")
            case .tooMany(let count): String(localized: "That folder has \(count) files or more. Add up to \(FolderScanner.maximumPages) at a time.")
            }
        }
    }

    static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false
    }

    /// Call while holding access to `roots`. Loose files picked alongside folders come first.
    static func pages(in roots: [URL]) throws -> [FolderPage] {
        let keys: [URLResourceKey] = [.contentTypeKey, .isRegularFileKey, .creationDateKey, .isHiddenKey]
        var found: [FolderPage] = []
        for root in roots {
            guard isFolder(root) else {
                if let page = page(at: root, base: root.deletingLastPathComponent(), keys: keys) { found.append(page) }
                continue
            }
            let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
            while let url = enumerator?.nextObject() as? URL {
                guard let page = page(at: url, base: root, keys: keys) else { continue }
                found.append(page)
                if found.count > maximumPages { throw Problem.tooMany(maximumPages) }
            }
        }
        guard !found.isEmpty else { throw Problem.empty }
        return found.sorted { lhs, rhs in
            if lhs.folder != rhs.folder { return lhs.folder.localizedStandardCompare(rhs.folder) == .orderedAscending }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func page(at url: URL, base: URL, keys: [URLResourceKey]) -> FolderPage? {
        guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true, values.isHidden != true,
              let type = values.contentType ?? UTType(filenameExtension: url.pathExtension),
              CaptureReader.supportedTypes.contains(where: type.conforms) else { return nil }
        let folder = url.deletingLastPathComponent().path.replacingOccurrences(of: base.path, with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return FolderPage(url: url, folder: folder, name: url.lastPathComponent, createdAt: values.creationDate)
    }
}
