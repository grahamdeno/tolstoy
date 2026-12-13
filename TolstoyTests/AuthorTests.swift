import XCTest
@testable import Tolstoy

final class AuthorTests: XCTestCase {
    func testCleanTurnsSurnameFirstRoundAndDropsPlaceholders() {
        XCTAssertEqual(AuthorFinder.clean("Tolstoy, Leo"), "Leo Tolstoy")
        XCTAssertEqual(AuthorFinder.clean("  George Eliot \n"), "George Eliot")
        XCTAssertNil(AuthorFinder.clean("Unknown"))
        XCTAssertNil(AuthorFinder.clean("   "))
    }

    func testCreatorsFromAnEPUBPackage() {
        let opf = """
        <package xmlns="http://www.idpf.org/2007/opf" xmlns:opf="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:title>Anna Karenina</dc:title><dc:creator opf:role="trl">Constance Garnett</dc:creator>
        <dc:creator opf:role="aut">Tolstoy, Leo</dc:creator></metadata></package>
        """
        XCTAssertEqual(AuthorFinder.creators(inOPF: Data(opf.utf8)), "Leo Tolstoy")
    }

    func testAuthorsFileRoundTrips() throws {
        let store = BookStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let a = UUID(), b = UUID()
        try store.saveAuthors([a: "Homer", b: ""])
        XCTAssertEqual(store.loadAuthors(), [a: "Homer", b: ""])
    }

    func testSuggestionsSendOnlyTheReadersOwnWords() {
        XCTAssertEqual(ReaderProfile.ownWords("About this passage: \"Happy families are all alike\"\n\nWhy does she leave?"), "Why does she leave?")
        XCTAssertEqual(ReaderProfile.ownWords("What did you mean by the train?"), "What did you mean by the train?")
        XCTAssertEqual(ReaderProfile.ownWords("About this passage: \"half a quote"), "")
    }
}
