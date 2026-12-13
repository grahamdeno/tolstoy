import XCTest
@testable import Tolstoy

final class DozedOffTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ page: Int, _ chunk: Int = 0) -> ReadingPosition { ReadingPosition(page: page, chunk: chunk) }
    private func event(_ kind: ListenEvent.Kind, _ pos: ReadingPosition, ago: TimeInterval) -> ListenEvent {
        ListenEvent(kind: kind, date: now.addingTimeInterval(-ago), position: pos)
    }

    func testOffersWhereTimerStoppedAndLastTouch() {
        let log = [event(.timerStopped, at(9, 3), ago: 60), event(.pause, at(7), ago: 2000), event(.play, at(7, 2), ago: 3000)]
        let found = DozedOff.find(in: log, now: now)
        XCTAssertEqual(found?.stopped, at(9, 3))
        XCTAssertEqual(found?.lastTouched, at(7, 2))
    }

    func testAMoveCountsAsTheLastPlace() {
        let log = [event(.timerStopped, at(12), ago: 60), event(.moved, at(10, 4), ago: 1200), event(.play, at(3), ago: 5000)]
        XCTAssertEqual(DozedOff.find(in: log, now: now)?.lastTouched, at(10, 4))
    }

    func testNothingWhenListenerHasPlayedSince() {
        let log = [event(.play, at(9, 3), ago: 10), event(.timerStopped, at(9, 3), ago: 60)]
        XCTAssertNil(DozedOff.find(in: log, now: now))
    }

    func testNothingWhenOld() {
        let log = [event(.timerStopped, at(9), ago: 20 * 3600)]
        XCTAssertNil(DozedOff.find(in: log, now: now))
    }

    func testSamePlaceIsNotOfferedTwice() {
        let log = [event(.timerStopped, at(4, 1), ago: 60), event(.play, at(4, 1), ago: 900)]
        XCTAssertNil(DozedOff.find(in: log, now: now)?.lastTouched)
    }
}

final class DesignFoundationTests: XCTestCase {
    func testPlurals() {
        XCTAssertEqual(Plural.count(1, "page", "pages"), "1 page")
        XCTAssertEqual(Plural.count(3, "page", "pages"), "3 pages")
        XCTAssertEqual(Plural.count(0, "title", "titles"), "0 titles")
    }

    func testKeyShowsOnlyLastFour() {
        XCTAssertEqual(ClaudeSetupView.lastFour("  sk-ant-api03-abcdefghWXYZ \n"), "…WXYZ")
        XCTAssertNil(ClaudeSetupView.lastFour("sk-ant"))
    }

    func testCoverRadiusScalesWithWidth() {
        XCTAssertEqual(Radius.cover(width: 150), 6, accuracy: 0.001)
        XCTAssertEqual(Radius.cover(width: 20), 2, accuracy: 0.001)
    }

    @MainActor
    func testPlainStartOrEnqueueLiftsTrialLimit() {
        // The trial limit is lifted by a plain start, so converting the rest has no limit.
        let library = Library(store: BookStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        let queue = ConversionQueue(library: library, settings: AppSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!))
        let id = UUID()
        queue.startTrial(bookID: id, pages: 20)
        XCTAssertEqual(queue.pagesLeftInTrial[id], 20)
        queue.start(bookID: id)
        XCTAssertNil(queue.pagesLeftInTrial[id])
        queue.startTrial(bookID: id, pages: 20)
        queue.enqueue([id])
        XCTAssertNil(queue.pagesLeftInTrial[id])
    }
}
