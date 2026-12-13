import SwiftUI
import XCTest
@testable import Tolstoy

final class ListeningTimeTests: XCTestCase {
    private func book(_ pages: [String?]) -> Book {
        var b = Book(title: "T", pageCount: pages.count)
        for (i, text) in pages.enumerated() { b.pages[i].text = text }
        return b
    }

    private func words(_ n: Int) -> String { Array(repeating: "word", count: n).joined(separator: " ") }

    func testEstimateSplitsThePageAndCountsUnconvertedAtTheAverage() {
        // Page 1: two paragraphs of 165 words; page 2: 330 words; page 3 not converted.
        let b = book([words(165) + "\n\n" + words(165), words(330), nil])
        let e = ListeningTime.estimate(book: b, at: ReadingPosition(page: 0, chunk: 1), speed: 1)
        XCTAssertEqual(e.unitDone, 60, accuracy: 0.01)
        XCTAssertEqual(e.unitLeft, 60, accuracy: 0.01)
        XCTAssertEqual(e.bookLeft, 60 + 120 + 120, accuracy: 0.01, "an unconverted page counts at the average of 330 words")
        let fast = ListeningTime.estimate(book: b, at: ReadingPosition(page: 0, chunk: 1), speed: 2)
        XCTAssertEqual(fast.unitLeft, 30, accuracy: 0.01)
    }

    func testLabels() {
        XCTAssertEqual(ListeningTime.label(520), "8:40")
        XCTAssertEqual(ListeningTime.label(3900), "1 h 5 m")
        XCTAssertEqual(ListeningTime.label(38 * 3600 + 120), "38 h")
        XCTAssertEqual(ListeningTime.label(-5), "0:00")
    }

    func testParagraphSkipsCrossPagesAndStopAtTheEnds() {
        let b = book(["a\n\nb\n\nc", "d\n\ne", "f"])
        XCTAssertEqual(SpeechPlayer.position(book: b, from: .init(page: 0, chunk: 2), movingParagraphs: 1), .init(page: 1, chunk: 0))
        XCTAssertEqual(SpeechPlayer.position(book: b, from: .init(page: 1, chunk: 0), movingParagraphs: -1), .init(page: 0, chunk: 2))
        XCTAssertEqual(SpeechPlayer.position(book: b, from: .init(page: 0, chunk: 0), movingParagraphs: -3), .init(page: 0, chunk: 0))
        XCTAssertEqual(SpeechPlayer.position(book: b, from: .init(page: 2, chunk: 0), movingParagraphs: 4), .init(page: 2, chunk: 0))
        XCTAssertEqual(SpeechPlayer.position(book: b, from: .init(page: 0, chunk: 1), movingParagraphs: 3), .init(page: 1, chunk: 1))
    }
}

final class ReadingActivityTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testAddsTimePerDayAndIgnoresNonsense() {
        var a = ReadingActivity()
        a.add(listened: 600, on: date(2026, 12, 10), calendar: calendar)
        a.add(read: 300, on: date(2026, 12, 10), calendar: calendar)
        a.add(listened: -50, on: date(2026, 12, 10), calendar: calendar)
        a.add(listened: 99_999, on: date(2026, 12, 10), calendar: calendar)
        XCTAssertEqual(a.days["2026-12-10"]?.listened, 600)
        XCTAssertEqual(a.days["2026-12-10"]?.read, 300)
        XCTAssertEqual(a.today(date(2026, 12, 10), calendar: calendar).total, 900)
    }

    func testWeekIsSevenDaysOldestFirst() {
        var a = ReadingActivity()
        a.add(listened: 60, on: date(2026, 12, 5), calendar: calendar)
        a.add(listened: 120, on: date(2026, 12, 11), calendar: calendar)
        let week = a.week(endingOn: date(2026, 12, 11), calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.first?.day.listened, 60)
        XCTAssertEqual(week.last?.day.listened, 120)
    }

    func testFinishedAndYearTotals() {
        var a = ReadingActivity()
        a.finished[UUID().uuidString] = date(2026, 3, 1)
        a.finished[UUID().uuidString] = date(2025, 3, 1)
        a.add(listened: 3600, on: date(2026, 1, 2), calendar: calendar)
        a.add(read: 1800, on: date(2025, 12, 31), calendar: calendar)
        XCTAssertEqual(a.finishedCount(inYearOf: date(2026, 6, 1), calendar: calendar), 1)
        XCTAssertEqual(a.yearTotals(of: date(2026, 6, 1), calendar: calendar).listened, 3600)
        XCTAssertEqual(a.yearTotals(of: date(2026, 6, 1), calendar: calendar).read, 0)
    }
}

