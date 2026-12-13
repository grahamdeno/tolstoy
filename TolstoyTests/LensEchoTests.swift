import XCTest
@testable import Tolstoy

final class LensEchoTests: XCTestCase {
    func testCosineDistance() {
        XCTAssertEqual(Echoes.cosineDistance([1, 0], [1, 0]), 0, accuracy: 0.0001)
        XCTAssertEqual(Echoes.cosineDistance([1, 0], [0, 1]), 1, accuracy: 0.0001)
        XCTAssertEqual(Echoes.cosineDistance([1, 0], [-1, 0]), 2, accuracy: 0.0001)
        XCTAssertEqual(Echoes.cosineDistance([], []), 2)
    }

    func testDepthsInOrder() {
        XCTAssertEqual(LensView.Depth.allCases.map(\.title), ["Shelf", "Book", "Sentence"])
    }
}
