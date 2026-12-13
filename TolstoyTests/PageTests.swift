import XCTest
@testable import Tolstoy

final class PageTests: XCTestCase {
    func testWordsAndOffsets() {
        let w = Anchoring.words(in: "It was  late.\nThe end")
        XCTAssertEqual(w.map(\.word), ["It", "was", "late.", "The", "end"])
        XCTAssertEqual(w.map(\.offset), [0, 3, 8, 14, 18])
        XCTAssertEqual(Anchoring.wordIndex(in: "It was late.", at: 4), 1)
    }

    func testAlignmentSkipsMisreadWords() {
        let text = ["Happy", "families", "are", "all", "alike;"]
        let printed = ["Happv", "families", "are", "all", "alike"]
        XCTAssertEqual(Anchoring.align(text: text, printed: printed), [nil, 1, 2, 3, 4])
    }

    func testGlowFallsBackToTheLine() {
        let anchors = PageAnchors(boxes: [[0.1, 0.2, 0.1, 0.02], nil], chunkStarts: [0])
        XCTAssertEqual(anchors.glow(word: 0)?.exact, true)
        let line = anchors.glow(word: 1)
        XCTAssertEqual(line?.exact, false)
        XCTAssertEqual(line?.rect.minY ?? 0, 0.2, accuracy: 0.001)
        XCTAssertEqual(anchors.matchRate, 0.5)
    }

    func testNearestPrintedWord() {
        let anchors = PageAnchors(boxes: [[0.1, 0.1, 0.1, 0.02], [0.3, 0.1, 0.1, 0.02], [0.1, 0.5, 0.1, 0.02]], chunkStarts: [0, 2])
        XCTAssertEqual(anchors.word(near: CGPoint(x: 0.35, y: 0.11))?.word, 1)
        let second = anchors.word(near: CGPoint(x: 0.15, y: 0.51))
        XCTAssertEqual(second?.chunk, 1)
        XCTAssertEqual(second?.word, 0)
        XCTAssertNil(anchors.word(near: CGPoint(x: 0.9, y: 0.9)))
    }

    func testSampleScanDraws() {
        let scan = FirstPageView.makeScan()
        XCTAssertEqual(scan.size.width, 900)
    }
}
