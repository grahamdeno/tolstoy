import XCTest
@testable import Tolstoy

/// 0.70.0: leather and gilt, with oxblood used only as a printer would use red ink.
final class RubricationTests: XCTestCase {
    func testHeadingsAndInitial() {
        let chunks = ["PART II", "Chapter XIV",
                      "When Levin went into the house, the lamps were already lit in the drawing room, and his brother sat reading.",
                      "Outside, the snow."]
        let marks = Rubrication.marks(for: chunks)
        XCTAssertEqual(marks[0], .heading)
        XCTAssertEqual(marks[1], .heading)
        XCTAssertEqual(marks[2], .initial)
        XCTAssertNil(marks[3])
    }

    func testHeadingOnItsOwnLineIsSetApart() {
        let chunk = "CHAPTER I The Meaning of Life\nHuman beings live in the realm of meanings. We do not experience pure circumstances."
        let marks = Rubrication.marks(for: [chunk])
        XCTAssertEqual(marks[0], .headed(("CHAPTER I The Meaning of Life" as NSString).length + 1))
        XCTAssertNil(Rubrication.headedSplit("Short\ntext"))
    }

    func testSentenceIsNotAHeading() {
        XCTAssertFalse(Rubrication.isHeading("He stood in the doorway and said nothing at all."))
        XCTAssertTrue(Rubrication.isHeading("CHAPTER 1"))
        XCTAssertTrue(Rubrication.isHeading("The Return."))
        XCTAssertFalse(Rubrication.isHeading(String(repeating: "word ", count: 30)))
    }

    func testNoInitialForShortOrQuotedOpening() {
        XCTAssertNil(Rubrication.marks(for: ["Chapter 3", "“Yes,” she said, and the whole of the room seemed to turn toward her at once."])[1])
        XCTAssertEqual(Rubrication.marks(for: ["A short line"]), [0: .heading])
    }

    func testGoldMarksAreVisibleOnEveryPage() {
        for theme in ReaderTheme.allCases + [.matte, .matteNight] {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.gold, theme.paper), 3, theme.label)
        }
    }

    func testSpokenSentenceIsRubricated() {
        let text = "One. Two three. Four."
        let result = ReadAlong.rubricated(text, current: NSRange(location: 5, length: 10), red: .red, gold: .yellow)
        let runs = result.runs.filter { $0.underlineStyle != nil }
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(String(result[runs[0].range].characters), "Two three.")
    }
}
