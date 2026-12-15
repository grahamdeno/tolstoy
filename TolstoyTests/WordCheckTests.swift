import XCTest
@testable import Tolstoy

/// 0.61.7: the word check's matching, without audio.
final class WordCheckTests: XCTestCase {
    private let garnett = "Happy families are all alike; every unhappy family is unhappy in its own way. Everything was in confusion in the Oblonskys' house. The wife had discovered that the husband was carrying on an intrigue with a French girl, who had been a governess in their family."
    private let pevear = "All happy families are alike; each unhappy family is unhappy in its own way. All was confusion in the Oblonskys' house. The wife had found out that the husband was having an affair with their former French governess."

    func testSameTextScoresHigh() {
        let text = WordMatch.trigrams(WordMatch.words(garnett))
        let heard = WordMatch.words("every unhappy family is unhappy in its own way everything was in confusion in the oblonskys house the wife had discovered that the husband")
        XCTAssertGreaterThan(WordMatch.share(spoken: heard, in: text) ?? 0, 0.8)
    }

    func testOtherTranslationScoresLow() {
        let text = WordMatch.trigrams(WordMatch.words(garnett))
        let heard = WordMatch.words(pevear)
        XCTAssertLessThan(WordMatch.share(spoken: heard, in: text) ?? 1, 0.45)
    }

    func testVerdicts() {
        XCTAssertEqual(WordMatch.verdict([0.7, 0.6, 0.65]), .same)
        XCTAssertEqual(WordMatch.verdict([0.05, 0.1, 0.12]), .different)
        XCTAssertEqual(WordMatch.verdict([0.7, 0.05, 0.7]), .unsure)
        XCTAssertEqual(WordMatch.verdict([nil, nil, nil]), .unsure)
    }

    func testTooLittleHeardIsNil() {
        XCTAssertNil(WordMatch.share(spoken: ["a", "b", "c"], in: []))
    }
}
