import XCTest
@testable import Tolstoy

final class MemoryTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ p: Int) -> ReadingPosition { ReadingPosition(page: p, chunk: 0) }

    func testCloseStretchesJoinAndShortOnesDrop() {
        var list = SittingLog.adding([], start: t0, end: t0.addingTimeInterval(600), to: at(3))
        list = SittingLog.adding(list, start: t0.addingTimeInterval(900), end: t0.addingTimeInterval(1500), to: at(5))
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].to, at(5))
        XCTAssertEqual(list[0].duration, 1500, accuracy: 0.1)
        list = SittingLog.adding(list, start: t0.addingTimeInterval(5000), end: t0.addingTimeInterval(5010), to: at(6))
        XCTAssertEqual(list.count, 1, "under 20 seconds is not a sitting")
        list = SittingLog.adding(list, start: t0.addingTimeInterval(5000), end: t0.addingTimeInterval(5600), to: at(7))
        XCTAssertEqual(list.count, 2)
    }

    func testTimeOfDay() {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 13
        let cal = Calendar.current
        c.hour = 8; XCTAssertEqual(TimeOfDay(cal.date(from: c)!), .morning)
        c.hour = 14; XCTAssertEqual(TimeOfDay(cal.date(from: c)!), .afternoon)
        c.hour = 20; XCTAssertEqual(TimeOfDay(cal.date(from: c)!), .evening)
        c.hour = 2; XCTAssertEqual(TimeOfDay(cal.date(from: c)!), .night)
    }

    func testTimeOfDayBrightnessStepsDown() {
        let lum = TimeOfDay.allCases.map { $0.rgb.relativeLuminance }
        XCTAssertEqual(lum, lum.sorted(by: >))
    }

    func testRibbonLengthFollowsPlace() {
        XCTAssertGreaterThan(WantRibbon.length(for: 1), WantRibbon.length(for: 2))
        XCTAssertEqual(WantRibbon.length(for: 9), WantRibbon.length(for: 20))
    }

    func testSittingsAndBoundRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = BookStore(root: root)
        let id = UUID()
        try FileManager.default.createDirectory(at: store.sittingsURL(for: id).deletingLastPathComponent(), withIntermediateDirectories: true)
        let list = [Sitting(start: t0, end: t0.addingTimeInterval(60), to: at(1))]
        try store.saveSittings(list, for: id)
        XCTAssertEqual(store.loadSittings(for: id), list)
        try store.saveBound(BoundNote(note: "Read it in winter", hideDates: true), for: id)
        XCTAssertEqual(store.loadBound(for: id)?.note, "Read it in winter")
    }
}
