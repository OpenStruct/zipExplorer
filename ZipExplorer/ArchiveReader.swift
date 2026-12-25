import Foundation

struct ArchiveEntry: Hashable {
    let path: String          // normalized: no leading "/", no trailing "/"
    let size: Int64
    let isDirectory: Bool
    let isRegularFile: Bool
    let isEncrypted: Bool
    let modified: Date?
}

enum ArchiveError: LocalizedError, Equatable {
    case cannotOpen(String)
    case readFailed(String)
    case wrongPassword
    case passwordRequired
    case entryNotFound(String)
    case unsupportedEncryption(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .cannotOpen(let m): return "Couldn't open the archive. \(m)"
        case .readFailed(let m): return "Couldn't read the archive. \(m)"
        case .wrongPassword: return "That password is incorrect."
        case .passwordRequired: return "This archive needs a password."
        case .entryNotFound(let p): return "\(p) isn't in the archive."
        case .unsupportedEncryption(let f):
            return "This \(f) archive is password protected. zipExplorer can open encrypted zip files, but not encrypted \(f) archives yet."
        case .cancelled: return "Cancelled."
        }
    }
}

struct ArchiveListing {
    let entries: [ArchiveEntry]
    /// libarchive's name for the format, e.g. "ZIP 2.0 (deflation)", "7-Zip", "GNU tar format".
    let format: String
    var isZip: Bool { format.lowercased().contains("zip") && !format.contains("7-Zip") }
    var isEncrypted: Bool { entries.contains(where: \.isEncrypted) }

    /// Short name for messages: "zip", "7z", "RAR", "tar", ...
    var shortFormat: String {
        let f = format.lowercased()
        if f.contains("7-zip") { return "7z" }
        if f.contains("rar") { return "RAR" }
        if f.contains("zip") { return "zip" }
        if f.contains("tar") || f.contains("pax") || f.contains("ustar") { return "tar" }
        if f.contains("iso") { return "ISO" }
        if f.contains("raw") { return "compressed" }
        return format
    }
}

/// Reads archives through the system libarchive: zip (plain, ZipCrypto and WinZip AES),
/// 7z, RAR, tar (.tar.gz/.tgz/.tar.bz2/.tar.xz), ISO, cpio, and single .gz/.bz2/.xz files.
/// Every operation opens the file fresh, so instances are cheap and thread-safe to use
/// from one task at a time.
struct ArchiveReader {
    let url: URL

    // MARK: Listing

    func entries() throws -> [ArchiveEntry] { try listing().entries }

    func listing() throws -> ArchiveListing {
        try withArchive(password: nil) { a in
            var result: [ArchiveEntry] = []
            try forEachEntry(a) { entry in
                result.append(entry)
                archive_read_data_skip(a)
                return true
            }
            let format = archive_format_name(a).map { String(cString: $0) } ?? "archive"
            return ArchiveListing(entries: result, format: format)
        }
    }

    // MARK: Password

    /// Confirms `password` by fully decrypting the smallest encrypted file
    /// (a full read also checks the CRC, which catches ZipCrypto's 1-in-256 false positives).
    func verify(password: String) throws {
        let all = try entries()
        guard let target = all.filter({ $0.isEncrypted && $0.isRegularFile })
            .min(by: { $0.size < $1.size }) else { return }
        try withArchive(password: password) { a in
            var found = false
            try forEachEntry(a) { entry in
                guard entry.path == target.path else { archive_read_data_skip(a); return true }
                found = true
                try drain(a) { _ in }
                return false
            }
            if !found { throw ArchiveError.entryNotFound(target.path) }
        }
    }

    // MARK: Extraction

    /// Extracts one file to `destinationFile`.
    func extractFile(_ path: String, password: String?, to destinationFile: URL) throws {
        try withArchive(password: password) { a in
            var found = false
            try forEachEntry(a) { entry in
                guard entry.path == path, entry.isRegularFile else { archive_read_data_skip(a); return true }
                found = true
                try write(a, to: destinationFile)
                return false
            }
            if !found { throw ArchiveError.entryNotFound(path) }
        }
    }

