import XCTest
@testable import Tolstoy

/// 0.72.0: the free Google month spent evenly, listening first, nothing left unused.
final class CloudPacingTests: XCTestCase {
    func testDailyShareRollsForward() {
        // 950,000 left on the 1st of a 31-day month: about 30,645 a day.
        XCTAssertEqual(CloudPacing.todayTarget(remainingMonth: 950_000, usedToday: 0, daysLeft: 31), 30_645)
        // A missed week: the share of the days after it rises.
        XCTAssertGreaterThan(CloudPacing.todayTarget(remainingMonth: 950_000, usedToday: 0, daysLeft: 24), 39_000)
        // Today's own use doesn't shrink today's share.
        XCTAssertEqual(CloudPacing.todayTarget(remainingMonth: 900_000, usedToday: 30_000, daysLeft: 31), 30_000)
        XCTAssertEqual(CloudPacing.todayTarget(remainingMonth: 0, usedToday: 0, daysLeft: 0), 0)
    }

    func testDaysLeftCountsToday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!
        XCTAssertEqual(CloudPacing.daysLeft(on: date, calendar: calendar), 12)
        let last = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23))!
        XCTAssertEqual(CloudPacing.daysLeft(on: last, calendar: calendar), 1)
    }

    func testListeningFirstThenNowReadingThenReadingOrder() {
        let now = Date()
        let current = UUID(), reading = UUID(), wanted = UUID(), narrated = UUID(), finished = UUID(), deep = UUID()
        func p(_ id: UUID, _ text: String) -> [CloudPassage] { [CloudPassage(page: 0, chunk: 0, text: text)] }
        let books = [
            CloudBookPlan(id: deep, openedAt: nil, position: .start, finished: false, passages: p(deep, "deep"), wantRank: 5),
            CloudBookPlan(id: wanted, openedAt: nil, position: .start, finished: false, passages: p(wanted, "wanted"), wantRank: 0),
            CloudBookPlan(id: narrated, openedAt: now, position: .start, finished: false, passages: p(narrated, "x"),
                          readingNow: true, voiced: false),
            CloudBookPlan(id: finished, openedAt: now, position: .start, finished: true, passages: p(finished, "y"), readingNow: true),
            CloudBookPlan(id: reading, openedAt: now, position: .start, finished: false, passages: p(reading, "reading"), readingNow: true),
            CloudBookPlan(id: current, openedAt: now, position: .start, finished: false, passages: p(current, "current"), readingNow: true),
        ]
        let jobs = CloudSpeechPlan.paced(books: books, current: current, endOfMonth: false)
        XCTAssertEqual(jobs.map(\.passage.text), ["current", "reading", "wanted"])
        XCTAssertEqual(jobs.map(\.paced), [false, true, true])
        // Only the first three of the reading order, until the month's last days.
        XCTAssertFalse(jobs.contains { $0.book == deep })
        XCTAssertTrue(CloudSpeechPlan.paced(books: books, current: current, endOfMonth: true).contains { $0.book == deep })
    }

    func testCurrentBookStopsAboutThreeHoursAhead() {
        let id = UUID()
        let long = String(repeating: "a", count: 10_000)
        let passages = (0..<40).map { CloudPassage(page: $0, chunk: 0, text: long) }
        let jobs = CloudSpeechPlan.paced(books: [CloudBookPlan(id: id, openedAt: Date(), position: .start, finished: false,
                                                               passages: passages)], current: id, endOfMonth: false)
        XCTAssertEqual(jobs.count, CloudSpeechPlan.currentAhead / 10_000)
    }
}
