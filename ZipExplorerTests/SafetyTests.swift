import XCTest
@testable import zipExplorer

/// Regression tests for the extraction safety rules.
final class SafetyTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("zx-safe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func fixtureCopy(_ name: String) throws -> URL {
        let src = Bundle(for: Self.self).url(forResource: name, withExtension: "zip")!
        let copy = tmp.appendingPathComponent("\(name).zip")
        try FileManager.default.copyItem(at: src, to: copy)
        return copy
    }

    func testExtractNeverOverwritesExistingFilesOrFolders() throws {
        let zip = try fixtureCopy("aes")
        let out = tmp.appendingPathComponent("out")
        // An existing file and an existing *folder* where the archive wants to write files.
        try FileManager.default.createDirectory(at: out.appendingPathComponent("src/a.txt/keep"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: out.appendingPathComponent("src/sub"), withIntermediateDirectories: true)
        try "mine".write(to: out.appendingPathComponent("src/sub/b.txt"), atomically: true, encoding: .utf8)

        try ArchiveReader(url: zip).extract(selection: nil, password: "secret", to: out)

        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("src/a.txt/keep").path))
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("src/sub/b.txt")), "mine")
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("src/a 2.txt")), "hello\n")
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("src/sub/b 2.txt")), "deep\n")
        let leftovers = try FileManager.default.subpathsOfDirectory(atPath: out.path).filter { $0.hasSuffix(".partial") }
        XCTAssertEqual(leftovers, [])
    }

    func testExtractedFilesInheritQuarantine() throws {
        let zip = try fixtureCopy("zipcrypto")
        let flag = Data("0083;676c0000;Safari;".utf8)
        ArchiveReader.applyQuarantine(flag, to: zip)
        XCTAssertEqual(ArchiveReader.quarantine(of: zip), flag)

        let out = tmp.appendingPathComponent("q")
        try ArchiveReader(url: zip).extract(selection: nil, password: "secret", to: out)
        XCTAssertEqual(ArchiveReader.quarantine(of: out.appendingPathComponent("src/a.txt")), flag)
        XCTAssertEqual(ArchiveReader.quarantine(of: out.appendingPathComponent("src/sub/b.txt")), flag)

        let preview = tmp.appendingPathComponent("preview.txt")
        try ArchiveReader(url: zip).extractFile("src/a.txt", password: "secret", to: preview)
        XCTAssertEqual(ArchiveReader.quarantine(of: preview), flag)
    }

    func testNoQuarantineWhenArchiveHasNone() throws {
        let zip = try fixtureCopy("aes")
        let out = tmp.appendingPathComponent("nq")
        try ArchiveReader(url: zip).extract(selection: nil, password: "secret", to: out)
        XCTAssertNil(ArchiveReader.quarantine(of: out.appendingPathComponent("src/a.txt")))
    }

    func testPreviewStopsAtActualByteLimit() throws {
        let zip = try fixtureCopy("aes")
        let dest = tmp.appendingPathComponent("big.txt")
        XCTAssertThrowsError(try ArchiveReader(url: zip).extractFile("src/a.txt", password: "secret", to: dest, maxBytes: 3)) {
            XCTAssertEqual($0 as? ArchiveError, .tooLarge(3))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.hasSuffix(".partial") }
        XCTAssertEqual(leftovers, [])
    }

    func testPreviewCancellationLeavesNothing() throws {
        let zip = try fixtureCopy("aes")
        let dest = tmp.appendingPathComponent("cancel.txt")
        XCTAssertThrowsError(try ArchiveReader(url: zip).extractFile("src/a.txt", password: "secret", to: dest, isCancelled: { true }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
    }

    func testNormalizeByComponents() {
        XCTAssertEqual(ArchiveReader.normalize("/./a//b/./c/"), "a/b/c")
        XCTAssertEqual(ArchiveReader.normalize("..\\evil\\x.txt"), "../evil/x.txt")
        XCTAssertEqual(ArchiveReader.normalize("./"), "")
        XCTAssertEqual(ArchiveReader.normalize("././././"), "")
        XCTAssertNil(ArchiveReader.safeURL("../evil/x.txt", in: tmp))
        XCTAssertNil(ArchiveReader.safeURL("a/../../x", in: tmp))
    }

    func testTreeHandlesOddPaths() {
        let odd = ["..", "../x", "a/../b", "."].map {
            ArchiveEntry(path: ArchiveReader.normalize($0), size: 1, isDirectory: false, isRegularFile: true, isEncrypted: false, modified: nil)
        }.filter { !$0.path.isEmpty }
        let roots = ArchiveTree.build(odd)
        XCTAssertFalse(roots.isEmpty)
    }
}
