import XCTest
@testable import Tolstoy

/// 0.68.0: finding ebooks and PDFs in the reader's folder that aren't in Tolstoy yet. Names only.
final class FolderScannerTests: XCTestCase {
    func testListsEbooksAndPDFsTwoLevelsDownAndSkipsHiddenFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("Russian/Gogol"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        for path in ["The Overcoat.epub", "Russian/Notes from Underground.pdf", "Russian/Gogol/Taras Bulba.epub",
                     "notes.txt", ".hidden/Secret.pdf", "Russian/.Fathers and Sons.pdf.icloud"] {
            fm.createFile(atPath: root.appendingPathComponent(path).path, contents: Data("x".utf8))
        }
        let names = FolderScanner.documents(under: root).map { FolderScanner.title(of: $0) }
        XCTAssertEqual(Set(names), ["The Overcoat", "Notes from Underground", "Taras Bulba", "Fathers and Sons"])
    }

    func testDeeperThanTwoLevelsIsLeftOut() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a/b/c"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root.appendingPathComponent("a/b/c/Deep.pdf").path, contents: Data())
        XCTAssertTrue(FolderScanner.documents(under: root).isEmpty)
    }

    func testICloudPlaceholderStandsForTheRealFile() {
        let url = URL(fileURLWithPath: "/x/.War_and_Peace.epub.icloud")
        XCTAssertEqual(FolderScanner.realURL(url).lastPathComponent, "War_and_Peace.epub")
        XCTAssertEqual(FolderScanner.title(of: url), "War and Peace")
    }
}
