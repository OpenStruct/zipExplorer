import Foundation

/// Creates zip files, optionally password protected, through the system libarchive.
struct ArchiveWriter {
    enum Encryption: String, CaseIterable, Identifiable {
        case aes256, zipCrypto, none
        var id: String { rawValue }
        var label: String {
            switch self {
            case .aes256: return "AES-256 (recommended)"
            case .zipCrypto: return "ZipCrypto (opens in older apps, weak)"
            case .none: return "No password"
            }
        }
        var libarchiveOption: String? {
            switch self {
            case .aes256: return "zip:encryption=aes256"
            case .zipCrypto: return "zip:encryption=zipcrypt"
            case .none: return nil
            }
        }
    }

    /// Names that never belong in a shared archive.
    static let skippedNames: Set<String> = [".DS_Store", "__MACOSX", ".Spotlight-V100", ".Trashes"]

    struct Item { let source: URL; let path: String; let isDirectory: Bool; let size: Int64; let modified: Date? }

    /// Expands files and folders into archive items. Each top-level item keeps its own name.
    static func plan(_ sources: [URL]) throws -> [Item] {
        var items: [Item] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        func item(_ url: URL, _ path: String) -> Item? {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { return nil }
            if v.isDirectory == true { return Item(source: url, path: path, isDirectory: true, size: 0, modified: v.contentModificationDate) }
            if v.isRegularFile == true {
                return Item(source: url, path: path, isDirectory: false, size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate)
            }
            return nil
        }
        for src in sources {
            let base = src.lastPathComponent
            guard let top = item(src, base) else { continue }
            items.append(top)
            guard top.isDirectory else { continue }
            let root = src.standardizedFileURL.resolvingSymlinksInPath().path
            let e = FileManager.default.enumerator(at: src, includingPropertiesForKeys: keys, options: [])
            while let url = e?.nextObject() as? URL {
                if skippedNames.contains(url.lastPathComponent) {
                    if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { e?.skipDescendants() }
                    continue
                }
                let full = url.standardizedFileURL.resolvingSymlinksInPath().path
                guard full.hasPrefix(root + "/") else { continue }
                if let i = item(url, base + "/" + full.dropFirst(root.count + 1)) { items.append(i) }
            }
        }
        return items
    }

    /// Writes `sources` into a new zip at `destination`. Returns the number of files added.
    @discardableResult
    static func createZip(at destination: URL, from sources: [URL], password: String?,
                          encryption: Encryption,
                          isCancelled: () -> Bool = { false },
                          progress: (Int64, Int64) -> Void = { _, _ in }) throws -> Int {
        let items = try plan(sources)
        let total = items.reduce(Int64(0)) { $0 + $1.size }
        let partial = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).partial")

        guard let a = archive_write_new() else { throw ArchiveError.readFailed("Out of memory.") }
        var closed = false
        defer { if !closed { archive_write_free(a) } }
        archive_write_set_format_zip(a)
        let usePassword = encryption != .none && !(password ?? "").isEmpty
        if usePassword, let opt = encryption.libarchiveOption {
            guard archive_write_set_options(a, opt) == ARCHIVE_OK else { throw writeError(a) }
            guard password!.withCString({ archive_write_set_passphrase(a, $0) }) == ARCHIVE_OK else { throw writeError(a) }
        }
        guard partial.withUnsafeFileSystemRepresentation({ archive_write_open_filename(a, $0) }) == ARCHIVE_OK else {
            throw writeError(a)
        }

        var files = 0
        var done: Int64 = 0
        let bufferSize = 256 * 1024

        do {
            for item in items {
                if isCancelled() { throw ArchiveError.cancelled }
                guard let entry = archive_entry_new() else { throw ArchiveError.readFailed("Out of memory.") }
                defer { archive_entry_free(entry) }
                archive_entry_set_pathname_utf8(entry, item.isDirectory ? item.path + "/" : item.path)
                archive_entry_set_filetype(entry, UInt32(item.isDirectory ? AE_IFDIR : AE_IFREG))
                archive_entry_set_perm(entry, item.isDirectory ? 0o755 : 0o644)
                archive_entry_set_size(entry, item.isDirectory ? 0 : item.size)
                if let m = item.modified { archive_entry_set_mtime(entry, time_t(m.timeIntervalSince1970), 0) }
                guard archive_write_header(a, entry) >= ARCHIVE_WARN else { throw writeError(a) }

                if !item.isDirectory {
                    guard let h = try? FileHandle(forReadingFrom: item.source) else {
                        throw ArchiveError.readFailed("Can't read \(item.source.lastPathComponent).")
                    }
                    defer { try? h.close() }
                    while true {
                        if isCancelled() { throw ArchiveError.cancelled }
                        guard let data = try h.read(upToCount: bufferSize), !data.isEmpty else { break }
                        let n = data.withUnsafeBytes { archive_write_data(a, $0.baseAddress, data.count) }
                        guard n >= 0 else { throw writeError(a) }
                        done += Int64(data.count)
                        progress(done, total)
                    }
                    files += 1
                }
                guard archive_write_finish_entry(a) >= ARCHIVE_WARN else { throw writeError(a) }
            }
            guard archive_write_close(a) == ARCHIVE_OK else { throw writeError(a) }
            archive_write_free(a); closed = true
            _ = try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: partial, to: destination)
        } catch {
            if !closed { archive_write_free(a); closed = true }
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        return files
    }

    private static func writeError(_ a: OpaquePointer) -> ArchiveError {
        .readFailed(archive_error_string(a).map { String(cString: $0) } ?? "Couldn't write the zip.")
    }
}
