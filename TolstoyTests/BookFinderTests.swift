import XCTest
@testable import Tolstoy

final class BookFinderTests: XCTestCase {
    func testGutenbergNumberFromLinks() {
        XCTAssertEqual(BookFinder.gutenbergNumber(in: "https://www.gutenberg.org/ebooks/2600.opds"), 2600)
        XCTAssertEqual(BookFinder.gutenbergNumber(in: "/ebooks/1399.epub3.images"), 1399)
        XCTAssertNil(BookFinder.gutenbergNumber(in: "/ebooks/search.opds/?query=tolstoy"))
    }

    func testOPDSEntriesReadTitleAuthorAndLinks() {
        let feed = """
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Books: tolstoy</title>
        <entry><title>War and Peace</title><content type="text">Leo Tolstoy</content>
        <id>https://www.gutenberg.org/ebooks/2600.opds</id><link href="/ebooks/2600.opds" rel="subsection"/></entry>
        <entry><title>Anna Karenina</title><author><name>Tolstoy, Leo</name></author><link href="/ebooks/1399.opds"/></entry>
        </feed>
        """
        let entries = OPDSEntries.parse(Data(feed.utf8))
        XCTAssertEqual(entries.map(\.title), ["War and Peace", "Anna Karenina"])
        XCTAssertEqual(entries.map(\.author), ["Leo Tolstoy", "Tolstoy, Leo"])
        XCTAssertEqual(entries.first?.links.compactMap(BookFinder.gutenbergNumber).first, 2600)
    }

    func testDownloadsOnlyFromTheTwoSitesOverHTTPS() {
        XCTAssertTrue(BookFinder.isAllowedDownload(URL(string: "https://www.gutenberg.org/ebooks/2600.epub3.images")))
        XCTAssertTrue(BookFinder.isAllowedDownload(URL(string: "https://archive.org/download/x/x.zip")))
        XCTAssertTrue(BookFinder.isAllowedDownload(URL(string: "https://ia800300.us.archive.org/1/items/x/x.zip")))
        XCTAssertFalse(BookFinder.isAllowedDownload(URL(string: "http://archive.org/download/x/x.zip")))
        XCTAssertFalse(BookFinder.isAllowedDownload(URL(string: "https://notarchive.org/x.zip")))
        XCTAssertFalse(BookFinder.isAllowedDownload(URL(string: "https://archive.org.evil.example/x.zip")))
    }

    func testSafeFileNames() {
        XCTAssertEqual(FileNames.safe("War & Peace: Vol. 1"), "War  Peace Vol. 1")
        XCTAssertEqual(FileNames.safe("///"), "Book")
    }

    func testCoverPicturesOnlyFromTheirOwnServers() {
        XCTAssertTrue(CoverFinder.isAllowedImage(URL(string: "https://covers.openlibrary.org/b/id/12-L.jpg")))
        XCTAssertTrue(CoverFinder.isAllowedImage(URL(string: "https://ia800100.us.archive.org/view/12-L.jpg")))
        XCTAssertTrue(CoverFinder.isAllowedImage(URL(string: "https://is1-ssl.mzstatic.com/image/thumb/a/600x600bb.jpg")))
        XCTAssertFalse(CoverFinder.isAllowedImage(URL(string: "http://covers.openlibrary.org/b/id/12-L.jpg")))
        XCTAssertFalse(CoverFinder.isAllowedImage(URL(string: "https://mzstatic.com.evil.example/x.jpg")))
    }

    func testCopyOffersSurviveSplitBlocksAndMissingFields() {
        let reply = "Here: {\"offers\":[{\"store\":\"LibriVox\",\"kind\":\"audiobook\",\"price\":\"Free\",\"drmFree\":true,\"url\":\"https://librivox.org/anna\"}," +
            "{\"store\":\"Libro.fm\",\"url\":\"https://libro.fm/x\"},{\"store\":\"Bad\",\"url\":\"http://x\"},{\"nostore\":1}]}"
        let offers = CopyFinder.parse(reply)
        XCTAssertEqual(offers.map(\.store), ["LibriVox", "Libro.fm"])
        XCTAssertEqual(offers[1].price, "Check")
        XCTAssertFalse(offers[1].drmFree)
        XCTAssertEqual(offers[0].host, "librivox.org")
    }
}
