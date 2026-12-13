import XCTest
@testable import Tolstoy

final class MatteTests: XCTestCase {
    override func tearDown() { Look.shared.paper = false; Look.shared.greyscale = false }

    func testMattePagesMeetAA() {
        for theme in [ReaderTheme.matte, .matteNight] {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.ink, theme.paper), 7, "\(theme) body text")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.secondary, theme.paper), 4.5, "\(theme) secondary")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.accent, theme.paper), 4.5, "\(theme) accent")
        }
        XCTAssertGreaterThanOrEqual(Contrast.ratio(Paper.onAccentLight, Paper.accentLight), 4.5)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(Paper.onAccentDark, Paper.accentDark), 4.5)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(Paper.warningLight, Paper.paperLight), 4.5)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(Paper.warningDark, Paper.paperDark), 4.5)
    }

    func testMatteMutesAndGreyscaleRemovesColour() {
        let indigo = RGB(hex: 0x4F3FF0)
        let muted = Paper.matte(indigo)
        XCTAssertLessThan(max(muted.r, muted.g, muted.b) - min(muted.r, muted.g, muted.b),
                          max(indigo.r, indigo.g, indigo.b) - min(indigo.r, indigo.g, indigo.b))
        Look.shared.greyscale = true
        let grey = Paper.matte(indigo)
        XCTAssertEqual(grey.r, grey.g, accuracy: 0.0001)
        XCTAssertEqual(grey.g, grey.b, accuracy: 0.0001)
    }

    func testMatteChoosesTheReadingPage() {
        Look.shared.paper = true
        XCTAssertEqual(ReaderTheme.resolved(stored: .sepia, dark: false), .matte)
        XCTAssertEqual(ReaderTheme.resolved(stored: nil, dark: true), .matteNight)
        Look.shared.paper = false
        XCTAssertEqual(ReaderTheme.resolved(stored: .sepia, dark: true), .sepia)
        XCTAssertFalse(ReaderTheme.allCases.contains(.matte))
    }
}
