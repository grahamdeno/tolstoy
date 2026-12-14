import XCTest
@testable import Tolstoy

final class InsightsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func book(_ title: String, added: Double, sittings: [(Double, Double, Double)], finished: Double? = nil,
                      notes: Int = 0) -> InsightsSnapshot.BookInfo {
        var b = InsightsSnapshot.BookInfo(id: UUID(), title: title, author: nil,
                                          added: now.addingTimeInterval(-added * Insights.day),
                                          finished: finished.map { now.addingTimeInterval(-$0 * Insights.day) })
        b.sittings = sittings.map { .init(start: now.addingTimeInterval(-$0.0 * Insights.day),
                                          end: now.addingTimeInterval(-$0.0 * Insights.day + $0.1 * 60), at: $0.2) }
        b.notes = (0..<notes).map { (at: 0.5, text: "note \($0)") }
        return b
    }

    func testFlowCountsEachBookOnceAndCycleTimeUsesFirstSitting() {
        let s = InsightsSnapshot(books: [
            book("Waiting", added: 30, sittings: []),
            book("Open", added: 30, sittings: [(10, 30, 0.2)]),
            book("Done", added: 60, sittings: [(40, 30, 0.1), (20, 30, 0.9)], finished: 19),
        ], slots: [:], now: now)
        let last = Insights.flow(s).last!
        XCTAssertEqual(last.upNext, 1); XCTAssertEqual(last.inProgress, 1); XCTAssertEqual(last.finished, 1)
        XCTAssertEqual(Insights.cycleTimes(s).first!, 21, accuracy: 0.1)
        XCTAssertEqual(Insights.median([3, 1, 2, 10]), 2.5)
    }

    func testWorthSkipsShortBooksAndCountsWhatWasTaken() {
        var rich = book("Rich", added: 30, sittings: [(5, 120, 0.5)], notes: 4)
        rich.shadowAnswers = 2
        let s = InsightsSnapshot(books: [rich, book("Glance", added: 30, sittings: [(5, 5, 0.1)], notes: 9)], slots: [:], now: now)
        let w = Insights.worth(s)
        XCTAssertEqual(w.map(\.title), ["Rich"])
        XCTAssertEqual(w.first?.value, 6)
        XCTAssertEqual(w.first!.hours, 2, accuracy: 0.01)
    }

    func testStallBandNeedsFiveBooksAndAClearPeak() {
        let old = now.addingTimeInterval(-60 * Insights.day)
        let rows = (0..<6).map { Insights.StallRow(id: UUID(), title: "B\($0)", stops: [0.1, $0 < 5 ? 0.33 : 0.7], lastSitting: old) }
        XCTAssertEqual(Insights.stallBand(rows, now: now), 0.3...0.4)
        XCTAssertNil(Insights.stallBand(Array(rows.prefix(4)), now: now))
        // Books still being read don't count as stalls.
        let current = rows.map { var r = $0; r.lastSitting = now; return r }
        XCTAssertNil(Insights.stallBand(current, now: now))
    }

    func testBestLoadNeedsTwoWeeksOfEach() {
        let d = Date()
        let weeks = [Insights.WeekLoad(week: d, open: 2, hours: 3), .init(week: d.addingTimeInterval(1), open: 2, hours: 5),
                     .init(week: d.addingTimeInterval(2), open: 5, hours: 9), .init(week: d.addingTimeInterval(3), open: 5, hours: 7),
                     .init(week: d.addingTimeInterval(4), open: 8, hours: 30)]
        XCTAssertEqual(Insights.bestLoad(weeks)?.books, 5)
    }

    func testClockReadsSlotsAsMinutes() {
        let s = InsightsSnapshot(books: [], slots: ["3-20": 3600], now: now)
        XCTAssertEqual(Insights.clock(s)[2][20], 60)
    }

    func testThreadsUseTheQuestionNotTheQuotedPassage() {
        XCTAssertEqual(Insights.question("About this passage: \"Long text.\n\nMore.\"\n\nWhat does he mean by shadow?"),
                       "What does he mean by shadow?")
        XCTAssertEqual(Insights.question("Plain question here?"), "Plain question here?")
        XCTAssertEqual(Insights.uniqueNames(["Poems", "Walden", "Poems"]), ["Poems", "Walden", "Poems (2)"])
    }
}
