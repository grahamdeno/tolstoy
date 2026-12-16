import XCTest
@testable import Tolstoy

/// 0.68.0 (audit D-63): Delete acts at once with ten seconds to Undo; nothing on disk changes until then.
@MainActor
final class DeleteUndoTests: XCTestCase {
    private func makeLibrary() -> (Library, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (Library(store: BookStore(root: root)), root)
    }

    func testUndoPutsTheBookBackInItsPlace() throws {
        let (library, root) = makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try library.addPaperBook(title: "A", author: nil, copy: PrintCopy(pages: 10))
        let b = try library.addPaperBook(title: "B", author: nil, copy: PrintCopy(pages: 10))
        let before = library.books.map(\.id)
        library.deleteWithUndo(bookID: a.id)
        XCTAssertNil(library.book(id: a.id))
        XCTAssertNotNil(library.book(id: b.id))
        library.undoDelete()
        XCTAssertEqual(library.books.map(\.id), before)
        XCTAssertNil(library.heldDelete)
    }

    func testAHeldBookIsStillOnDiskUntilCommitted() throws {
        let (library, root) = makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try library.addPaperBook(title: "A", author: nil, copy: PrintCopy(pages: 10))
        library.deleteWithUndo(bookID: a.id)
        // Closing the app now: the book is still there next time.
        XCTAssertNotNil(Library(store: BookStore(root: root)).book(id: a.id))
        library.commitHeldDelete()
        XCTAssertNil(Library(store: BookStore(root: root)).book(id: a.id))
    }

    func testASecondDeleteCommitsTheFirst() throws {
        let (library, root) = makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try library.addPaperBook(title: "A", author: nil, copy: PrintCopy(pages: 10))
        let b = try library.addPaperBook(title: "B", author: nil, copy: PrintCopy(pages: 10))
        library.deleteWithUndo(bookID: a.id)
        library.deleteWithUndo(bookID: b.id)
        XCTAssertEqual(library.heldDelete?.book.id, b.id)
        XCTAssertNil(Library(store: BookStore(root: root)).book(id: a.id), "the first is deleted for good")
        library.undoDelete()
        XCTAssertNotNil(library.book(id: b.id))
    }
}
