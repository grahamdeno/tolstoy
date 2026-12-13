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
        let mood = BookMood(convertedPages: 2, scores: [[0.1, 0.2], [0.3], nil])
        XCTAssertEqual(mood.score(at: ReadingPosition(page: 0, chunk: 1)), 0.2)
        XCTAssertNil(mood.score(at: ReadingPosition(page: 2, chunk: 0)))
        XCTAssertEqual(mood.scores(pages: 0...1), [0.1, 0.2, 0.3])
        XCTAssertEqual(mood.outline(count: 2).count, 2)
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
        let mood = BookMood(convertedPages: 1, scores: [[0.25]])
        try store.saveMood(mood, for: id)
        XCTAssertEqual(store.loadMood(for: id), mood)
    }
}
