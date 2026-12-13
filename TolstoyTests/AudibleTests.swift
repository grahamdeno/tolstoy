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
