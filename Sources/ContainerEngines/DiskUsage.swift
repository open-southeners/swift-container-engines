import Foundation

/// Space and dates of files. Sizes are what is allocated on disk, so a sparse
/// disk image counts only what it holds.
enum DiskUsage {
    /// The size of a file, or of everything in a folder; `nil` when it's missing.
    static func size(of url: URL) -> Int64? {
        guard let first = allocated(url) else { return nil }
        return contents(of: url).reduce(first) { $0 + (allocated($1) ?? 0) }
    }

    /// The newest modification date of the files in a folder.
    static func lastChange(in folder: URL) -> Date? {
        contents(of: folder).compactMap(modificationDate).max()
    }

    static func modificationDate(of url: URL) -> Date? {
        attributes(of: url)?[.modificationDate] as? Date
    }

    /// `nil` for anything but a regular file, symbolic links included.
    static func regularFileLength(of url: URL) -> Int64? {
        guard let attributes = attributes(of: url), attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (attributes[.size] as? NSNumber)?.int64Value
    }

    private static func attributes(of url: URL) -> [FileAttributeKey: Any]? {
        try? FileManager.default.attributesOfItem(atPath: url.path)
    }

    private static func contents(of folder: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        return files?.compactMap { $0 as? URL } ?? []
    }

    private static func allocated(_ url: URL) -> Int64? {
        #if canImport(Darwin)
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isDirectoryKey])
        guard let values else { return nil }
        return Int64(values.totalFileAllocatedSize ?? 0)
        #else
        // Only Apple's runtime is measured this way, and it runs on macOS alone.
        return regularFileLength(of: url) ?? (attributes(of: url) == nil ? nil : 0)
        #endif
    }
}
