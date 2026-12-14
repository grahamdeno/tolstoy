import XCTest
@testable import Tolstoy

final class CloudSpeechTests: XCTestCase {
    func testHardStopStaysUnderTheFreeMillion() {
        XCTAssertEqual(CloudAllowance.ceiling(chosen: 0), 950_000)
        XCTAssertEqual(CloudAllowance.ceiling(chosen: 1_000_000), 950_000)
        XCTAssertEqual(CloudAllowance.ceiling(chosen: 200_000), 200_000)
        XCTAssertFalse(CloudAllowance.canSend(used: 949_000, adding: 2_000, ceiling: 950_000))
        XCTAssertTrue(CloudAllowance.canSend(used: 949_000, adding: 1_000, ceiling: 950_000))
    }

    func testHoursUseASpeakingRate() {
        XCTAssertEqual(CloudAllowance.hoursLeft(remaining: 54_000), 1, accuracy: 0.001)
        XCTAssertEqual(CloudAllowance.hoursLeft(remaining: 0), 0, accuracy: 0.001)
    }

    func testWorkStartsAtTheOpenBookThenTheMostRecent() {
        let now = Date()
        let current = UUID()
        let older = UUID()
        let newer = UUID()
        let never = UUID()
        let done = UUID()
        let books = [
            plan(never, opened: nil, page: 0, passages: [(0, 0, "no")]),
            plan(done, opened: now, page: 0, passages: [(0, 0, "done")], finished: true),
            plan(older, opened: now.addingTimeInterval(-100), page: 1, passages: [(0, 0, "heard"), (1, 0, "here"), (1, 1, "next")]),
            plan(newer, opened: now, page: 0, passages: [(0, 0, "new")]),
            plan(current, opened: now.addingTimeInterval(-50), page: 2, passages: [(2, 0, "now"), (3, 0, "later")]),
        ]
        let jobs = CloudSpeechPlan.work(books: books, current: current)
        XCTAssertEqual(jobs.map(\.book), [current, current, newer, older, older])
        XCTAssertEqual(jobs.map(\.passage.text), ["now", "later", "new", "here", "next"])
    }

    func testPreparedFraction() {
        XCTAssertEqual(CloudSpeechPlan.preparedFraction(ahead: 0, cached: 0), 1)
        XCTAssertEqual(CloudSpeechPlan.preparedFraction(ahead: 4, cached: 1), 0.25)
        XCTAssertEqual(CloudSpeechPlan.preparedFraction(ahead: 4, cached: 9), 1)
    }

    func testEvictionRemovesFinishedAndHeardFirst() {
        let live = UUID()
        let finished = UUID()
        let gone = UUID()
        let files = [
            CloudFile(bookID: gone, page: 0, chunk: 0, bytes: 10),
            CloudFile(bookID: finished, page: 0, chunk: 0, bytes: 10),
            CloudFile(bookID: live, page: 0, chunk: 0, bytes: 10),
            CloudFile(bookID: live, page: 1, chunk: 0, bytes: 10),
            CloudFile(bookID: live, page: 1, chunk: 1, bytes: 10),
            CloudFile(bookID: live, page: 2, chunk: 0, bytes: 10),
        ]
        let drop = CloudCachePolicy.filesToRemove(
            files: files,
            live: [live, finished],
            positions: [live: ReadingPosition(page: 1, chunk: 1), finished: .start],
            finished: [finished],
            current: live
        )
        XCTAssertEqual(drop.map(\.bookID), [gone, finished, live])
        XCTAssertEqual(drop.map { "\($0.page)-\($0.chunk)" }, ["0-0", "0-0", "0-0"])
    }

    private func plan(_ id: UUID, opened: Date?, page: Int, passages: [(Int, Int, String)], finished: Bool = false) -> CloudBookPlan {
        CloudBookPlan(
            id: id,
            openedAt: opened,
            position: ReadingPosition(page: page, chunk: 0),
            finished: finished,
            passages: passages.map { CloudPassage(page: $0.0, chunk: $0.1, text: $0.2) }
        )
    }
}
