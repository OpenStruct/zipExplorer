import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class ExplorerModel: ObservableObject {
    static let shared = ExplorerModel()

    enum Phase: Equatable { case empty, loading, locked, ready, failed(String) }

    @Published private(set) var phase: Phase = .empty
    @Published private(set) var archiveURL: URL?
    @Published private(set) var roots: [TreeNode] = []
    @Published private(set) var totalFiles = 0
    @Published private(set) var totalSize: Int64 = 0
    @Published private(set) var isEncrypted = false
    @Published private(set) var formatName = ""
    @Published var selection: Set<String> = []
    @Published var expanded: Set<String> = []

    @Published var showPasswordSheet = false
    @Published private(set) var passwordError: String?
    @Published private(set) var isCheckingPassword = false

    @Published private(set) var previewURL: URL?
    @Published private(set) var previewMessage: String?
    @Published private(set) var busyMessage: String?
    @Published var alertMessage: String?
    /// Files waiting in the "New Encrypted Zip" sheet.
    @Published var compressSources: [URL]?

    private var entries: [ArchiveEntry] = []
    private var password: String?
    private var nodesByID: [String: TreeNode] = [:]
    private var tempDir: URL?
    private var previewTask: Task<Void, Never>?
    private var previewCancel = CancelFlag()
    private var cancelFlag = CancelFlag()

    static let previewLimit: Int64 = 500 * 1024 * 1024

    var title: String { archiveURL?.lastPathComponent ?? "zipExplorer" }
    var canExtract: Bool { phase == .ready && busyMessage == nil }

    // MARK: Opening

    /// Every archive type the app reads (matches CFBundleDocumentTypes in Info.plist).
    static let readableTypes: [UTType] = {
        let ids = ["public.zip-archive", "com.pkware.zip-archive", "org.7-zip.7-zip-archive",
                   "com.rarlab.rar-archive", "public.tar-archive", "org.gnu.gnu-zip-archive",
                   "org.gnu.gnu-zip-tar-archive", "public.bzip2-archive", "org.tukaani.xz-archive",
                   "public.cpio-archive", "public.iso-image", "com.apple.xar-archive"]
        let exts = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "iso", "cpio", "xar", "cab", "lzh"]
        var types = ids.compactMap { UTType($0) }
        for e in exts { if let t = UTType(filenameExtension: e), !types.contains(t) { types.append(t) } }
        return types
    }()

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.readableTypes
        panel.allowsMultipleSelection = false
        panel.message = "Choose an archive: zip, 7z, RAR, tar.gz and more"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    // MARK: Creating

    func presentCompressPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Choose"
        panel.message = "Choose the files and folders to put in a password-protected zip"
        if panel.runModal() == .OK, !panel.urls.isEmpty { compressSources = panel.urls }
    }

    func compress(_ sources: [URL], password: String, encryption: ArchiveWriter.Encryption) {
        guard busyMessage == nil, let first = sources.first else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        panel.directoryURL = first.deletingLastPathComponent()
        panel.nameFieldStringValue = (sources.count == 1 ? first.deletingPathExtension().lastPathComponent : "Archive") + ".zip"
        panel.message = "Save the zip"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        compressSources = nil

        let flag = CancelFlag()
        cancelFlag = flag
        busyMessage = "Compressing…"
        Task {
            let result: Result<Int, Error> = await Task.detached {
                Result {
                    try ArchiveWriter.createZip(at: dest, from: sources, password: password, encryption: encryption,
                                                isCancelled: { flag.isCancelled },
                                                progress: { done, total in
                        let pct = total > 0 ? min(100, Int(Double(done) / Double(total) * 100)) : 100
                        Task { @MainActor in
                            if ExplorerModel.shared.busyMessage != nil { ExplorerModel.shared.busyMessage = "Compressing… \(pct)%" }
                        }
                    })
                }
            }.value
            busyMessage = nil
            switch result {
            case .success: NSWorkspace.shared.activateFileViewerSelecting([dest])
            case .failure(let e as ArchiveError) where e == .cancelled: break
            case .failure(let e): alertMessage = e.localizedDescription
            }
        }
    }

    func open(_ url: URL) {
        closeArchive()
        archiveURL = url
        phase = .loading
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        Task {
            do {
                let listing = try await Task.detached { try ArchiveReader(url: url).listing() }.value
                guard archiveURL == url else { return }
                let list = listing.entries
                if listing.isEncrypted && !listing.isZip {
                    phase = .failed(ArchiveError.unsupportedEncryption(listing.shortFormat).localizedDescription)
                    return
                }
                formatName = listing.shortFormat
                entries = list
                roots = ArchiveTree.build(list)
                indexNodes()
                // Most zips wrap everything in one folder: open it (and any lone subfolder chain).
                var level = roots
                while level.count == 1, let only = level.first, only.isDirectory {
                    expanded.insert(only.id)
                    level = only.childList
                }
                totalFiles = list.filter(\.isRegularFile).count
                totalSize = list.filter(\.isRegularFile).reduce(0) { $0 + $1.size }
                isEncrypted = list.contains(where: \.isEncrypted)
                if isEncrypted {
                    phase = .locked
                    showPasswordSheet = true
                } else {
                    phase = .ready
                }
            } catch {
                guard archiveURL == url else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func closeArchive() {
        cancelPreview()
        password = nil
        entries = []; roots = []; nodesByID = [:]; selection = []; expanded = []
        totalFiles = 0; totalSize = 0; isEncrypted = false; formatName = ""
        previewURL = nil; previewMessage = nil
        passwordError = nil; showPasswordSheet = false
        archiveURL = nil
        phase = .empty
        removeTempDir()
    }

    // MARK: Password

    func submitPassword(_ candidate: String) {
        guard let url = archiveURL, !candidate.isEmpty else { return }
        isCheckingPassword = true
        passwordError = nil
        Task {
            let result: Result<Void, Error> = await Task.detached {
                Result { try ArchiveReader(url: url).verify(password: candidate) }
            }.value
            isCheckingPassword = false
            guard archiveURL == url else { return }
            switch result {
            case .success:
                password = candidate
                showPasswordSheet = false
                phase = .ready
                refreshPreview()
            case .failure(let error):
                passwordError = (error as? ArchiveError) == .wrongPassword
                    ? "Wrong password. Try again." : error.localizedDescription
            }
        }
    }

    func lock() {
        password = nil
        cancelPreview()
        previewURL = nil
        removeTempDir()
        phase = .locked
    }

    // MARK: Preview

    /// Stops a preview mid-decryption; the task deletes whatever it wrote.
    private func cancelPreview() {
        previewCancel.cancel()
        previewTask?.cancel()
    }

    func refreshPreview() {
        cancelPreview()
        previewURL = nil
        previewMessage = nil
        guard phase == .ready, let url = archiveURL else { return }
        guard selection.count == 1, let id = selection.first, let node = nodesByID[id] else {
            if selection.count > 1 { previewMessage = "\(selection.count) items selected" }
            return
        }
        if node.isDirectory {
            previewMessage = "\(node.fileCount) files · \(Self.format(node.size))"
            return
        }
        if node.size > Self.previewLimit {
            previewMessage = "Too large to preview (\(Self.format(node.size))). Extract it instead."
            return
        }
        let root = ensureTempDir()
        let folder = root.appendingPathComponent(UUID().uuidString)
        let dest = folder.appendingPathComponent(node.name)
        let pw = password
        let flag = CancelFlag()
        let limit = Self.previewLimit
        previewCancel = flag
        previewMessage = "Decrypting…"
        previewTask = Task {
            let result: Result<Void, Error> = await Task.detached {
                Result {
                    // No intermediate directories: if lock/close already removed the temp
                    // root, this fails instead of recreating it.
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                    try ArchiveReader(url: url).extractFile(id, password: pw, to: dest,
                                                            maxBytes: limit,
                                                            isCancelled: { flag.isCancelled })
                }
            }.value
            // Locked, closed or reselected while decrypting: don't leave plaintext behind.
            guard !flag.isCancelled, !Task.isCancelled, tempDir == root, selection == [id] else {
                try? FileManager.default.removeItem(at: folder)
                return
            }
            switch result {
            case .success: previewURL = dest; previewMessage = nil
            case .failure(let e): previewMessage = e.localizedDescription
            }
        }
    }

    // MARK: Extraction

    func extractSelected() {
        guard !selection.isEmpty else { return }
        extract(selection: selection)
    }

    func extractAll() { extract(selection: nil) }

    func cancelExtraction() { cancelFlag.cancel() }

    private func extract(selection sel: Set<String>?) {
        guard canExtract, let url = archiveURL else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Extract Here"
        panel.message = sel == nil
            ? "Choose where to put the contents of \(url.lastPathComponent)"
            : "Choose where to put the \(sel!.count) selected item(s)"
        panel.directoryURL = url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let chosen = panel.url else { return }

        // "Extract All" goes into a new folder named after the zip, like Archive Utility.
        let destination = sel == nil
            ? Self.uniqueFolder(named: url.deletingPathExtension().lastPathComponent, in: chosen)
            : chosen
        let pw = password
        let total = sel.map { s in
            entries.filter { $0.isRegularFile && ArchiveReader.relativePath(for: $0.path, selection: s) != nil }
                .reduce(Int64(0)) { $0 + $1.size }
        } ?? totalSize
        let flag = CancelFlag()
        cancelFlag = flag
        busyMessage = "Extracting…"

        Task {
            let result: Result<Int, Error> = await Task.detached {
                Result {
                    try ArchiveReader(url: url).extract(
                        selection: sel, password: pw, to: destination,
                        isCancelled: { flag.isCancelled },
                        progress: { done in
                            let pct = total > 0 ? min(100, Int(Double(done) / Double(total) * 100)) : 100
                            Task { @MainActor in
                                if ExplorerModel.shared.busyMessage != nil {
                                    ExplorerModel.shared.busyMessage = "Extracting… \(pct)%"
                                }
                            }
                        })
                }
            }.value
            busyMessage = nil
            switch result {
            case .success:
                NSWorkspace.shared.activateFileViewerSelecting([sel == nil ? destination : chosen])
            case .failure(let e as ArchiveError) where e == .cancelled:
                break
            case .failure(let e):
                alertMessage = e.localizedDescription
            }
        }
    }

    // MARK: Helpers

    func node(_ id: String) -> TreeNode? { nodesByID[id] }

    private func indexNodes() {
        nodesByID = [:]
        func walk(_ n: TreeNode) { nodesByID[n.id] = n; n.childList.forEach(walk) }
        roots.forEach(walk)
    }

    private func ensureTempDir() -> URL {
        if let t = tempDir { return t }
        let t = FileManager.default.temporaryDirectory
            .appendingPathComponent("zipExplorer-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: t, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        tempDir = t
        return t
    }

    /// Previews are decrypted to a private temp folder; it's wiped on close, lock and quit.
    func removeTempDir() {
        if let t = tempDir { try? FileManager.default.removeItem(at: t) }
        tempDir = nil
    }

    static func uniqueFolder(named base: String, in dir: URL) -> URL {
        var candidate = dir.appendingPathComponent(base)
        var i = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) \(i)")
            i += 1
        }
        return candidate
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}
