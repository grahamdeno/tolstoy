import XCTest
@testable import Tolstoy

final class ReadingStatsTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.firstWeekday = 1
        c.locale = Locale(identifier: "en_US")
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testTimeIsRecordedByHourAndOldFilesStillRead() throws {
        var activity = ReadingActivity()
        activity.add(listened: 7200, on: date(2026, 12, 8, 21), calendar: calendar)   // a Tuesday evening
        XCTAssertEqual(activity.slots?[ReadingActivity.slotKey(weekday: 3, hour: 21)], 7200)
        XCTAssertEqual(ReadingStats.favoriteTime(activity, calendar: calendar), "Tuesday evenings")
        let old = #"{"days":{"2026-12-01":{"listened":60,"read":0}},"finished":{}}"#
        let decoded = try JSONDecoder().decode(ReadingActivity.self, from: Data(old.utf8))
        XCTAssertNil(decoded.slots, "activity.json from before 0.19.0 still reads")
    }

    func testWeeksMonthsAndDays() {
        var activity = ReadingActivity()
        activity.add(listened: 3600, on: date(2026, 12, 10), calendar: calendar)
        activity.add(read: 1200, on: date(2026, 12, 11), calendar: calendar)
        activity.finished["x"] = date(2026, 11, 20)
        let weeks = ReadingStats.weeks(activity, now: date(2026, 12, 12), calendar: calendar)
        XCTAssertEqual(weeks.count, 12)
        XCTAssertEqual(weeks.last?.listened, 3600)
        XCTAssertEqual(weeks.last?.read, 1200)
        let months = ReadingStats.finishedByMonth(activity, now: date(2026, 12, 12), calendar: calendar)
        XCTAssertEqual(months.count, 12)
        XCTAssertEqual(months[10].finished, 1, "November")
        XCTAssertEqual(ReadingStats.activeDays(activity, inMonthOf: date(2026, 12, 1), calendar: calendar), [10, 11])
        XCTAssertEqual(ReadingStats.slots(activity).count, 56, "7 days by 8 three-hour blocks")
    }

    @MainActor
    func testProfileSummarySendsTitlesNeverTextOrAudiobooks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        var book = Book(title: "Anna Karenina", pageCount: 1)
        book.pages[0].text = "Happy families are all alike."
        try store.save(book)
        var audio = Book(title: "Secret Audiobook", pageCount: 1)
        audio.pages[0].text = "Chapter 1"
        try store.save(audio)
        try store.saveAudioInfo(AudioInfo(fileName: "source.m4b", duration: 100, chapters: [AudioChapter(title: "Chapter 1", start: 0)]), for: audio.id)
        let library = Library(store: store)
        library.setKind(.book, for: book.id)
        library.toggleWant(book.id)
        let shelf = try XCTUnwrap(library.addShelf(named: "Narrated only"))
        library.move(bookID: audio.id, toShelf: shelf)
        let summary = ReaderProfile.summary(library: library)
        XCTAssertTrue(summary.contains("Anna Karenina"))
        XCTAssertFalse(summary.contains("Happy families"), "no book text")
        XCTAssertFalse(summary.contains("Secret Audiobook"), "no audiobook titles")
        XCTAssertFalse(summary.contains("Narrated only"), "a shelf holding only audiobooks isn't sent")
        library.setKind(.document, for: book.id)
        XCTAssertFalse(ReaderProfile.summary(library: library).contains("Anna Karenina"), "documents aren't sent")
        XCTAssertEqual(ReaderProfile.clean("Line one\nSay: \"hi\""), "Line one Say: 'hi'")
    }
}
