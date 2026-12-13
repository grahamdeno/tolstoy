import XCTest
@testable import Tolstoy

@MainActor
final class CarPlayListTests: XCTestCase {
    func testOnlyBooksWithSomethingToHearAreListed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        var ready = Book(title: "Ready", pageCount: 2)
        ready.pages[0].text = "One."
        try store.save(ready)
        try store.save(Book(title: "Not converted", pageCount: 2))
        let library = Library(store: store)
        let lists = CarPlayLists.make(library: library)
        XCTAssertEqual(lists.map(\.title), ["Continue", "Up next", "Audiobooks", "Library"])
        XCTAssertEqual(lists[3].books.map(\.title), ["Ready"])
        XCTAssertTrue(lists[0].books.isEmpty, "nothing opened yet")
        library.markOpened(ready.id)
        XCTAssertEqual(CarPlayLists.make(library: library)[0].books.map(\.title), ["Ready"])
        XCTAssertFalse(lists.contains { $0.emptyText.lowercased().contains("iphone") }, "never asks the driver to use the phone")
    }
}
