import XCTest
@testable import Tolstoy

/// 0.58.0: audiobooks from backup folders, split books joined on the phone.
final class SplitImportTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("split-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testASinglePieceIsNamedPlainly() {
        XCTAssertEqual(SplitImport.partFileMessage, "This is part of a split audiobook. Add the whole folder instead.")
    }

    func testFolderOfPiecesIsDetected() throws {
        let folder = root.appendingPathComponent("Backup", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: folder.appendingPathComponent("Title.m4b.part00"))
        try Data("b".utf8).write(to: folder.appendingPathComponent("Title.m4b.part01"))
        XCTAssertTrue(SplitImport.hasSplitPieces(in: [folder]))
        let plain = root.appendingPathComponent("Plain", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: plain.appendingPathComponent("Walden.m4b"))
        XCTAssertFalse(SplitImport.hasSplitPieces(in: [plain]))
        XCTAssertTrue(SplitImport.hasSplitPieces(in: [folder.appendingPathComponent("Title.m4b.part00")]))
    }

    func testPieceNames() {
        XCTAssertEqual(SplitImport.pieceNumber("Title.m4b.part07"), 7)
        XCTAssertEqual(SplitImport.pieceNumber("Title.m4b.part123"), 123)
        XCTAssertNil(SplitImport.pieceNumber("Title.m4b"))
        XCTAssertEqual(SplitImport.pieceBase("Blown to Bits [B002V8MRVE].m4b.part00"), "Blown to Bits [B002V8MRVE].m4b")
        XCTAssertNil(SplitImport.pieceBase("notes.txt.part00"), "Only audio files are joined.")
    }

    func testAsinKeyAndOutputName() {
        let name = "Blown to Bits: How the New Economics [B002V8MRVE].m4b"
        XCTAssertEqual(SplitImport.asin(in: name), "B002V8MRVE")
        XCTAssertEqual(SplitImport.key(for: name), "asin:B002V8MRVE")
        XCTAssertEqual(SplitImport.key(for: "Walden.m4b"), "name:walden.m4b")
        XCTAssertEqual(SplitImport.outputName(for: name), "Blown to Bits How the New Economics.m4b")
    }

    func testProblems() {
        XCTAssertNil(SplitImport.problem(numbers: [0, 1, 2], sizes: [95, 95, 40]))
        XCTAssertEqual(SplitImport.problem(numbers: [0, 2], sizes: [95, 40]), "piece 01 is missing")
        XCTAssertEqual(SplitImport.problem(numbers: [1, 2], sizes: [95, 40]), "piece 00 is missing")
        XCTAssertNotNil(SplitImport.problem(numbers: [0, 1], sizes: [95, 95]), "A full-size last piece means more may be uploading.")
        XCTAssertNil(SplitImport.problem(numbers: [0, 1], sizes: [0, 0]), "Unknown sizes are checked after the join.")
    }

    func testFindsBooksPiecesInOrderAndCovers() throws {
        let a = root.appendingPathComponent("Book A", isDirectory: true)
        let b = root.appendingPathComponent("Book B", isDirectory: true)
        let c = root.appendingPathComponent("Book C", isDirectory: true)
        for d in [a, b, c] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        // Written out of order, and part10 after part2, to check numeric order.
        for n in [10, 2, 0, 1, 3, 4, 5, 6, 7, 8, 9] {
            try Data(repeating: UInt8(n), count: n == 10 ? 3 : 5).write(to: a.appendingPathComponent(String(format: "A.m4b.part%02d", n)))
        }
        try Data("jpg".utf8).write(to: a.appendingPathComponent("cover.jpg"))
        try Data("single".utf8).write(to: b.appendingPathComponent("B [B000000001].m4b"))
        try Data("x".utf8).write(to: c.appendingPathComponent("C.m4b.part00"))
        try Data("y".utf8).write(to: c.appendingPathComponent("C.m4b.part02"))

        let found = SplitImport.find(in: [root])
        XCTAssertEqual(found.books.map(\.name), ["A.m4b", "B [B000000001].m4b"])
        let bookA = try XCTUnwrap(found.books.first)
        XCTAssertEqual(bookA.pieces.map { SplitImport.pieceNumber($0.lastPathComponent) }, Array(0...10))
        XCTAssertEqual(bookA.cover?.lastPathComponent, "cover.jpg")
        XCTAssertTrue(bookA.joined)
        XCTAssertFalse(found.books[1].joined)
        XCTAssertEqual(found.problems.map(\.name), ["C.m4b"])
    }

    func testJoinIsByteForByteAndLeavesSourceAlone() throws {
        var whole = Data()
        var pieces: [URL] = []
        for n in 0..<3 {
            let bytes = Data((0..<(n == 2 ? 1000 : 4000)).map { UInt8(($0 + n) % 251) })
            whole.append(bytes)
            let url = root.appendingPathComponent(String(format: "T.m4b.part%02d", n))
            try bytes.write(to: url)
            pieces.append(url)
        }
        let before = try pieces.map { try Data(contentsOf: $0) }
        let out = root.appendingPathComponent("T.m4b")
        var last = 0.0
        let written = try SplitImport.join(pieces, into: out, expected: Int64(whole.count)) { last = $0 }
        XCTAssertEqual(written, Int64(whole.count))
        XCTAssertEqual(try Data(contentsOf: out), whole)
        XCTAssertEqual(last, 1, accuracy: 0.0001)
        XCTAssertEqual(try pieces.map { try Data(contentsOf: $0) }, before, "The pieces are only read.")
    }

    func testRecordsRoundTripAndDamagedSetAside() throws {
        let store = BookStore(root: root)
        let map = ["asin:B002V8MRVE": UUID()]
        try store.saveSplitImports(map)
        XCTAssertEqual(store.loadSplitImports(), map)
        try Data("bad".utf8).write(to: store.splitImportsURL)
        XCTAssertTrue(store.loadSplitImports().isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("split-imports.damaged-") })
    }
}
