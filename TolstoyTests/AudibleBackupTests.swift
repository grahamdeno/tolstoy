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

/// 0.61.5: Ask Claude about an edition.
final class EditionAdviceTests: XCTestCase {
    func testParsesAndDropsBadLinks() {
        let reply = #"Here: {"verdict":"Abridged.","todo":"Get the full one","link":"https://librivox.org/x","sources":[{"title":"A","url":"https://a.org/1"},{"title":"B","url":"javascript:x"}],"sure":true}"#
        let advice = EditionAdvice.parse(reply)
        XCTAssertEqual(advice?.sources.count, 1)
        XCTAssertNotNil(advice?.actionLink)
        XCTAssertEqual(advice?.sure, true)
    }

    func testFactsCarryNoText() {
        var f = EditionCheck.Facts()
        f.audioSeconds = 4 * 3600
        f.textSeconds = 35 * 3600
        let text = EditionAdvice.facts(title: "Anna Karenina", author: "Leo Tolstoy", copies: ["Audiobook", "EPUB"], facts: f, reasons: ["Shorter."])
        XCTAssertTrue(text.contains("4.0 hours"))
        XCTAssertTrue(text.contains("Leo Tolstoy"))
    }
}

/// 0.61.9: folder books round-trip and a damaged file is set aside.
final class FolderBooksStoreTests: XCTestCase {
    func testRoundTripAndDamaged() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let id = UUID()
        try store.saveFolderBooks([id: FolderBook(name: "Walden.m4b", paths: ["Walden.m4b.part00", "Walden.m4b.part01"], sizes: [10, 5], key: "name:walden.m4b")])
        XCTAssertEqual(store.loadFolderBooks()[id]?.paths.count, 2)
        try Data("not json".utf8).write(to: store.folderBooksURL)
        XCTAssertTrue(store.loadFolderBooks().isEmpty)
    }
}

/// 0.61.10: an audiobook links by itself only with its one matching copy.
final class AutoLinkTests: XCTestCase {
    let ebook = UUID(), paper = UUID(), other = UUID()

    func testPrefersEbookOverPaper() {
        let pick = AutoLink.pick(audio: ("A Clockwork Orange (Unabridged)", "Anthony Burgess"),
                                 texts: [(ebook, "A Clockwork Orange", nil, false), (paper, "A Clockwork Orange", "Anthony Burgess", true)])
        XCTAssertEqual(pick, ebook)
    }

    func testPaperWhenThatsAll() {
        XCTAssertEqual(AutoLink.pick(audio: ("Walden", nil), texts: [(paper, "Walden", "Henry David Thoreau", true)]), paper)
    }

    func testTwoEbooksIsUnsure() {
        XCTAssertNil(AutoLink.pick(audio: ("Walden", nil), texts: [(ebook, "Walden", nil, false), (other, "Walden", nil, false)]))
    }

    func testAuthorConflictDoesntLink() {
        XCTAssertNil(AutoLink.pick(audio: ("Confession", "Leo Tolstoy"), texts: [(ebook, "Confession", "Augustine", false)]))
    }
}
