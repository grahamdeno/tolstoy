import CoreGraphics
import XCTest
@testable import Tolstoy

final class OnPhoneTests: XCTestCase {
    private func line(_ text: String, y: CGFloat, x: CGFloat = 0.1, width: CGFloat = 0.8) -> OnDeviceReader.Line {
        let words = text.split(separator: " ").enumerated().map { i, w in
            (String(w), CGRect(x: x + CGFloat(i) * 0.05, y: y, width: 0.04, height: 0.02))
        }
        return OnDeviceReader.Line(words: words, box: CGRect(x: x, y: y, width: width, height: 0.02), confidence: 0.9)
    }

    func testHeadersDroppedHyphensJoinedParagraphsSplit() {
        let lines = [
            line("ANNA KARENINA", y: 0.03, x: 0.4, width: 0.2),
            line("It was a long con-", y: 0.2),
            line("versation in the hall.", y: 0.225, width: 0.4),
            line("Then they went in.", y: 0.25, x: 0.14),
            line("212", y: 0.95, x: 0.48, width: 0.04),
        ]
        let page = OnDeviceReader.page(from: lines, recentEdges: ["annakarenina"])
        XCTAssertEqual(page.text, "It was a long conversation in the hall.\n\nThen they went in.")
        XCTAssertEqual(page.anchors.boxes.count, 12)
        XCTAssertEqual(page.anchors.chunkStarts, [0, 8])
    }

    func testAlignerFollowsInOrderAndSkipsMishearing() {
        let printed = [("Happy", 4, 0), ("families", 4, 1), ("are", 4, 2), ("all", 4, 3), ("alike", 4, 4)]
        let spoken = [("happy", 1.0), ("famlies", 1.4), ("are", 1.8), ("all", 2.0), ("alike", 2.3)]
        let map = NarrationAligner.align(spoken: spoken, printed: printed)
        XCTAssertEqual(map.map { Int($0[2]) }, [0, 2, 3, 4])
    }

    func testAlignerPicksUpAfterASkippedPassage() {
        var printed: [(String, Int, Int)] = [("Opening", 1, 0)]
        for i in 0..<100 { printed.append(("skipped\(i)", 1, i + 1)) }
        printed += [("remarkable", 2, 0), ("afternoon", 2, 1)]
        var spoken: [(String, Double)] = [("opening", 0)]
        for i in 0..<12 { spoken.append(("noise\(i)", Double(i + 1))) }
        spoken += [("remarkable", 20), ("afternoon", 21)]
        let map = NarrationAligner.align(spoken: spoken, printed: printed)
        XCTAssertEqual(map.last.map { Int($0[1]) }, 2)
    }

    func testMapFindsTheWordAtATime() {
        let map = NarrationMap(entries: [[1, 4, 0], [2, 4, 3], [3, 5, 0]])
        XCTAssertNil(map.word(at: 0.5))
        XCTAssertEqual(map.word(at: 2.5)?.word, 3)
        XCTAssertEqual(map.word(at: 9)?.page, 5)
    }

    func testNarrationFileRoundTrips() throws {
        let store = BookStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let id = UUID()
        try FileManager.default.createDirectory(at: store.folder(for: id), withIntermediateDirectories: true)
        let map = NarrationMap(entries: [[1, 2, 3]])
        try store.saveNarration(map, for: id, chapter: 4)
        XCTAssertEqual(store.loadNarration(for: id, chapter: 4), map)
    }

    func testPageNumbersAtTheEdgeAreRunningMatter() {
        XCTAssertTrue(OnDeviceReader.isRunningEdge(line("212", y: 0.95, x: 0.48, width: 0.04), recentEdges: []))
        XCTAssertFalse(OnDeviceReader.isRunningEdge(line("It was the best of times, it was the worst", y: 0.5), recentEdges: []))
    }
}
