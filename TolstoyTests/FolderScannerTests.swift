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

    /// 0.74.1: four levels down (Books/Author/Title/book.epub), not further.
    func testFourLevelsDownIsFoundButNotFive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a/b/c/d/e"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root.appendingPathComponent("a/b/c/Deep.pdf").path, contents: Data())
        FileManager.default.createFile(atPath: root.appendingPathComponent("a/b/c/d/e/Deeper.pdf").path, contents: Data())
        XCTAssertEqual(FolderScanner.documents(under: root).map { FolderScanner.title(of: $0) }, ["Deep"])
    }

    func testICloudPlaceholderStandsForTheRealFile() {
        let url = URL(fileURLWithPath: "/x/.War_and_Peace.epub.icloud")
        XCTAssertEqual(FolderScanner.realURL(url).lastPathComponent, "War_and_Peace.epub")
        XCTAssertEqual(FolderScanner.title(of: url), "War and Peace")
    }

    func testBackupTagsAndCopyNumbersAreNotPartOfTheTitle() {
        XCTAssertEqual(FolderScanner.title(of: URL(fileURLWithPath: "/x/Thinking, Fast and Slow [B005TKKCWC] (4).pdf")),
                       "Thinking, Fast and Slow")
        XCTAssertEqual(FolderScanner.title(of: URL(fileURLWithPath: "/x/Dune (Unabridged).pdf")), "Dune")
        XCTAssertEqual(FolderScanner.title(of: URL(fileURLWithPath: "/x/1984.pdf")), "1984", "a title that is a number stays")
    }

    func testChapterNumbersAreDroppedForShow() {
        XCTAssertEqual(TitleText.chapter("00 - Zarathustra's Prologue"), "Zarathustra's Prologue")
        XCTAssertEqual(TitleText.chapter("Track 3: Morning"), "Morning")
        XCTAssertEqual(TitleText.chapter("03. The Gift"), "The Gift")
        XCTAssertEqual(TitleText.chapter("12"), "12")
        XCTAssertEqual(TitleText.chapter("Chapter One"), "Chapter One")
        XCTAssertEqual(TitleText.main("Thus Spake Zarathustra: A Book for All and None"), "Thus Spake Zarathustra")
    }

    func testCompanionPDFsMatchTheirAudiobookWhateverThePunctuation() {
        XCTAssertTrue(FolderScanner.sameBook("The Yes Brain How to Cultivate Courage Curiosity and Resilience in Your Child",
                                             "The Yes Brain: How to Cultivate Courage, Curiosity, and Resilience in Your Child"))
        XCTAssertTrue(FolderScanner.sameBook("The World in 2050 How to Think About the Future",
                                             "The World in 2050: How to Think About the Future"))
        XCTAssertTrue(FolderScanner.sameBook("The Weekend Millionaire's Real Estate Investing Program How to Get Rich in Your Spare Time",
                                             "The Weekend Millionaire's Real Estate Investing Program: How to Get Rich in Your Spare Time"))
        XCTAssertTrue(FolderScanner.sameBook("Thus Spake Zarathustra: A Book for All and None", "Thus Spake Zarathustra"))
    }

    func testDifferentBooksStayDifferent() {
        XCTAssertFalse(FolderScanner.sameBook("Dune", "Dune Messiah"))
        XCTAssertFalse(FolderScanner.sameBook("War and Peace", "War and Peace and the Novel"))
        XCTAssertFalse(FolderScanner.sameBook("The Yes Brain", "The Whole-Brain Child"))
    }
}
