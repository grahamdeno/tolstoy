import XCTest
@testable import Tolstoy

final class WidgetSnapshotTests: XCTestCase {
    func testSavesLoadsAndClears() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let snap = WidgetSnapshot(bookID: UUID(), title: "War and Peace", place: "Book One, Chapter 5", progress: 0.38, isPlaying: true)
        snap.save(to: url)
        XCTAssertEqual(WidgetSnapshot.load(from: url)?.title, "War and Peace")
        XCTAssertEqual(WidgetSnapshot.load(from: url)?.isPlaying, true)
        WidgetSnapshot.clear(at: url)
        XCTAssertNil(WidgetSnapshot.load(from: url))
    }

    func testLinksOpenOnlyTolstoyBooks() {
        let id = UUID()
        let snap = WidgetSnapshot(bookID: id, title: "T", place: "P", progress: 0, isPlaying: false)
        XCTAssertEqual(snap.link.absoluteString, "tolstoy://book/\(id.uuidString)")
        XCTAssertEqual(WidgetSnapshot.bookID(from: snap.link), id)
        XCTAssertNil(WidgetSnapshot.bookID(from: URL(string: "https://example.com/book/\(id.uuidString)")!))
        XCTAssertNil(WidgetSnapshot.bookID(from: URL(string: "tolstoy://other/\(id.uuidString)")!))
        XCTAssertNil(WidgetSnapshot.bookID(from: URL(string: "tolstoy://book/not-a-uuid")!))
    }
}
