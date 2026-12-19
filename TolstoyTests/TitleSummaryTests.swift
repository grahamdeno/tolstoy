import XCTest
@testable import Tolstoy

/// 0.62.0: one page per title. The suggested next step and the finish estimate.
final class TitleSummaryTests: XCTestCase {
    private let audio = LinkedCopy(id: "a", bookID: UUID(), kind: .audiobook)
    private let paper = LinkedCopy(id: "p", bookID: UUID(), kind: .paper(.hardcover))

    private func summary(audio a: Double, paper p: Double, page: Int?, pages: Int = 240) -> TitleSummary {
        var s = TitleSummary()
        s.lines = [.init(copy: audio, place: "chapter", fraction: a), .init(copy: paper, place: "page", fraction: p)]
        s.fraction = max(a, p)
        s.stage = .reading
        s.audioID = audio.bookID
        s.paperID = paper.bookID
        s.audioSeconds = 7.7 * 3600
        s.paperPage = page
        s.paperPages = pages
        return s
    }

    func testPaperAheadOffersTheAudiobookFromThatPoint() {
        let step = TitleSummary.next(summary(audio: 0.5, paper: 0.88, page: 212), nextInOrder: nil)
        guard case .listenFromPaper(let page, let seconds) = step else { return XCTFail("\(step)") }
        XCTAssertEqual(page, 212)
        XCTAssertEqual(seconds, 0.88 * 7.7 * 3600, accuracy: 1)
    }

    func testAudiobookAheadNamesThePrintedPage() {
        let step = TitleSummary.next(summary(audio: 0.79, paper: 0.5, page: 120), nextInOrder: nil)
        XCTAssertEqual(step, .paperBehind(page: 190))
    }

    func testCloseTogetherJustResumes() {
        XCTAssertEqual(TitleSummary.next(summary(audio: 0.8, paper: 0.81, page: 194), nextInOrder: nil), .resume)
    }

    func testNotStartedAndFinished() {
        var s = TitleSummary()
        XCTAssertEqual(TitleSummary.next(s, nextInOrder: nil), .start)
        let next = UUID()
        s.stage = .finished(Date())
        XCTAssertEqual(TitleSummary.next(s, nextInOrder: next), .playNext(next))
        XCTAssertEqual(TitleSummary.next(s, nextInOrder: nil), .finished)
    }

    func testPaceNeedsThreeSittings() {
        let now = Date()
        let one = Sitting(start: now.addingTimeInterval(-4000), end: now.addingTimeInterval(-1000), to: .start)
        XCTAssertNil(TitleSummary.pace(secondsLeft: 3600, sittings: [one, one], now: now))
    }

    func testPaceCountsSittingsAndDays() {
        let now = Date()
        let day: TimeInterval = 86_400
        // Six half-hour sittings in the last two weeks: about one every 2.3 days.
        let sittings = (0..<6).map { i in
            Sitting(start: now.addingTimeInterval(-Double(i) * 2 * day - 1800), end: now.addingTimeInterval(-Double(i) * 2 * day), to: .start)
        }
        let pace = TitleSummary.pace(secondsLeft: 3 * 1800, sittings: sittings, now: now)
        XCTAssertEqual(pace?.sittings, 3)
        XCTAssertNotNil(pace?.by)
        XCTAssertTrue(TitleSummary.paceLine(pace!, now: now).hasPrefix("at your pace, about 3 reading sessions, done "))
    }
}
