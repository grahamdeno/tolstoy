import XCTest
@testable import Tolstoy

@MainActor
final class NotNowTests: XCTestCase {
    func testNotNowTakesABookOffUntilItIsOpenedAndSurvivesReload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let book = Book(title: "Moby-Dick", pageCount: 3)
        try store.save(book)
        let library = Library(store: store)
        library.markOpened(book.id)
        XCTAssertTrue(library.isReadingNow(book.id))

        library.setNotNow(book.id)
        XCTAssertFalse(library.isReadingNow(book.id))
        XCTAssertTrue(Library(store: store).notNow.contains(book.id), "kept in not-now.json")

        library.markOpened(book.id)
        XCTAssertTrue(library.isReadingNow(book.id), "opening it brings it back")
        XCTAssertFalse(Library(store: store).notNow.contains(book.id))
    }

    func testBringBackAndDamagedFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let book = Book(title: "Meditations", pageCount: 1)
        try store.save(book)
        let library = Library(store: store)
        library.markOpened(book.id)
        library.setNotNow(book.id)
        library.clearNotNow(book.id)
        XCTAssertTrue(library.isReadingNow(book.id))

        try Data("not json".utf8).write(to: store.notNowURL)
        XCTAssertTrue(store.loadNotNow().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.notNowURL.path), "damaged file set aside")
    }
}

final class ShortReadsTests: XCTestCase {
    func testPicksShortBooksShortestFirstOrFallsBackToFiveShortest() {
        let rows = [10_000.0, 600, 0, 20_000].map { ShortReadsView.Row(id: UUID(), title: "\($0)", seconds: $0, listening: false) }
        XCTAssertEqual(ShortReadsView.pick(rows).map(\.seconds), [600, 10_000])
        let long = (1...7).map { ShortReadsView.Row(id: UUID(), title: "\($0)", seconds: Double($0) * 20_000, listening: true) }
        XCTAssertEqual(ShortReadsView.pick(long).count, 5)
        XCTAssertEqual(ShortReadsView.pick(long).first?.seconds, 20_000)
    }
}
