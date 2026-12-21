import XCTest
@testable import Tolstoy

/// 0.73.0: each mismatch says what's wrong in plain words and offers the fix that fits.
final class EditionProblemTests: XCTestCase {
    func testShortRecordingOffersTheFullRecording() {
        var f = EditionCheck.Facts()
        f.audioSeconds = 4 * 3600
        f.textSeconds = 35 * 3600
        let p = EditionProblem.from(f, reasons: ["…probably abridged."])
        XCTAssertEqual(p.verdict, "Your recording is shortened")
        XCTAssertEqual(p.fix, .fullRecording)
        XCTAssertTrue(p.why.contains("most of the text"))
        XCTAssertEqual(p.keep, "Keep the short one")
    }

    func testLongRecordingOffersTheFullEbook() {
        var f = EditionCheck.Facts()
        f.audioSeconds = 20 * 3600
        f.textSeconds = 5 * 3600
        XCTAssertEqual(EditionProblem.from(f, reasons: ["…"]).fix, .fullText)
    }

    func testTranslationsAndWordChecks() {
        let f = EditionCheck.Facts()
        XCTAssertEqual(EditionProblem.from(f, reasons: ["Different translations: the paper copy is A; the ebook is B."]).verdict,
                       "Different translations")
        XCTAssertEqual(EditionProblem.from(f, reasons: []).verdict, "The words don't match")
    }
}
