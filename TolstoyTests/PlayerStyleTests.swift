import UIKit
import XCTest
@testable import Tolstoy

final class PlayerStyleTests: XCTestCase {
    func testIndigoTextPairsPassAA() {
        XCTAssertGreaterThanOrEqual(Contrast.ratio(PlayerStyle.indigoLight, RGB(hex: 0xFFFFFF)), 4.5)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(PlayerStyle.indigoDark, RGB(hex: 0x0A0830)), 4.5)
    }

    func testGreyScansHaveNoTint() {
        XCTAssertFalse(CoverTint.isColourful(RGB(hex: 0xF4F4F2)))
        XCTAssertFalse(CoverTint.isColourful(RGB(hex: 0x808080)))
        XCTAssertTrue(CoverTint.isColourful(RGB(hex: 0x6E2430)))
    }

    func testAverageColourOfAPlainImage() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor(red: 0.43, green: 0.14, blue: 0.19, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let avg = CoverTint.average(image)
        XCTAssertNotNil(avg)
        XCTAssertTrue(avg.map(CoverTint.isColourful) ?? false)
    }
}