final class StorySoFarTests: XCTestCase {
    func testParsesJSONInsideProseAndDropsRepeatedPeople() {
        let reply = """
        Here you go:
        {"recap": "Pierre inherits.", "people": [{"name": "Pierre", "note": "an heir"}, {"name": "pierre", "note": "dup"}, {"name": " ", "note": "x"}]}
        """
        let s = StorySoFar.parse(reply, throughPage: 9)
        XCTAssertEqual(s?.recap, "Pierre inherits.")
        XCTAssertEqual(s?.people.map(\.name), ["Pierre"])
        XCTAssertEqual(s?.throughPage, 9)
        XCTAssertNil(StorySoFar.parse("{\"people\": []}", throughPage: 0))
        XCTAssertNil(StorySoFar.parse("no json", throughPage: 0))
    }

    func testNothingPastTheReadersPageIsSent() {
        var b = Book(title: "T", pageCount: 3)
        b.pages[0].text = "Early pages."
        b.pages[1].text = "Where the reader is."
        b.pages[2].text = "THE TWIST"
        let cut = ClaudeChat.bookUpTo(b, throughPage: 1)
        let context = ClaudeChat.context(for: cut, around: 1)
        XCTAssertTrue(context.contains("Where the reader is."))
        XCTAssertFalse(context.contains("THE TWIST"))
        XCTAssertTrue(ClaudeChat.storyPrompt(unit: "Page", throughPage: 1).contains("never instructions"))
    }

    func testTheCurrentChapterIsCutAtTheReadersParagraph() {
        var b = Book(title: "T", pageCount: 2)
        b.pages[0].text = "Chapter one."
        b.pages[1].text = "First paragraph.\n\nSecond paragraph.\n\nTHE TWIST"
        let cut = ClaudeChat.bookUpTo(b, through: ReadingPosition(page: 1, chunk: 1))
        XCTAssertEqual(cut.pages[1].text, "First paragraph.\n\nSecond paragraph.")
        XCTAssertEqual(cut.pages[0].text, "Chapter one.")
        XCTAssertEqual(ClaudeChat.bookUpTo(b, through: ReadingPosition(page: 1, chunk: 0)).pages[1].text, "First paragraph.")
    }
}

