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

/// The real export's layout (Graham's, 2026-12-15): headers, BOM, "Length in Minutes" as bare numbers,
/// "Is Finished" Yes/No, listening in "Event Duration Milliseconds", and search data that must be skipped.
final class AudibleRealExportTests: XCTestCase {
    private let library = "\u{FEFF}ASIN,\"Acquisition Method\",Authors,\"Is Finished\",\"Length in Minutes\",\"Product Name\",Title\n"
        + "B001,Purchase,Ray Bradbury,Yes,288,\"Fahrenheit 451\",\"Fahrenheit 451\"\n"
        + "B002,Purchase,Aldous Huxley,No,Not Available,\"Brave New World\",\"Brave New World\"\n"
    private let history = "\u{FEFF}ASIN,\"Book Length Milliseconds\",\"End Date\",\"Event Duration Milliseconds\",\"Product Name\",\"Start Date\",\"Start Position Milliseconds\"\n"
        + "B001,17280000,2026-08-26,46602,\"Fahrenheit 451\",2026-08-26,0\n"
        + "B001,17280000,2026-08-27,3600000,\"Fahrenheit 451\",2026-08-27,46602\n"
        // Amazon's word-for-word repeat (counts once), and a different listen of the same length that day (counts).
        + "B001,17280000,2026-08-27,3600000,\"Fahrenheit 451\",2026-08-27,46602\n"
        + "B001,17280000,2026-08-27,3600000,\"Fahrenheit 451\",2026-08-27,9000000\n"
    private let search = "\u{FEFF}partition_date,ASIN,product_name\n2026-08-01,B999,Something\n"

    private func read() throws -> AudibleData {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Audible-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let lib = folder.appendingPathComponent("Your Audible Library & Listening")
        let extra = folder.appendingPathComponent("Additional Data/Digital.Audible.SearchData_Tommy_ASIN")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: extra, withIntermediateDirectories: true)
        try Data(library.utf8).write(to: lib.appendingPathComponent("Library.csv"))
        try Data(history.utf8).write(to: lib.appendingPathComponent("Listening History.csv"))
        try Data(search.utf8).write(to: extra.appendingPathComponent("Digital.Audible.SearchData_Tommy_ASIN.csv"))
        return try AudibleImport.read(folder)
    }

    func testLengthInMinutesIsMinutes() throws {
        let data = try read()
        XCTAssertEqual(data.titles.first { $0.asin == "B001" }?.length, 288 * 60)
        XCTAssertNil(data.titles.first { $0.asin == "B002" }?.length)
    }

    func testFinishedAndListening() throws {
        let data = try read()
        let f = try XCTUnwrap(data.titles.first { $0.asin == "B001" })
        XCTAssertEqual(f.finished, true)
        XCTAssertEqual(f.listened, 46.602 + 3600 + 3600, accuracy: 0.01)
        XCTAssertEqual(f.author, "Ray Bradbury")
        XCTAssertEqual(data.titles.first { $0.asin == "B002" }?.finished, false)
    }

    func testSearchDataIsNotListening() throws {
        XCTAssertNil(try read().titles.first { $0.asin == "B999" })
    }
}

/// 0.59.0: the Audible history in Tolstoy's own numbers and Insights.
final class AudibleInsightsTests: XCTestCase {
    private func title(_ name: String, asin: String, author: String = "Ray Bradbury", finished: Bool? = nil,
                       length: Double? = 18_000, daily: [String: Double]) -> AudibleData.Title {
        var t = AudibleData.Title(title: name, author: author, asin: asin)
        t.listened = daily.values.reduce(0, +)
        t.finished = finished
        t.length = length
        t.daily = daily
        return t
    }

    func testDaysAndFinishedAreAdded() {
        var activity = ReadingActivity()
        activity.days["2026-12-01"] = .init(listened: 60, read: 30)
        let a = title("Fahrenheit 451", asin: "B001", finished: true, daily: ["2026-12-01": 600, "2026-12-02": 17_000])
        let data = AudibleData(titles: [a], days: ["2026-12-01": 600, "2026-12-02": 17_000], undated: 0, imported: Date())
        let merged = AudibleInsights.merged(activity, audible: data, matched: [:])
        XCTAssertEqual(merged.days["2026-12-01"]?.listened, 660)
        XCTAssertEqual(merged.days["2026-12-01"]?.read, 30)
        XCTAssertEqual(merged.days["2026-12-02"]?.listened, 17_000)
        XCTAssertNotNil(merged.finished["audible:B001"])
    }

    func testAFinishInBothCountsOnceWithTheLibrarysDate() {
        let id = UUID()
        var activity = ReadingActivity()
        let mine = Date(timeIntervalSince1970: 1_800_000_000)
        activity.finished[id.uuidString] = mine
        let a = title("Fahrenheit 451", asin: "B001", finished: true, daily: ["2026-12-01": 600])
        let data = AudibleData(titles: [a], days: [:], undated: 0, imported: Date())
        let merged = AudibleInsights.merged(activity, audible: data, matched: ["B001": id])
        XCTAssertEqual(merged.finished.count, 1)
        XCTAssertEqual(merged.finished[id.uuidString], mine)
    }

    func testSittingsFromDailyListening() {
        let a = title("Fahrenheit 451", asin: "B001", length: 1000, daily: ["2026-12-02": 300, "2026-12-01": 200])
        let s = AudibleInsights.sittings(a)
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0].end.timeIntervalSince(s[0].start), 200)
        XCTAssertEqual(s[1].at, 0.5, accuracy: 0.0001)
        XCTAssertTrue(s[0].start < s[1].start)
    }

    func testMatchesALibraryBookByTitleAndAuthor() {
        let book = UUID(), audio = UUID()
        let a = title("Fahrenheit 451 (Unabridged)", asin: "B001", daily: [:])
        let mine = [(id: audio, title: "Fahrenheit 451", author: Optional("Ray Bradbury"), isAudio: true),
                    (id: book, title: "Fahrenheit 451", author: Optional("Ray Bradbury"), isAudio: false)]
        XCTAssertEqual(AudibleInsights.match(a, in: mine), book, "The book is preferred to its audiobook.")
        let other = [(id: book, title: "Fahrenheit 451", author: Optional("Someone Else"), isAudio: false)]
        XCTAssertNil(AudibleInsights.match(a, in: other))
    }
}

/// 0.59.0: speed and returns read from the real export's layout.
final class AudibleSpeedReturnsTests: XCTestCase {
    func testAverageSpeedAndReturns() throws {
        let history = "\u{FEFF}ASIN,\"Event Duration Milliseconds\",\"Narration Speed\",\"Product Name\",\"Start Date\",\"Start Position Milliseconds\"\n"
            + "B001,3600000,0.85,\"Slow Book\",2026-08-26,0\n"
            + "B001,3600000,1.25,\"Slow Book\",2026-08-27,3600000\n"
        let returns = "\u{FEFF}ASIN,\"Audible Return Reason\",\"Product Name\",\"Return Close Date\"\n"
            + "B009,\"Didn't like it\",\"Gone Book\",2026-03-01\n"
        let data = AudibleImport.parse([
            (path: "Audible/Your Audible Library & Listening/Listening History.csv", text: history),
            (path: "Audible/Your Audible Account & Membership/Content Returns.csv", text: returns),
        ])
        XCTAssertEqual(data.titles.first { $0.asin == "B001" }?.speed ?? 0, 1.05, accuracy: 0.001)
        XCTAssertEqual(data.titles.first { $0.asin == "B009" }?.returned, true)
    }
}
