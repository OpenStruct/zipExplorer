import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: ExplorerModel
    @State private var isDropTargeted = false

    var body: some View {
        Group {
            switch model.phase {
            case .empty: DropZone(isTargeted: isDropTargeted)
            case .loading: ProgressView("Reading archive…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .locked: LockedView()
            case .ready: BrowserView()
            case .failed(let message): FailedView(message: message)
            }
        }
        .navigationTitle(model.title)
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
        .sheet(isPresented: $model.showPasswordSheet) { PasswordSheet() }
        .sheet(isPresented: Binding(get: { model.compressSources != nil },
                                    set: { if !$0 { model.compressSources = nil } })) {
            if let sources = model.compressSources { CompressSheet(sources: sources) }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { model.alertMessage != nil }, set: { if !$0 { model.alertMessage = nil } })
        ) { Button("OK") {} } message: { Text(model.alertMessage ?? "") }
    }

    private var subtitle: String {
        guard model.archiveURL != nil, model.phase != .loading else { return "" }
        return [model.formatName.isEmpty ? nil : model.formatName,
                "\(model.totalFiles) files", ExplorerModel.format(model.totalSize),
                model.isEncrypted ? "encrypted" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            if let busy = model.busyMessage {
                ProgressView().controlSize(.small)
                Text(busy).monospacedDigit().foregroundStyle(.secondary)
                Button("Cancel") { model.cancelExtraction() }
            }
            if model.isEncrypted {
                if model.phase == .ready {
                    Button { model.lock() } label: { Label("Lock", systemImage: "lock.open") }
                        .help("Forget the password and lock the archive")
                } else if model.phase == .locked {
                    Button { model.showPasswordSheet = true } label: { Label("Unlock", systemImage: "lock") }
                }
            }
            Button { model.presentCompressPicker() } label: { Label("New Zip", systemImage: "lock.doc") }
                .help("Create a password-protected zip")
                .disabled(model.busyMessage != nil)
            Button { model.presentOpenPanel() } label: { Label("Open", systemImage: "folder") }
                .help("Open an archive")
            Button { model.extractSelected() } label: {
                Label("Extract Selected", systemImage: "square.and.arrow.down")
            }
            .help("Extract the selected items")
            .disabled(!model.canExtract || model.selection.isEmpty)
            Button { model.extractAll() } label: {
                Label("Extract All", systemImage: "archivebox")
            }
            .help("Extract everything into a new folder")
            .disabled(!model.canExtract)
        }
    }

    /// One archive dropped: open it. Anything else (folders, documents, several files): zip them.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for p in providers {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { lock.lock(); urls.append(url); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            guard !urls.isEmpty else { return }
            if urls.count == 1, ContentView.isArchive(urls[0]) {
                model.open(urls[0])
            } else {
                model.compressSources = urls
            }
        }
        return true
    }

    static func isArchive(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return false }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return ExplorerModel.readableTypes.contains { type.conforms(to: $0) }
    }
}

// MARK: - States

private struct DropZone: View {
    @EnvironmentObject private var model: ExplorerModel
    let isTargeted: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.zipper")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
            Text("Drop an archive to open it").font(.title2.weight(.medium))
            Text("zip (including password-protected), 7z, RAR, tar.gz and more.\nDrop files or folders to make a password-protected zip.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button("Open Archive…") { model.presentOpenPanel() }
                    .keyboardShortcut(.defaultAction)
                Button("New Encrypted Zip…") { model.presentCompressPicker() }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary.opacity(0.35))
                .padding(24)
        )
    }
}

private struct LockedView: View {
    @EnvironmentObject private var model: ExplorerModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("This archive is password protected").font(.title3.weight(.medium))
            Text("\(model.totalFiles) files · \(ExplorerModel.format(model.totalSize))")
                .foregroundStyle(.secondary)
            Button("Enter Password…") { model.showPasswordSheet = true }
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FailedView: View {
    @EnvironmentObject private var model: ExplorerModel
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 40)).foregroundStyle(.orange)
            Text(message).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button("Open Another…") { model.presentOpenPanel() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Browser

private struct BrowserView: View {
    @EnvironmentObject private var model: ExplorerModel

    var body: some View {
        HSplitView {
            List(selection: $model.selection) {
                ForEach(model.roots) { NodeRow(node: $0) }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .frame(minWidth: 340, idealWidth: 420)
            .onChange(of: model.selection) { model.refreshPreview() }

            PreviewPane()
                .frame(minWidth: 300, idealWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A row that expands when it's a folder; expansion lives in the model so a lone top
/// folder can start open.
private struct NodeRow: View {
    @EnvironmentObject private var model: ExplorerModel
    let node: TreeNode

    var body: some View {
        if node.isDirectory {
            DisclosureGroup(isExpanded: Binding(
                get: { model.expanded.contains(node.id) },
                set: { if $0 { model.expanded.insert(node.id) } else { model.expanded.remove(node.id) } })
            ) {
                ForEach(node.childList) { NodeRow(node: $0) }
            } label: { row }
        } else {
            row
        }
    }

    private var row: some View {
        EntryRow(node: node)
            .tag(node.id)
            .contextMenu {
                Button("Extract…") {
                    if !model.selection.contains(node.id) { model.selection = [node.id] }
                    model.extractSelected()
                }
            }
    }
}

private struct EntryRow: View {
    let node: TreeNode

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            Text(node.name).lineLimit(1).truncationMode(.middle)
            if node.isEncrypted && !node.isDirectory {
                Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.tertiary)
                    .help("Encrypted")
            }
            Spacer(minLength: 12)
            Text(ExplorerModel.format(node.size))
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private var icon: NSImage {
        if node.isDirectory { return NSWorkspace.shared.icon(for: .folder) }
        let type = UTType(filenameExtension: (node.name as NSString).pathExtension) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }
}

private struct PreviewPane: View {
    @EnvironmentObject private var model: ExplorerModel

    var body: some View {
        if let url = model.previewURL {
            QuickLookView(url: url)
        } else {
            VStack(spacing: 8) {
                if let id = model.selection.first, model.selection.count == 1, let node = model.node(id) {
                    Image(nsImage: NSWorkspace.shared.icon(for: node.isDirectory
                        ? .folder : (UTType(filenameExtension: (node.name as NSString).pathExtension) ?? .data)))
                        .resizable().frame(width: 64, height: 64)
                    Text(node.name).font(.headline).multilineTextAlignment(.center)
                }
                Text(model.previewMessage ?? "Select a file to preview it")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
