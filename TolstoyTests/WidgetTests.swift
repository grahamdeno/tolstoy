import UIKit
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

@MainActor
final class WidgetCoverTests: XCTestCase {
    func testLargeCoversAreScaledDown() {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 3000)).image { _ in }
        let small = WidgetBridge.scaled(big, toWidth: 240)
        XCTAssertEqual(small.size.width, 240)
        XCTAssertEqual(small.size.height, 360)
        let tiny = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 150)).image { _ in }
        XCTAssertEqual(WidgetBridge.scaled(tiny, toWidth: 240).size.width, 100, "small covers are left alone")
    }
}
