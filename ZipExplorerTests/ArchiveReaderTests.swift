import XCTest
@testable import zipExplorer

final class ArchiveReaderTests: XCTestCase {
    private var out: URL!

    override func setUpWithError() throws {
        out = FileManager.default.temporaryDirectory.appendingPathComponent("zx-tests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: out)
    }

    private func fixture(_ name: String) -> ArchiveReader {
        let url = Bundle(for: Self.self).url(forResource: name, withExtension: "zip")!
        return ArchiveReader(url: url)
    }

    func testListsEncryptedEntriesWithoutPassword() throws {
        for name in ["zipcrypto", "aes"] {
            let files = try fixture(name).entries().filter(\.isRegularFile)
            XCTAssertEqual(Set(files.map(\.path)), ["src/a.txt", "src/sub/b.txt"], name)
            XCTAssertTrue(files.allSatisfy(\.isEncrypted), name)
        }
    }

    func testVerifyAcceptsRightPasswordAndRejectsWrongOne() throws {
        for name in ["zipcrypto", "aes"] {
            XCTAssertNoThrow(try fixture(name).verify(password: "secret"), name)
            XCTAssertThrowsError(try fixture(name).verify(password: "nope"), name) { error in
                XCTAssertEqual(error as? ArchiveError, .wrongPassword, name)
            }
        }
    }

    func testExtractAllDecryptsContents() throws {
        for name in ["zipcrypto", "aes"] {
            let dest = out.appendingPathComponent(name)
            let count = try fixture(name).extract(selection: nil, password: "secret", to: dest)
            XCTAssertEqual(count, 2)
            XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("src/sub/b.txt")), "deep\n")
            XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("src/a.txt")), "hello\n")
        }
    }

    func testExtractSelectionLandsAtTopOfDestination() throws {
        try fixture("aes").extract(selection: ["src/sub"], password: "secret", to: out)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("sub/b.txt")), "deep\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.appendingPathComponent("src").path))
    }

    func testExtractSingleFileForPreview() throws {
        let dest = out.appendingPathComponent("a.txt")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try fixture("zipcrypto").extractFile("src/a.txt", password: "secret", to: dest)
        XCTAssertEqual(try String(contentsOf: dest), "hello\n")
    }

    func testRefusesPathsThatEscapeDestination() throws {
        let dest = out.appendingPathComponent("inner")
        let count = try fixture("evil").extract(selection: nil, password: nil, to: dest)
        XCTAssertEqual(count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.appendingPathComponent("evil.txt").path))
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("ok/good.txt")), "good")
    }

    func testTreeSynthesizesMissingFolders() throws {
        // aes.zip has no explicit folder entries.
        let roots = ArchiveTree.build(try fixture("aes").entries())
        XCTAssertEqual(roots.map(\.name), ["src"])
        XCTAssertEqual(roots[0].children?.map(\.name), ["sub", "a.txt"])
        XCTAssertEqual(roots[0].size, 11)
        XCTAssertEqual(roots[0].fileCount, 2)
    }
}