    /// Extracts the selected paths (files or folders, with everything under them) into
    /// `destination`. Each selection lands at the top of `destination`. Pass nil to extract
    /// everything with its full structure. Returns the number of files written.
    @discardableResult
    func extract(selection: Set<String>?, password: String?, to destination: URL,
                 isCancelled: () -> Bool = { false },
                 progress: (Int64) -> Void = { _ in }) throws -> Int {
        let root = destination.standardizedFileURL
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var written = 0
        var bytes: Int64 = 0

        try withArchive(password: password) { a in
            try forEachEntry(a) { entry in
                if isCancelled() { throw ArchiveError.cancelled }
                guard let relative = Self.relativePath(for: entry.path, selection: selection),
                      let target = Self.safeURL(relative, in: root) else {
                    archive_read_data_skip(a); return true
                }
                if entry.isDirectory {
                    try fm.createDirectory(at: target, withIntermediateDirectories: true)
                    archive_read_data_skip(a)
                } else if entry.isRegularFile {
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try write(a, to: target)
                    if let m = entry.modified {
                        try? fm.setAttributes([.modificationDate: m], ofItemAtPath: target.path)
                    }
                    written += 1
                    bytes += entry.size
                    progress(bytes)
                } else {
                    archive_read_data_skip(a) // symlinks and devices are never written
                }
                return true
            }
        }
        return written
    }

    // MARK: Path rules

    /// Maps an archive path to the path it gets inside the destination, or nil if it isn't selected.
    static func relativePath(for path: String, selection: Set<String>?) -> String? {
        guard let selection else { return path }
        // Outermost selection wins, so a file picked along with its folder stays inside it.
        for sel in selection.sorted(by: { $0.count < $1.count }) where path == sel || path.hasPrefix(sel + "/") {
            let parent = (sel as NSString).deletingLastPathComponent
            return parent.isEmpty ? path : String(path.dropFirst(parent.count + 1))
        }
        return nil
    }

