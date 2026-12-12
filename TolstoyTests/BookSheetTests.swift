import XCTest
@testable import Tolstoy

final class BookSearchTests: XCTestCase {
    func testFindsParagraphsIgnoringCaseAndAccents() {
        var book = Book(title: "W", pageCount: 3)
        book.pages[0].text = "Anna Pávlovna was annoyed.\n\nPierre arrived late."
        book.pages[1].text = nil
        book.pages[2].text = "Later, anna pavlovna smiled."
        let matches = BookSearch.find("Anna Pavlovna", in: book)
        XCTAssertEqual(matches.map(\.position), [.init(page: 0, chunk: 0), .init(page: 2, chunk: 0)])
        XCTAssertTrue(BookSearch.find("a", in: book).isEmpty, "one letter is too short to search")
        XCTAssertTrue(BookSearch.find("nobody", in: book).isEmpty)
    }

    func testSnippetsAreTrimmedAroundTheMatch() {
        let text = String(repeating: "x ", count: 100) + "TARGET" + String(repeating: " y", count: 100)
        let range = text.range(of: "TARGET")!
        let snippet = BookSearch.snippet(text, around: range)
        XCTAssertTrue(snippet.hasPrefix("…") && snippet.hasSuffix("…") && snippet.contains("TARGET"))
        XCTAssertLessThan(snippet.count, 180)
    }
}

@MainActor
final class ListenLogTests: XCTestCase {
    func testRecordsNewestFirstSkipsRepeatsCapsAndPersists() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        try store.save(Book(title: "A", pageCount: 2))
        let library = Library(store: store)
        let id = try XCTUnwrap(library.books.first?.id)
        let now = Date()
        library.record(ListenEvent(kind: .play, date: now, position: .start), for: id)
        library.record(ListenEvent(kind: .play, date: now.addingTimeInterval(2), position: .start), for: id)
        library.record(ListenEvent(kind: .moved, date: now.addingTimeInterval(3), position: .init(page: 1, chunk: 0), from: .start), for: id)
        let log = Library(store: BookStore(root: root)).listenLog(for: id)
        XCTAssertEqual(log.map(\.kind), [.moved, .play], "newest first; a repeat within seconds is dropped")
        XCTAssertEqual(log.first?.from, .start)

        for i in 0..<(ListenEvent.keep + 20) {
            library.record(ListenEvent(kind: .pause, date: now.addingTimeInterval(Double(10 + i * 10)), position: .start), for: id)
        }
        XCTAssertEqual(library.listenLog(for: id).count, ListenEvent.keep)
        library.clearLog(for: id)
        XCTAssertTrue(Library(store: BookStore(root: root)).listenLog(for: id).isEmpty)
    }

    func testDamagedLogIsSetAside() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let book = Book(title: "A", pageCount: 1)
        try store.save(book)
        try Data("{".utf8).write(to: store.logURL(for: book.id))
        XCTAssertTrue(store.loadLog(for: book.id).isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.logURL(for: book.id).deletingLastPathComponent().path)
        XCTAssertTrue(names.contains { $0.hasPrefix("log.damaged-") })
    }
}

@MainActor
final class ListenLogMergeTests: XCTestCase {
    func testQuickSkipsMergeIntoOneMove() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        try store.save(Book(title: "A", pageCount: 3))
        let library = Library(store: store)
        let id = try XCTUnwrap(library.books.first?.id)
        let now = Date()
        library.record(ListenEvent(kind: .moved, date: now, position: .init(page: 0, chunk: 1), from: .start), for: id)
        library.record(ListenEvent(kind: .moved, date: now.addingTimeInterval(3), position: .init(page: 0, chunk: 2), from: .init(page: 0, chunk: 1)), for: id)
        let log = library.listenLog(for: id)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(log.first?.from, .start)
        XCTAssertEqual(log.first?.position, .init(page: 0, chunk: 2))
        XCTAssertEqual(BookSearch.countLabel(1), "1 match")
        XCTAssertEqual(BookSearch.countLabel(BookSearch.limit), "\(BookSearch.limit)+ matches")
    }
}
