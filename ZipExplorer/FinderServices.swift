import AppKit

/// Finder right-click → Quick Actions / Services:
///   "Open in zipExplorer"      (on archives)
///   "Compress with Password"   (on any files or folders)
/// Declared under NSServices in Info.plist; method names match NSMessage.
final class FinderServices: NSObject {
    @objc func openArchives(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let url = Self.fileURLs(pboard).first else {
            error.pointee = "No archive was selected." as NSString
            return
        }
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            ExplorerModel.shared.open(url)
        }
    }

    @objc func compressFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = Self.fileURLs(pboard)
        guard !urls.isEmpty else {
            error.pointee = "No files were selected." as NSString
            return
        }
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            ExplorerModel.shared.compressSources = urls
        }
    }

    private static func fileURLs(_ pboard: NSPasteboard) -> [URL] {
        (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}
