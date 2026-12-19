import XCTest
@testable import Tolstoy

/// 0.67.0: where a new book goes in the reading order.
final class PlacementTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID(), done = UUID(), new1 = UUID(), new2 = UUID()

    /// New books written down first (as placeAll does), then the reader's order, a finished book among them.
    private var order: [UUID] { [new1, new2, a, b, done, c, d] }
    private var shown: Set<UUID> { [new1, new2, a, b, c, d] }

    func testAShortReadingOrderDoesNotAskWhereABookGoes() {
        XCTAssertFalse(PlacementAsk.shouldAsk(existingUnfinished: 0))
        XCTAssertFalse(PlacementAsk.shouldAsk(existingUnfinished: 2))
        XCTAssertTrue(PlacementAsk.shouldAsk(existingUnfinished: PlacementAsk.askAfterExistingBooks))
    }

    func testAScannedPDFNeedsClaudeOnlyWhenThePhoneHasNotFinishedIt() {
        XCTAssertFalse(ScannedBooks.needsClaude(isAudio: true, isEPUB: false, isPaperOnly: false, fullyConverted: false, hardPages: false))
        XCTAssertFalse(ScannedBooks.needsClaude(isAudio: false, isEPUB: true, isPaperOnly: false, fullyConverted: false, hardPages: false))
        XCTAssertFalse(ScannedBooks.needsClaude(isAudio: false, isEPUB: false, isPaperOnly: true, fullyConverted: false, hardPages: false))
        XCTAssertTrue(ScannedBooks.needsClaude(isAudio: false, isEPUB: false, isPaperOnly: false, fullyConverted: false, hardPages: false))
        XCTAssertFalse(ScannedBooks.needsClaude(isAudio: false, isEPUB: false, isPaperOnly: false, fullyConverted: true, hardPages: false))
        XCTAssertTrue(ScannedBooks.needsClaude(isAudio: false, isEPUB: false, isPaperOnly: false, fullyConverted: true, hardPages: true))
    }

    func testReadNextPutsTheBatchAtTheTopInItsOwnOrder() {
        XCTAssertEqual(WantList.placing([new1, new2], at: .next, in: order, shown: shown), [new1, new2, a, b, done, c, d])
    }

    func testReadLastPutsTheBatchAfterTheLastShownBook() {
        let trailingHidden = order + [UUID()]
        let placed = WantList.placing([new1, new2], at: .last, in: trailingHidden, shown: shown)
        XCTAssertEqual(Array(placed.prefix(7)), [a, b, done, c, d, new1, new2])
        XCTAssertEqual(placed.count, trailingHidden.count, "nothing is lost")
    }

    func testMiddleGoesHalfwayDownTheShownBooks() {
        // Shown without the batch: a, b, c, d. Halfway is before c; the finished book keeps its place.
        XCTAssertEqual(WantList.placing([new1, new2], at: .middle, in: order, shown: shown), [a, b, done, new1, new2, c, d])
    }

    func testMiddleOfAnEmptyOrderIsTheTop() {
        XCTAssertEqual(WantList.placing([new1], at: .middle, in: [new1], shown: [new1]), [new1])
    }

    func testMiddleOfOneBookGoesBeforeIt() {
        XCTAssertEqual(WantList.placing([new1], at: .middle, in: [new1, a], shown: [new1, a]), [new1, a])
    }

    func testEveryIdIsKeptOnce() {
        for p in WantList.Placement.allCases {
            let placed = WantList.placing([new2], at: p, in: order, shown: shown)
            XCTAssertEqual(Set(placed), Set(order), "\(p)")
            XCTAssertEqual(placed.count, order.count, "\(p)")
        }
    }
}
