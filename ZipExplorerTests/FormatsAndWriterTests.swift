import XCTest
@testable import zipExplorer

final class FormatsAndWriterTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("zx-fw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func fixture(_ name: String, _ ext: String) -> URL {
        Bundle(for: Self.self).url(forResource: name, withExtension: ext)!
    }

    // MARK: Formats

    func testReads7zAndTarGz() throws {
        for (name, ext, format) in [("sample", "7z", "7z"), ("sample", "tar.gz", "tar")] {
            let reader = ArchiveReader(url: fixture(name, ext))
            let listing = try reader.listing()
            XCTAssertEqual(listing.shortFormat, format, ext)
            XCTAssertEqual(Set(listing.entries.filter(\.isRegularFile).map(\.path)), ["src/a.txt", "src/sub/b.txt"], ext)
            let out = tmp.appendingPathComponent(ext)
            XCTAssertEqual(try reader.extract(selection: nil, password: nil, to: out), 2, ext)
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("src/sub/b.txt")), "deep\n", ext)
        }
    }

    func testReadsSingleGzipFileAsOneEntry() throws {
        let reader = ArchiveReader(url: fixture("single.txt", "gz"))
        let entries = try reader.entries()
        XCTAssertEqual(entries.map(\.path), ["single.txt"])
        let dest = tmp.appendingPathComponent("single.txt")
        try reader.extractFile("single.txt", password: nil, to: dest)
        XCTAssertEqual(try String(contentsOf: dest), "hello\n")
    }

    func testRejectsFilesThatAreNotArchives() throws {
        let junk = tmp.appendingPathComponent("notes.txt")
        try "just text".write(to: junk, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try ArchiveReader(url: junk).entries())
    }

    // MARK: Writer

    private func makeSource() throws -> URL {
        let src = tmp.appendingPathComponent("Project")
        try FileManager.default.createDirectory(at: src.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try "top secret".write(to: src.appendingPathComponent("plan.txt"), atomically: true, encoding: .utf8)
        try "nested".write(to: src.appendingPathComponent("docs/readme.md"), atomically: true, encoding: .utf8)
        try "junk".write(to: src.appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)
        return src
    }

    func testCreatesAESZipThatNeedsThePassword() throws {
        let src = try makeSource()
        let zip = tmp.appendingPathComponent("Project.zip")
        let count = try ArchiveWriter.createZip(at: zip, from: [src], password: "hunter2", encryption: .aes256)
        XCTAssertEqual(count, 2)

        let reader = ArchiveReader(url: zip)
        let files = try reader.entries().filter(\.isRegularFile)
        XCTAssertEqual(Set(files.map(\.path)), ["Project/plan.txt", "Project/docs/readme.md"])
        XCTAssertTrue(files.allSatisfy(\.isEncrypted))
        XCTAssertThrowsError(try reader.verify(password: "wrong")) { XCTAssertEqual($0 as? ArchiveError, .wrongPassword) }
        XCTAssertNoThrow(try reader.verify(password: "hunter2"))

        let out = tmp.appendingPathComponent("out")
        try reader.extract(selection: nil, password: "hunter2", to: out)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("Project/plan.txt")), "top secret")
    }

    func testCreatesZipCryptoAndPlainZips() throws {
        let src = try makeSource()
        let zc = tmp.appendingPathComponent("zc.zip")
        try ArchiveWriter.createZip(at: zc, from: [src], password: "pw", encryption: .zipCrypto)
        XCTAssertNoThrow(try ArchiveReader(url: zc).verify(password: "pw"))
        XCTAssertThrowsError(try ArchiveReader(url: zc).verify(password: "nope"))

        let plain = tmp.appendingPathComponent("plain.zip")
        try ArchiveWriter.createZip(at: plain, from: [src.appendingPathComponent("plan.txt")], password: nil, encryption: .none)
        let entries = try ArchiveReader(url: plain).entries()
        XCTAssertEqual(entries.map(\.path), ["plan.txt"])
        XCTAssertFalse(entries[0].isEncrypted)
    }

    func testCancelLeavesNoPartialFile() throws {
        let src = try makeSource()
        let zip = tmp.appendingPathComponent("cancelled.zip")
        XCTAssertThrowsError(try ArchiveWriter.createZip(at: zip, from: [src], password: "pw",
                                                         encryption: .aes256, isCancelled: { true }))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.contains("partial") || $0 == "cancelled.zip" }
        XCTAssertEqual(leftovers, [])
    }
}
