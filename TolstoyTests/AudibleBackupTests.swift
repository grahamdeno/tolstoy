import XCTest
@testable import Tolstoy

/// 0.61.3: Audible books of your own not yet in Tolstoy as audiobooks.
final class AudibleBackupTests: XCTestCase {
    private func title(_ name: String, asin: String, keeps: Bool = true, returned: Bool? = nil) -> AudibleData.Title {
        var t = AudibleData.Title(title: name, author: "Anthony Burgess", asin: asin)
        t.keeps = keeps
        t.returned = returned
        return t
    }

    func testOwnedBookWithNoAudiobookIsMissing() {
        let missing = AudibleBackup.missing(titles: [title("A Clockwork Orange (Unabridged)", asin: "B002V1OHIW")],
                                            audiobooks: [], importedASINs: [])
        XCTAssertEqual(missing.map(\.asin), ["B002V1OHIW"])
    }

    func testMatchedByTitleOrASINIsNotMissing() {
        let t = title("A Clockwork Orange (Unabridged)", asin: "B002V1OHIW")
        XCTAssertTrue(AudibleBackup.missing(titles: [t], audiobooks: [("A Clockwork Orange", "Anthony Burgess")], importedASINs: []).isEmpty)
        XCTAssertTrue(AudibleBackup.missing(titles: [t], audiobooks: [], importedASINs: ["B002V1OHIW"]).isEmpty)
    }

    func testNotKeptOrReturnedIsLeftOut() {
        XCTAssertTrue(AudibleBackup.missing(titles: [title("Podcast", asin: "B0AAAAAAAA", keeps: false)], audiobooks: [], importedASINs: []).isEmpty)
        XCTAssertTrue(AudibleBackup.missing(titles: [title("Returned", asin: "B0BBBBBBBB", returned: true)], audiobooks: [], importedASINs: []).isEmpty)
    }

    func testASINsFromBackupFileNames() {
        XCTAssertEqual(AudibleBackup.asins(in: ["A_Clockwork_Orange-B002V1OHIW", "1984 audiobook", "b0abcdefgh_x"]), ["B002V1OHIW", "B0ABCDEFGH"])
    }

    func testLibraryCSVSetsOwnership() {
        let csv = """
        ASIN,"Acquisition Method",Ownership,"Media Type","Purchase Date",Authors,"Product Name"
        B002V1OHIW,Purchase,Active,audiobook,2026-09-09T22:31:52Z,"Anthony Burgess","A Clockwork Orange"
        B0CCCCCCCC,Subscription,Active,audiobook,2026-09-09T22:31:52Z,"Someone","Plus Title"
        """
        let data = AudibleImport.parse([(path: "Audible/Your Audible Library & Listening/Library.csv", text: csv)])
        let byASIN = Dictionary(uniqueKeysWithValues: data.titles.compactMap { t in t.asin.map { ($0, t) } })
        XCTAssertEqual(byASIN["B002V1OHIW"]?.keeps, true)
        XCTAssertNotNil(byASIN["B002V1OHIW"]?.bought)
        XCTAssertEqual(byASIN["B0CCCCCCCC"]?.keeps, false)
    }
}
