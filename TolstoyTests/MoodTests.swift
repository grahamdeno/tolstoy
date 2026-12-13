import XCTest
@testable import Tolstoy

final class MoodTests: XCTestCase {
    func testSmoothingKeepsShapeAndAverages() {
        let raw: [[Double]?] = [[1, -1], nil, [1]]
        let smoothed = MoodScorer.smooth(raw, radius: 1)
        XCTAssertNil(smoothed[1])
        XCTAssertEqual(smoothed[0]?.count, 2)
        XCTAssertEqual(smoothed[0]?[0] ?? 9, 0, accuracy: 0.0001)         // (1 + -1) / 2
        XCTAssertEqual(smoothed[2]?[0] ?? 9, 0, accuracy: 0.0001)         // (-1 + 1) / 2
    }

    func testScoreAtPlaceAndOutline() {
        // Five either side covers all three paragraphs, so each smooths to their average.
        let mood = BookMood(convertedPages: 2, raw: [[0.1, 0.2], [0.3], nil])
        XCTAssertEqual(mood.score(at: ReadingPosition(page: 0, chunk: 1)) ?? 9, 0.2, accuracy: 0.0001)
        XCTAssertNil(mood.score(at: ReadingPosition(page: 2, chunk: 0)))
        XCTAssertEqual(mood.scores(pages: 0...1).count, 3)
        XCTAssertEqual(mood.outline(count: 2).count, 2)
    }

    func testOnlyNewPagesAreScored() {
        var book = Book(title: "T", pageCount: 2)
        book.pages[0].text = "A page."
        book.pages[1].text = "Another page."
        let previous = BookMood(convertedPages: 1, raw: [[0.9], nil])
        let mood = MoodScorer.score(book, previous: previous)
        XCTAssertEqual(mood.raw[0], [0.9])
        XCTAssertEqual(mood.raw[1]?.count, 1)
        XCTAssertEqual(mood.convertedPages, 2)
    }

    func testPaletteEndsAndWords() {
        let top = MoodPalette.rgb(1)
        XCTAssertEqual(top.r, MoodPalette.amber.r, accuracy: 0.0001)
        XCTAssertEqual(top.b, MoodPalette.amber.b, accuracy: 0.0001)
        XCTAssertEqual(MoodPalette.rgb(-1), MoodPalette.slate)
        XCTAssertEqual(MoodPalette.word(0.3), "Warm")
        XCTAssertEqual(MoodPalette.word(-0.3), "Tense")
        XCTAssertEqual(MoodPalette.word(0), "Even")
    }

    @MainActor
    func testLateHours() {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 13
        c.hour = 23
        XCTAssertTrue(LockScreen.isLate(Calendar.current.date(from: c)!))
        c.hour = 14
        XCTAssertFalse(LockScreen.isLate(Calendar.current.date(from: c)!))
    }

    func testOldWidgetFileStillLoads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let old = #"{"bookID":"\#(UUID().uuidString)","title":"T","place":"P","progress":0.5,"isPlaying":false,"updated":0}"#
        try Data(old.utf8).write(to: url)
        let snap = try XCTUnwrap(WidgetSnapshot.load(from: url))
        XCTAssertNil(snap.nextTitle)
    }

    func testMoodFileRoundTrips() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = BookStore(root: root)
        let id = UUID()
        let mood = BookMood(convertedPages: 1, raw: [[0.25]])
        // No folder: a deleted book's folder is never recreated.
        try store.saveMood(mood, for: id)
        XCTAssertNil(store.loadMood(for: id))
        try FileManager.default.createDirectory(at: store.moodURL(for: id).deletingLastPathComponent(), withIntermediateDirectories: true)
        try store.saveMood(mood, for: id)
        XCTAssertEqual(store.loadMood(for: id), mood)
    }
}
