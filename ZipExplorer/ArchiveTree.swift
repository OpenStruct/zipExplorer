import Foundation

/// A file or folder in the archive, for the outline view.
final class TreeNode: Identifiable, Hashable {
    let id: String            // full archive path
    let name: String
    var isDirectory: Bool
    var size: Int64
    var modified: Date?
    var isEncrypted: Bool
    var childList: [TreeNode] = []

    /// nil for files so the outline shows no disclosure triangle.
    var children: [TreeNode]? { isDirectory ? childList : nil }

    init(id: String, name: String, isDirectory: Bool, size: Int64 = 0,
         modified: Date? = nil, isEncrypted: Bool = false) {
        self.id = id; self.name = name; self.isDirectory = isDirectory
        self.size = size; self.modified = modified; self.isEncrypted = isEncrypted
    }

    static func == (l: TreeNode, r: TreeNode) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var fileCount: Int { isDirectory ? childList.reduce(0) { $0 + $1.fileCount } : 1 }
}

enum ArchiveTree {
    /// Builds the folder tree, filling in folders that the zip only implies through file paths.
    static func build(_ entries: [ArchiveEntry]) -> [TreeNode] {
        let root = TreeNode(id: "", name: "", isDirectory: true)
        var index: [String: TreeNode] = ["": root]

        func folder(_ path: String) -> TreeNode {
            if let n = index[path] {
                n.isDirectory = true
                return n
            }
            let parentPath = (path as NSString).deletingLastPathComponent
            // deletingLastPathComponent always shortens a real path; stop if it ever doesn't.
            let parent = parentPath == path ? root : folder(parentPath)
            let node = TreeNode(id: path, name: (path as NSString).lastPathComponent, isDirectory: true)
            parent.childList.append(node)
            index[path] = node
            return node
        }

        for e in entries {
            if e.isDirectory {
                let n = folder(e.path)
                n.modified = n.modified ?? e.modified
                continue
            }
            guard index[e.path] == nil else { continue } // duplicate names: keep the first
            let parent = folder((e.path as NSString).deletingLastPathComponent)
            let node = TreeNode(id: e.path, name: (e.path as NSString).lastPathComponent,
                                isDirectory: false, size: e.size, modified: e.modified,
                                isEncrypted: e.isEncrypted)
            parent.childList.append(node)
            index[e.path] = node
        }

        finish(root)
        return root.childList
    }

    /// Sorts folders first, then by name, and rolls up folder sizes.
    @discardableResult
    private static func finish(_ node: TreeNode) -> Int64 {
        guard node.isDirectory else { return node.size }
        node.childList.sort {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        node.size = node.childList.reduce(0) { $0 + finish($1) }
        node.isEncrypted = node.childList.contains { $0.isEncrypted }
        return node.size
    }
}