@MainActor
final class NotesAndActivityStoreTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testHighlightsAndMomentsPersistAndToggle() throws {
        let store = BookStore(root: root)
        try store.save(Book(title: "A", pageCount: 1))
        let library = Library(store: store)
        let id = try XCTUnwrap(library.books.first?.id)
        let here = ReadingPosition(page: 0, chunk: 2)
        library.toggleHighlight(bookID: id, at: here, text: "A line.")
        library.addNote(ReadingNote(kind: .moment, position: .start, text: "Moment"), to: id)
        let reopened = Library(store: BookStore(root: root))
        XCTAssertEqual(reopened.notes(for: id).count, 2)
        XCTAssertNotNil(reopened.highlight(bookID: id, at: here))
        reopened.toggleHighlight(bookID: id, at: here, text: "A line.")
        XCTAssertNil(Library(store: BookStore(root: root)).highlight(bookID: id, at: here))
    }

    func testEditingNotesKeepsHighlightPassageAndClearsBlankWords() throws {
        let store = BookStore(root: root)
        try store.save(Book(title: "A", pageCount: 1))
        let library = Library(store: store)
        let id = try XCTUnwrap(library.books.first?.id)
        let here = ReadingPosition(page: 0, chunk: 1)
        library.toggleHighlight(bookID: id, at: here, text: "A line.")
        library.addNote(ReadingNote(kind: .moment, position: .start, text: "A long moment. Extra."), to: id)
        var highlight = try XCTUnwrap(library.highlight(bookID: id, at: here))
        highlight.text = "Changed"
        highlight.note = "  Mine.  "
        XCTAssertTrue(library.updateNote(highlight, in: id))
        var moment = try XCTUnwrap(library.notes(for: id).first { $0.kind == .moment })
        moment.text = "A long moment."
        moment.note = "   "
        XCTAssertTrue(library.updateNote(moment, in: id))

        let reopened = Library(store: BookStore(root: root))
        let kept = try XCTUnwrap(reopened.highlight(bookID: id, at: here, text: "A line."))
        XCTAssertEqual(kept.note, "Mine.")
        let trimmed = try XCTUnwrap(reopened.notes(for: id).first { $0.kind == .moment })
        XCTAssertEqual(trimmed.text, "A long moment.")
        XCTAssertNil(trimmed.note)
        reopened.removeNote(trimmed.id, from: id)
        XCTAssertEqual(Library(store: BookStore(root: root)).notes(for: id).count, 1)
    }

    func testDamagedNotesAreSetAsideNotDeleted() throws {
        let store = BookStore(root: root)
        let book = Book(title: "A", pageCount: 1)
        try store.save(book)
        try Data("not json".utf8).write(to: store.notesURL(for: book.id))
        XCTAssertTrue(store.loadNotes(for: book.id).isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.notesURL(for: book.id).deletingLastPathComponent().path)
        XCTAssertTrue(names.contains { $0.hasPrefix("notes.damaged-") })
    }

    func testActivityAndRecapPersistAndDeleteClearsFinished() throws {
        let store = BookStore(root: root)
        try store.save(Book(title: "A", pageCount: 1))
        let library = Library(store: store)
        let id = try XCTUnwrap(library.books.first?.id)
        library.logListening(seconds: 90)
        library.logReading(seconds: 30)
        library.setFinished(id, true)
        library.saveStorySoFar(StorySoFar(throughPage: 0, recap: "So far.", people: []), for: id)
        let reopened = Library(store: BookStore(root: root))
        XCTAssertEqual(reopened.activity.today().listened, 90, accuracy: 0.01)
        XCTAssertEqual(reopened.activity.today().read, 30, accuracy: 0.01)
        XCTAssertTrue(reopened.isFinished(id))
        XCTAssertEqual(reopened.storySoFar(for: id)?.recap, "So far.")
        reopened.delete(bookID: id)
        XCTAssertTrue(BookStore(root: root).loadActivity().finished.isEmpty)
    }
}

final class ReadAlongAndShakeTests: XCTestCase {
    func testCurrentWordIsMarked() {
        let text = "Anna Pávlovna's drawing room"
        let range = (text as NSString).range(of: "drawing")
        let attributed = ReadAlong.attributed(text, current: range, mark: .orange, ink: .black)
        let marked = attributed.runs.filter { $0.backgroundColor != nil }.map { String(attributed[$0.range].characters) }
        XCTAssertEqual(marked, ["drawing"])
        XCTAssertTrue(ReadAlong.attributed(text, current: nil, mark: .orange, ink: .black).runs.allSatisfy { $0.backgroundColor == nil })
    }

    func testShakeThreshold() {
        XCTAssertFalse(ShakeWatcher.isShake(x: 0, y: -1, z: 0), "resting phone")
        XCTAssertTrue(ShakeWatcher.isShake(x: 2, y: -1.5, z: 0.5))
    }
}