    /// Resolves `relative` under `root`, refusing anything that would escape it.
    static func safeURL(_ relative: String, in root: URL) -> URL? {
        let parts = relative.split(separator: "/").filter { $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        let url = parts.reduce(root) { $0.appendingPathComponent(String($1)) }.standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { return nil }
        return url
    }

    static func normalize(_ raw: String) -> String {
        var p = raw.replacingOccurrences(of: "\\", with: "/")
        while p.hasPrefix("/") { p.removeFirst() }
        while p.hasPrefix("./") { p.removeFirst(2) }
        while p.hasSuffix("/") { p.removeLast() }
        return p
    }

    // MARK: libarchive plumbing

    /// Opens the file with every archive format; if none matches, retries as a single
    /// compressed file (raw), which is how plain .gz/.bz2/.xz files are read.
    private func withArchive<T>(password: String?, _ body: (OpaquePointer) throws -> T) throws -> T {
        do {
            return try withArchive(password: password, raw: false, body)
        } catch ArchiveError.cannotOpen(let m) where m.lowercased().contains("unrecognized archive format") {
            return try withArchive(password: password, raw: true, body)
        }
    }

    private func withArchive<T>(password: String?, raw: Bool, _ body: (OpaquePointer) throws -> T) throws -> T {
        guard let a = archive_read_new() else { throw ArchiveError.cannotOpen("Out of memory.") }
        defer { archive_read_free(a) }
        archive_read_support_filter_all(a)
        if raw {
            archive_read_support_format_raw(a)
        } else {
            // Real archive formats only: libarchive's "all" also includes mtree, which
            // misreads plain text (e.g. inside a .txt.gz) as a file listing.
            for enable in [archive_read_support_format_zip, archive_read_support_format_7zip,
                           archive_read_support_format_rar, archive_read_support_format_rar5,
                           archive_read_support_format_tar, archive_read_support_format_cpio,
                           archive_read_support_format_iso9660, archive_read_support_format_xar,
                           archive_read_support_format_cab, archive_read_support_format_lha,
                           archive_read_support_format_ar] {
                _ = enable(a)
            }
        }
        if let password, !password.isEmpty {
            _ = password.withCString { archive_read_add_passphrase(a, $0) }
        }
        let rc = url.withUnsafeFileSystemRepresentation { archive_read_open_filename(a, $0, 64 * 1024) }
        guard rc == ARCHIVE_OK else { throw ArchiveError.cannotOpen(Self.message(a)) }
        // Raw mode accepts anything; only keep it when a compression filter was actually found.
        if raw, let f = archive_filter_name(a, 0).map({ String(cString: $0) }), f == "none" {
            throw ArchiveError.cannotOpen("This file isn't an archive zipExplorer can read.")
        }
        return try body(a)
    }

    /// Name for the single entry of a raw compressed file: "report.txt.gz" -> "report.txt".
    var rawEntryName: String {
        let name = url.deletingPathExtension().lastPathComponent
        return name.isEmpty ? "data" : name
    }

    /// Calls `body` for each entry; `body` returns false to stop.
    private func forEachEntry(_ a: OpaquePointer, _ body: (ArchiveEntry) throws -> Bool) throws {
        var entryPtr: OpaquePointer?
        while true {
            let rc = archive_read_next_header(a, &entryPtr)
            if rc == ARCHIVE_EOF { return }
            if rc < ARCHIVE_WARN { throw Self.error(a) }
            guard let e = entryPtr else { return }
            var rawPath = archive_entry_pathname_utf8(e).map { String(cString: $0) }
                ?? archive_entry_pathname(e).map { String(cString: $0) } ?? ""
            let isRawFormat = archive_format_name(a).map { String(cString: $0) } == "raw"
            if isRawFormat { rawPath = rawEntryName }
            let type = Int32(archive_entry_filetype(e)) & AE_IFMT
            let isDir = type == AE_IFDIR || rawPath.hasSuffix("/")
            let path = Self.normalize(rawPath)
            if path.isEmpty { archive_read_data_skip(a); continue }
            let mtime = archive_entry_mtime(e)
            let entry = ArchiveEntry(
                path: path,
                size: max(0, archive_entry_size(e)),
                isDirectory: isDir,
                isRegularFile: !isDir && (type == AE_IFREG || isRawFormat),
                isEncrypted: archive_entry_is_encrypted(e) != 0,
                modified: mtime > 0 ? Date(timeIntervalSince1970: TimeInterval(mtime)) : nil)
            if try !body(entry) { return }
        }
    }

    private func drain(_ a: OpaquePointer, _ sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        let size = 256 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            let n = archive_read_data(a, buffer, size)
            if n == 0 { return }
            if n < 0 { throw Self.error(a) }
            try sink(UnsafeRawBufferPointer(start: buffer, count: n))
        }
    }

    private func write(_ a: OpaquePointer, to file: URL) throws {
        let partial = file.appendingPathExtension("partial")
        FileManager.default.createFile(atPath: partial.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: partial) else {
            throw ArchiveError.readFailed("Can't write \(file.lastPathComponent).")
        }
        do {
            try drain(a) { try handle.write(contentsOf: Data($0)) }
            try handle.close()
            _ = try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: partial, to: file)
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }

    private static func message(_ a: OpaquePointer) -> String {
        archive_error_string(a).map { String(cString: $0) } ?? "Unknown error."
    }

    private static func error(_ a: OpaquePointer) -> ArchiveError {
        let m = message(a)
        let lower = m.lowercased()
        if lower.contains("incorrect passphrase") { return .wrongPassword }
        if lower.contains("passphrase required") { return .passwordRequired }
        if lower.contains("encrypt") && (lower.contains("unsupported") || lower.contains("not supported")) {
            return .unsupportedEncryption(lower.contains("rar") ? "RAR" : lower.contains("7") ? "7z" : "")
        }
        return .readFailed(m)
    }
}
