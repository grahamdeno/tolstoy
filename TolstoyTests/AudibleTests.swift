import XCTest
@testable import Tolstoy

final class AudibleTests: XCTestCase {
    func testCSVHandlesQuotesAndCommas() {
        let rows = CSV.rows("\u{FEFF}Title,Author\n\"War and Peace, Vol 1\",\"Tolstoy, Leo\"\nMeditations,Marcus Aurelius\n")
        XCTAssertEqual(rows, [["Title", "Author"], ["War and Peace, Vol 1", "Tolstoy, Leo"], ["Meditations", "Marcus Aurelius"]])
    }

    func testLibraryAndListeningAreJoinedByASIN() {
        let library = "Product Name,Author,ASIN\nAnna Karenina,Leo Tolstoy,B001\nWalden,Henry David Thoreau,B002\n"
        let listening = "Start Date,ASIN,Event Duration Milliseconds\n2026-12-12 20:00:00,B001,3600000\n2026-12-13 21:00:00,B001,1800000\n"
        let data = AudibleImport.parse([("Audible.Library/Library.csv", library), ("Audible.Listening/Listening.csv", listening)])
        let anna = data.titles.first { $0.asin == "B001" }
        XCTAssertEqual(anna?.title, "Anna Karenina")
        XCTAssertEqual(anna?.listened ?? 0, 5400, accuracy: 0.1)
        XCTAssertEqual(data.days["2026-12-12"] ?? 0, 3600, accuracy: 0.1)
        XCTAssertEqual(data.titles.count, 2)
    }

    func testDurations() {
        XCTAssertEqual(AudibleImport.seconds("01:15:20", milliseconds: false), 4520)
        XCTAssertEqual(AudibleImport.seconds("75 min", milliseconds: false), 4500)
        XCTAssertEqual(AudibleImport.seconds("4,520,000", milliseconds: true), 4520)
    }

    func testTitleOnlyRowsJoinTheirASINAndNonBookTablesAreSkipped() {
        let library = "Product Name,Author,ASIN\nAnna Karenina,Leo Tolstoy,B001\n"
        let listening = "Start Date,Title,Event Duration (ms)\n2026-12-12 20:00:00 UTC,Anna Karenina,3600000\n"
        let devices = "Device Name,Registered\nGraham's iPhone,yes\n"
        let data = AudibleImport.parse([("Audible/Library.csv", library), ("Audible/Listening.csv", listening), ("Audible/Devices.csv", devices)])
        XCTAssertEqual(data.titles.count, 1)
        XCTAssertEqual(data.titles.first?.listened ?? 0, 3600, accuracy: 0.1)
        XCTAssertEqual(data.days["2026-12-12"] ?? 0, 3600, accuracy: 0.1)
    }
}

final class BookListExportTests: XCTestCase {
    func testListHasThreePartsSortedWithAuthorsAndFormats() {
        let text = BookListExport.text(
            paired: [.init(ebook: .init(title: "War and Peace", author: "Leo Tolstoy", format: "EPUB"),
                           audiobook: .init(title: "War and Peace (Unabridged)", author: nil, format: "audiobook"))],
            ebooksAlone: [.init(title: "Walden", author: nil, format: "scanned PDF", isbns: ["9780140390445"]),
                          .init(title: "Anna Karenina", author: "Leo Tolstoy", format: "EPUB")],
            audiobooksAlone: [.init(title: "Dune", author: "Frank Herbert", format: "audiobook")])
        XCTAssertTrue(text.contains("4 books: 1 with both an ebook and an audiobook, 2 ebooks without an audiobook, 1 audiobooks without an ebook."))
        XCTAssertTrue(text.contains("- War and Peace by Leo Tolstoy (EPUB); audiobook: War and Peace (Unabridged)"))
        XCTAssertTrue(text.contains("- Dune by Frank Herbert\n"))
        let anna = text.range(of: "- Anna Karenina")!, walden = text.range(of: "- Walden (scanned PDF, ISBN 9780140390445)")!
        XCTAssertLessThan(anna.lowerBound, walden.lowerBound)
        XCTAssertLessThan(text.range(of: "## Ebooks without")!.lowerBound, anna.lowerBound)
        XCTAssertLessThan(walden.lowerBound, text.range(of: "## Audiobooks without")!.lowerBound)
    }
}

final class ISBNFinderTests: XCTestCase {
    func testValidISBNsOnly() {
        XCTAssertEqual(ISBNFinder.normalized("urn:isbn:978-0-14-044417-9"), "9780140444179")
        XCTAssertEqual(ISBNFinder.normalized("0-306-40615-2"), "0306406152")
        XCTAssertEqual(ISBNFinder.normalized("080442957X"), "080442957X")
        XCTAssertNil(ISBNFinder.normalized("978-0-14-044417-5"))
        XCTAssertNil(ISBNFinder.normalized("urn:uuid:12345678-1234-1234-1234-123456789012"))
        XCTAssertNil(ISBNFinder.normalized("http://www.gutenberg.org/1399"))
        XCTAssertNil(ISBNFinder.normalized("۰۳۰۶۴۰۶۱۵۲"))   // Persian digits: no crash, not taken
        XCTAssertNil(ISBNFinder.packageISBN(("urn:uuid:0306406152-ab", nil)))
        XCTAssertEqual(ISBNFinder.packageISBN(("0-306-40615-2", nil)), "0306406152")
        XCTAssertEqual(ISBNFinder.packageISBN(("urn:isbn:0306406152", nil)), "0306406152")
    }

    func testFindsISBNOnCopyrightPagePreferringThirteenDigits() {
        let page = "Copyright 1996. ISBN 0-306-40615-2 (paperback)\nISBN-13: 978-0-306-40615-7"
        XCTAssertEqual(ISBNFinder.inText(["Chapter one", page]), ["9780306406157", "0306406152"])
        XCTAssertEqual(ISBNFinder.inText(["Call 555 123 4567 for more."]), [])
    }

    func testReadsIdentifiersFromPackage() {
        let opf = Data("""
        <package xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata>
        <dc:identifier id="uid">urn:uuid:0b1c</dc:identifier>
        <dc:identifier>urn:isbn:9780140444179</dc:identifier>
        </metadata></package>
        """.utf8)
        XCTAssertEqual(ISBNFinder.identifiers(inOPF: opf).compactMap(ISBNFinder.packageISBN), ["9780140444179"])
    }
}
