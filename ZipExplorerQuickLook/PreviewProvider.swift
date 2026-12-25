import Foundation
import QuickLookUI
import UniformTypeIdentifiers

/// Finder spacebar preview for archives: lists what's inside without extracting anything.
/// Reading the listing never needs a password, so encrypted zips preview too.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    static let maxRows = 2000

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let html: String
        do {
            let listing = try ArchiveReader(url: url).listing()
            html = Self.render(name: url.lastPathComponent, listing: listing)
        } catch {
            html = Self.page(title: url.lastPathComponent, subtitle: "Couldn't read this archive",
                             body: "<p class=\"err\">\(Self.esc(error.localizedDescription))</p>")
        }
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 760, height: 560)) { reply in
            reply.stringEncoding = .utf8
            return Data(html.utf8)
        }
    }

    static func render(name: String, listing: ArchiveListing) -> String {
        let files = listing.entries.filter(\.isRegularFile)
        let total = files.reduce(Int64(0)) { $0 + $1.size }
        var parts = [listing.shortFormat, "\(files.count) files", fmt(total)]
        if listing.isEncrypted { parts.append("🔒 encrypted") }

        var rows: [String] = []
        func walk(_ nodes: [TreeNode], depth: Int) {
            for n in nodes {
                guard rows.count < maxRows else { return }
                let icon = n.isDirectory ? "📁" : (n.isEncrypted ? "🔒" : "📄")
                rows.append("<tr><td style=\"padding-left:\(12 + depth * 18)px\"><span class=\"i\">\(icon)</span>\(esc(n.name))</td>"
                    + "<td class=\"s\">\(n.isDirectory ? "\(n.fileCount) \(n.fileCount == 1 ? "item" : "items")" : fmt(n.size))</td></tr>")
                if n.isDirectory { walk(n.childList, depth: depth + 1) }
            }
        }
        walk(ArchiveTree.build(listing.entries), depth: 0)
        let more = listing.entries.count > maxRows
            ? "<p class=\"more\">Showing the first \(maxRows) items. Open in zipExplorer to see everything.</p>" : ""
        return page(title: name, subtitle: parts.joined(separator: " · "),
                    body: "<table>\(rows.joined())</table>\(more)")
    }

    static func page(title: String, subtitle: String, body: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><style>
        :root { color-scheme: light dark; --line: rgba(128,128,128,.18); --soft: rgba(128,128,128,.9); }
        body { margin: 0; font: 13px -apple-system, BlinkMacSystemFont, sans-serif; }
        header { padding: 18px 20px 12px; border-bottom: 1px solid var(--line); position: sticky; top: 0;
                 background: Canvas; }
        h1 { font-size: 17px; margin: 0 0 2px; font-weight: 650; word-break: break-all; }
        .sub { color: var(--soft); }
        table { width: 100%; border-collapse: collapse; }
        tr:nth-child(even) { background: rgba(128,128,128,.06); }
        td { padding: 5px 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 560px; }
        td.s { text-align: right; color: var(--soft); font-variant-numeric: tabular-nums; width: 1%; }
        .i { display: inline-block; width: 22px; }
        .more, .err { padding: 12px 20px; color: var(--soft); }
        </style></head><body>
        <header><h1>\(esc(title))</h1><div class="sub">\(esc(subtitle))</div></header>
        \(body)
        </body></html>
        """
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
}
