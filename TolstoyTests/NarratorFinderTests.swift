import XCTest
@testable import Tolstoy

/// 0.69.0: Find another narrator and Switch.
final class NarratorFinderTests: XCTestCase {
    func testTheSameLibriVoxRecordingIsMine() {
        let mine = NarratorFinder.Mine(narrator: nil, seconds: nil, librivoxID: "lv123")
        XCTAssertTrue(NarratorFinder.isMine(id: "lv123", readers: ["Someone"], seconds: 100, mine: mine))
        XCTAssertFalse(NarratorFinder.isMine(id: "lv999", readers: [], seconds: nil, mine: mine))
    }

    func testTheSameNarratorIsMineWhateverTheSpelling() {
        let mine = NarratorFinder.Mine(narrator: "Mark F. Smith", seconds: 60_000, librivoxID: nil)
        XCTAssertTrue(NarratorFinder.isMine(id: "lv1", readers: ["mark f smith"], seconds: 50_000, mine: mine))
        XCTAssertFalse(NarratorFinder.isMine(id: "lv2", readers: ["Bob Neufeld"], seconds: 60_000, mine: mine),
                       "a different named narrator is not mine even at the same length")
    }

    func testWithNoNarratorTheLengthWithinOnePercentDecides() {
        let mine = NarratorFinder.Mine(narrator: nil, seconds: 61_320, librivoxID: nil)
        XCTAssertTrue(NarratorFinder.isMine(id: "lv1", readers: ["A"], seconds: 61_000, mine: mine))
        XCTAssertFalse(NarratorFinder.isMine(id: "lv2", readers: ["B"], seconds: 58_000, mine: mine))
    }

    func testNarratorPrefixesAreTrimmed() {
        XCTAssertEqual(NarratorFinder.clean("Narrated by Simon Prebble"), "Simon Prebble")
        XCTAssertEqual(NarratorFinder.clean("Read by Ralph Cosham"), "Ralph Cosham")
    }

    func testThePlaceKeepsItsChapterAndFraction() {
        let a = AudioInfo(fileName: "a.m4b", duration: 300, chapters: [.init(title: "1", start: 0), .init(title: "2", start: 100), .init(title: "3", start: 200)])
        let b = AudioInfo(fileName: "b.m4b", duration: 600, chapters: [.init(title: "1", start: 0), .init(title: "2", start: 300), .init(title: "3", start: 400)])
        // Halfway into chapter 2 of a (150) is halfway into chapter 2 of b (350).
        XCTAssertEqual(NarratorFinder.seconds(150, from: a, to: b), 350, accuracy: 0.001)
    }

    func testDifferentChapterCountsUseTheFractionOfTheWholeBook() {
        let a = AudioInfo(fileName: "a.m4b", duration: 1000, chapters: [.init(title: "1", start: 0), .init(title: "2", start: 500)])
        let b = AudioInfo(fileName: "b.m4b", duration: 2000, chapters: [.init(title: "1", start: 0)])
        XCTAssertEqual(NarratorFinder.seconds(250, from: a, to: b), 500, accuracy: 0.001)
    }

    func testStoreAnswerIsReadEntryByEntry() {
        let reply = #"Here: {"recordings":[{"store":"Libro.fm","narrator":"Simon Prebble","length":"17 h","price":"$14.99","url":"https://libro.fm/x","drmFree":true},{"store":"Bad","narrator":"X","url":"http://insecure"},{"nope":1}]}"#
        let offers = NarratorFinder.read(reply)
        XCTAssertEqual(offers?.map(\.narrator), ["Simon Prebble"], "bad and non-https entries are dropped")
        XCTAssertNil(NarratorFinder.read("no json here"))
    }

    func testAuthorsConflictOnlyWhenBothKnownAndDifferent() {
        XCTAssertFalse(SwitchAsk.authorsConflict("Nikolai Gogol", nil))
        XCTAssertFalse(SwitchAsk.authorsConflict("Nikolai Gogol", "N. Gogol"))
        XCTAssertTrue(SwitchAsk.authorsConflict("Nikolai Gogol", "Leo Tolstoy"))
    }

    func testArchiveRuntimesReadAsSeconds() {
        XCTAssertEqual(BookFinder.runtimeSeconds("12:34:56"), 45_296)
        XCTAssertEqual(BookFinder.runtimeSeconds("34:56"), 2_096)
        XCTAssertEqual(BookFinder.runtimeSeconds("754"), 754)
        XCTAssertNil(BookFinder.runtimeSeconds("n/a"))
    }
}
