import XCTest
@testable import Tolstoy

final class TapWordTests: XCTestCase {
    func testSpeechStartsAtTheStartOfTheTappedWord() {
        let text = "It was the best of times."
        let tail = SpeechPlayer.tail(of: text, from: 13)   // inside "best"
        XCTAssertEqual(tail?.text, "best of times.")
        XCTAssertEqual(tail?.offset, 11)
        XCTAssertNil(SpeechPlayer.tail(of: text, from: 1), "the first word is just the paragraph")
        XCTAssertNil(SpeechPlayer.tail(of: text, from: 200))
        XCTAssertEqual(SpeechPlayer.tail(of: "Say 🙂hello now", from: 6)?.text, "🙂hello now", "emoji stay whole")
    }

    func testTapFindsALaterWordFurtherRightAndLower() throws {
        let text = String(repeating: "Several words fill this paragraph across lines. ", count: 6)
        let first = try XCTUnwrap(WordHit.characterIndex(in: text, at: CGPoint(x: 2, y: 4), width: 300,
                                                         fontSize: 18, weight: .regular, lineSpacing: 6))
        let later = try XCTUnwrap(WordHit.characterIndex(in: text, at: CGPoint(x: 150, y: 60), width: 300,
                                                         fontSize: 18, weight: .regular, lineSpacing: 6))
        XCTAssertEqual(first, 0)
        XCTAssertGreaterThan(later, 20)
        XCTAssertNil(WordHit.characterIndex(in: text, at: CGPoint(x: 5, y: 5000), width: 300,
                                            fontSize: 18, weight: .regular, lineSpacing: 6), "below the text")
    }
}
