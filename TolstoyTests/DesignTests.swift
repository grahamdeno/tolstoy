import XCTest
@testable import Tolstoy

final class ContrastTests: XCTestCase {
    func testBlackOnWhiteIsTwentyOne() {
        let ratio = Contrast.ratio(RGB(hex: 0x000000), RGB(hex: 0xFFFFFF))
        XCTAssertEqual(ratio, 21.0, accuracy: 0.01)
    }

    func testReaderThemesMeetContrast() {
        for theme in ReaderTheme.allCases {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.ink, theme.paper), 4.5, theme.label)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.secondary, theme.paper), 4.5, theme.label)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.accent, theme.paper), 4.5, theme.label)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.ink, theme.highlight), 4.5, theme.label)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.ink, theme.surface), 4.5, theme.label)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.secondary, theme.surface), 4.5, theme.label)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.warning, theme.paper), 4.5, theme.label)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.warning, theme.surface), 4.5, theme.label)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.paper, theme.accent), 4.5, "\(theme.label) play glyph")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.accent, theme.track), 3.0, "\(theme.label) progress")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.hairline, theme.paper), 3.0, theme.label)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(theme.hairline, theme.surface), 3.0, theme.label)
        }
    }

    func testCoverFoilMeetsContrast() {
        for cloth in CoverCloth.allCases {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(cloth.foil, cloth.cloth), 4.5)
        }
    }
}

final class ReadingChoiceTests: XCTestCase {
    func testTextSizesGrow() {
        let multipliers = ReaderTextSize.allCases.map(\.multiplier)
        XCTAssertEqual(multipliers, multipliers.sorted())
        XCTAssertEqual(ReaderTextSize.standard.multiplier, CGFloat(1))
    }

    func testLeadingGrows() {
        let fractions = ReaderLeading.allCases.map(\.fraction)
        XCTAssertEqual(fractions, fractions.sorted())
    }

    func testThemeFollowsAppearanceUntilAChoiceIsStored() {
        XCTAssertEqual(ReaderTheme.resolved(stored: nil, dark: false), .paper)
        XCTAssertEqual(ReaderTheme.resolved(stored: nil, dark: true), .ink)
        XCTAssertEqual(ReaderTheme.resolved(stored: .sepia, dark: true), .sepia)
    }

    func testReadingChoicesPersist() async {
        let name = "tolstoy-reading-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        let again: (ReaderTextSize, ReaderLeading, ReaderTheme?) = await MainActor.run {
            let settings = AppSettings(defaults: defaults)
            XCTAssertNil(settings.readerTheme)
            XCTAssertEqual(settings.readerTextSize, .standard)
            settings.readerTextSize = .larger
            settings.readerLeading = .open
            settings.readerTheme = .sepia
            let reloaded = AppSettings(defaults: defaults)
            return (reloaded.readerTextSize, reloaded.readerLeading, reloaded.readerTheme)
        }
        XCTAssertEqual(again.0, .larger)
        XCTAssertEqual(again.1, .open)
        XCTAssertEqual(again.2, .some(.sepia))
    }
}

final class CoverClothTests: XCTestCase {
    func testMonogramSkipsALeadingArticle() {
        XCTAssertEqual(CoverCloth.monogram(for: "The Idiot"), "I")
        XCTAssertEqual(CoverCloth.monogram(for: "A Tale of Two Cities"), "T")
        XCTAssertEqual(CoverCloth.monogram(for: "Anna Karenina"), "A")
        XCTAssertEqual(CoverCloth.monogram(for: "the"), "T")
        XCTAssertEqual(CoverCloth.monogram(for: "  "), "T")
        XCTAssertEqual(CoverCloth.monogram(for: "..."), "T")
    }

    func testClothIsStableForATitle() {
        XCTAssertEqual(CoverCloth.cloth(for: "War and Peace"), CoverCloth.cloth(for: "War and Peace"))
        XCTAssertEqual(CoverCloth.cloth(for: "War and Peace"), CoverCloth.cloth(for: "war and peace"))
    }
}

final class PageRunTests: XCTestCase {
    func testEmpty() {
        XCTAssertEqual(PageRun.runs(in: [], givingUpAfter: 3), [])
    }

    func testWaitingPagesCollapse() {
        let pages = (0..<4).map { PageText(index: $0, text: nil) }
        XCTAssertEqual(PageRun.runs(in: pages, givingUpAfter: 3), [.waiting(0...3)])
    }

    func testConvertedPageSplitsAWaitingRange() {
        var pages = (0..<4).map { PageText(index: $0, text: nil) }
        pages[1].text = "Hello"
        let runs = PageRun.runs(in: pages, givingUpAfter: 3)
        XCTAssertEqual(runs, [
            .waiting(0...0),
            .converted(pages[1]),
            .waiting(2...3),
        ])
    }

    func testBlankTextIsConverted() {
        let page = PageText(index: 0, text: "")
        XCTAssertEqual(PageRun.runs(in: [page], givingUpAfter: 3), [.converted(page)])
    }

    func testFailuresBelowTheLimitStayWaiting() {
        var page = PageText(index: 2, text: nil)
        page.failedAttempts = 2
        XCTAssertEqual(PageRun.runs(in: [page], givingUpAfter: 3), [.waiting(2...2)])
    }

    func testGivingUpMarksThePageFailedAndSplitsTheRange() {
        var pages = (0..<3).map { PageText(index: $0, text: nil) }
        pages[1].failedAttempts = 3
        let runs = PageRun.runs(in: pages, givingUpAfter: 3)
        XCTAssertEqual(runs, [
            .waiting(0...0),
            .failed(pages[1]),
            .waiting(2...2),
        ])
    }
}
