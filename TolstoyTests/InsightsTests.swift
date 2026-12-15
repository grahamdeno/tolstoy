import XCTest
@testable import Tolstoy

final class InsightsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func book(_ title: String, added: Double, sittings: [(Double, Double, Double)], finished: Double? = nil,
                      notes: Int = 0) -> InsightsSnapshot.BookInfo {
        var b = InsightsSnapshot.BookInfo(id: UUID(), title: title, author: nil,
                                          added: now.addingTimeInterval(-added * Insights.day),
                                          finished: finished.map { now.addingTimeInterval(-$0 * Insights.day) })
        b.sittings = sittings.map { .init(start: now.addingTimeInterval(-$0.0 * Insights.day),
                                          end: now.addingTimeInterval(-$0.0 * Insights.day + $0.1 * 60), at: $0.2) }
        b.notes = (0..<notes).map { (at: 0.5, text: "note \($0)") }
        return b
    }

    func testFlowCountsEachBookOnceAndCycleTimeUsesFirstSitting() {
        let s = InsightsSnapshot(books: [
            book("Waiting", added: 30, sittings: []),
            book("Open", added: 30, sittings: [(10, 30, 0.2)]),
            book("Done", added: 60, sittings: [(40, 30, 0.1), (20, 30, 0.9)], finished: 19),
        ], slots: [:], now: now)
        let last = Insights.flow(s).last!
        XCTAssertEqual(last.upNext, 1); XCTAssertEqual(last.inProgress, 1); XCTAssertEqual(last.finished, 1)
        XCTAssertEqual(Insights.cycleTimes(s).first!, 21, accuracy: 0.1)
        XCTAssertEqual(Insights.median([3, 1, 2, 10]), 2.5)
    }

    func testWorthSkipsShortBooksAndCountsWhatWasTaken() {
        var rich = book("Rich", added: 30, sittings: [(5, 120, 0.5)], notes: 4)
        rich.shadowAnswers = 2
        let s = InsightsSnapshot(books: [rich, book("Glance", added: 30, sittings: [(5, 5, 0.1)], notes: 9)], slots: [:], now: now)
        let w = Insights.worth(s)
        XCTAssertEqual(w.map(\.title), ["Rich"])
        XCTAssertEqual(w.first?.value, 6)
        XCTAssertEqual(w.first!.hours, 2, accuracy: 0.01)
    }

    func testWorthScoreFromAudibleSigns() {
        var b = book("Heard", added: 30, sittings: [(5, 120, 0.5)])
        b.fromAudible = true
        b.audible = .init(finished: true, heardOverLength: 1.4, daysToFinish: 9, speed: 0.85, returned: false)
        let (value, reasons) = Insights.worthScore(b)
        XCTAssertEqual(value, 3 + 3 + 2 + 2)
        XCTAssertEqual(reasons, ["Finished", "Listened to again", "Finished in 9 days", "Slowed to 0.85× to take it in"])
        let point = Insights.worth(InsightsSnapshot(books: [b], slots: [:], now: now)).first
        XCTAssertEqual(point?.source, .audible)
    }

    func testReturnedScoresNothing() {
        var b = book("Returned", added: 30, sittings: [(5, 120, 0.1)], notes: 3)
        b.audible = .init(returned: true)
        XCTAssertEqual(Insights.worthScore(b).value, 0)
        XCTAssertEqual(Insights.worthScore(b).reasons, ["Returned to Audible"])
    }

    func testSetAsideAndNormalSpeedAddNothing() {
        var b = book("Dropped", added: 30, sittings: [(5, 120, 0.1)])
        b.audible = .init(finished: false, heardOverLength: 0.3, speed: 1.25)
        let (value, reasons) = Insights.worthScore(b)
        XCTAssertEqual(value, 0)
        XCTAssertEqual(reasons, ["Set aside about 30% in"])
    }

    func testStallBandNeedsFiveBooksAndAClearPeak() {
        let old = now.addingTimeInterval(-60 * Insights.day)
        let rows = (0..<6).map { Insights.StallRow(id: UUID(), title: "B\($0)", stops: [0.1, $0 < 5 ? 0.33 : 0.7], lastSitting: old) }
        XCTAssertEqual(Insights.stallBand(rows, now: now), 0.3...0.4)
        XCTAssertNil(Insights.stallBand(Array(rows.prefix(4)), now: now))
        // Books still being read don't count as stalls.
        let current = rows.map { var r = $0; r.lastSitting = now; return r }
        XCTAssertNil(Insights.stallBand(current, now: now))
    }

    func testBestLoadNeedsTwoWeeksOfEach() {
        let d = Date()
        let weeks = [Insights.WeekLoad(week: d, open: 2, hours: 3), .init(week: d.addingTimeInterval(1), open: 2, hours: 5),
                     .init(week: d.addingTimeInterval(2), open: 5, hours: 9), .init(week: d.addingTimeInterval(3), open: 5, hours: 7),
                     .init(week: d.addingTimeInterval(4), open: 8, hours: 30)]
        XCTAssertEqual(Insights.bestLoad(weeks)?.books, 5)
    }

    func testClockReadsSlotsAsMinutes() {
        let s = InsightsSnapshot(books: [], slots: ["3-20": 3600], now: now)
        XCTAssertEqual(Insights.clock(s)[2][20], 60)
    }

    func testThreadsUseTheQuestionNotTheQuotedPassage() {
        XCTAssertEqual(Insights.question("About this passage: \"Long text.\n\nMore.\"\n\nWhat does he mean by shadow?"),
                       "What does he mean by shadow?")
        XCTAssertEqual(Insights.question("Plain question here?"), "Plain question here?")
        XCTAssertEqual(Insights.uniqueNames(["Poems", "Walden", "Poems"]), ["Poems", "Walden", "Poems (2)"])
    }
}

@MainActor
final class PrintReadingTests: XCTestCase {
    func testPageNumbersFromEdgeLines() {
        XCTAssertEqual(PrintReading.pageNumber(in: "142"), 142)
        XCTAssertEqual(PrintReading.pageNumber(in: "THE RED BOOK 142"), 142)
        XCTAssertEqual(PrintReading.pageNumber(in: "17 CHAPTER TWO"), 17)
        XCTAssertNil(PrintReading.pageNumber(in: "In 1914 he wrote"))
        XCTAssertNil(PrintReading.pageNumber(in: "12 and 13"))
    }

    func testMatchFindsTheParagraph() {
        let pages: [String?] = [nil, "First paragraph about something else entirely here.\n\nThe night was dark and the river ran high under the old stone bridge by the mill.", "Another page."]
        let at = PrintReading.match("the night was dark and the river ran high under the old stone", in: pages)
        XCTAssertEqual(at?.page, 1)
        XCTAssertNil(PrintReading.match("completely different words that share nothing at all", in: pages))
    }

    func testPrintCopyReadsOldAndPartialFiles() throws {
        let copy = try JSONDecoder().decode(PrintCopy.self, from: Data(#"{"isbn":"9780306406157"}"#.utf8))
        XCTAssertEqual(copy.format, .hardcover)
        XCTAssertFalse(copy.paperOnly)
        XCTAssertNil(PrintCopy(pages: 0, page: 4).fraction)
        XCTAssertEqual(PrintCopy(pages: 200, page: 50).fraction, 0.25)
    }

    func testPaperBookIsSavedWithItsCopyAndRemovedWithIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(store: BookStore(root: root))
        let book = try library.addPaperBook(title: "The Red Book", author: "C. G. Jung", copy: PrintCopy(pages: 404))
        library.logPrint(bookID: book.id, minutes: 30, upTo: 140)
        let reopened = Library(store: BookStore(root: root))
        XCTAssertTrue(reopened.isPaperOnly(book.id))
        XCTAssertEqual(reopened.printCopy(book.id)?.page, 140)
        XCTAssertEqual(reopened.sittings(for: book.id).count, 1)
        reopened.delete(bookID: book.id)
        XCTAssertNil(Library(store: BookStore(root: root)).printCopy(book.id))
    }
}

@MainActor
final class LinkedCopiesTests: XCTestCase {
    func testALonePaperBookHasOneCopyAndNothingElseStays() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(store: BookStore(root: root))
        let text = try library.addPaperBook(title: "Placeholder", author: nil, copy: PrintCopy())
        XCTAssertEqual(library.linkedCopies(of: text.id).count, 1)
        XCTAssertNil(library.otherCopiesLine(deleting: text.id))
    }
}

final class GoogleVoiceTests: XCTestCase {
    func testPiecesStayUnderTheRequestLimitAndKeepEveryWord() {
        let sentence = "The river ran high under the old stone bridge by the mill. "
        let text = String(repeating: sentence, count: 300)
        let parts = GoogleVoice.pieces(text, maxBytes: 4_000)
        XCTAssertTrue(parts.allSatisfy { $0.utf8.count <= 4_000 })
        XCTAssertEqual(parts.joined().count, text.count)
        let long = String(repeating: "word ", count: 2_000)
        XCTAssertTrue(GoogleVoice.pieces(long, maxBytes: 4_000).allSatisfy { $0.utf8.count <= 4_000 })
        // A long run with no spaces after the first one: must end, and keep every character.
        let run = "a " + String(repeating: "x", count: 5_000)
        let cut = GoogleVoice.pieces(run, maxBytes: 4_000)
        XCTAssertTrue(cut.allSatisfy { !$0.isEmpty && $0.utf8.count <= 4_000 })
        XCTAssertEqual(cut.joined(), run)
        // Three-byte characters are cut by bytes, not by count.
        let wide = String(repeating: "語", count: 3_000)
        XCTAssertTrue(GoogleVoice.pieces(wide, maxBytes: 4_000).allSatisfy { $0.utf8.count <= 4_000 })
    }
}

final class PairedTapTests: XCTestCase {
    func testWordIndexCountsWordsBeforeTheTap() {
        let page = "One two three.\n\nFour five six seven."
        XCTAssertEqual(Library.wordIndex(in: page, chunk: 0, character: 0), 0)
        XCTAssertEqual(Library.wordIndex(in: page, chunk: 1, character: 0), 3)
        XCTAssertEqual(Library.wordIndex(in: page, chunk: 1, character: 10), 5)
        XCTAssertEqual(Library.wordIndex(in: page, chunk: 9, character: 0), 7)
    }
}

@MainActor
final class LibraryChatTests: XCTestCase {
    func testParsingTakesKnownCodesInOrderAndStripsTheTags() {
        let a = UUID(), b = UUID(), c = UUID()
        let codes = ["b1": a, "b2": b, "b3": c]
        let reply = "Start with Freud, then Jung.\n<first>b2, b1, b9, b2</first>\n<last>b3</last>"
        let parsed = LibraryChat.parse(reply, codes: codes)
        XCTAssertEqual(parsed.text, "Start with Freud, then Jung.")
        XCTAssertEqual(parsed.first, [b, a])
        XCTAssertEqual(parsed.last, [c])
        XCTAssertTrue(LibraryChat.parse("No change needed.", codes: codes).first.isEmpty)
    }

    func testApplyAndUndoReadingOrder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let books = (1...4).map { Book(title: "B\($0)", pageCount: 1) }
        for b in books { try store.save(b) }
        let library = Library(store: store)
        let before = library.visibleWantOrder
        let undo = library.applyReadingOrder(first: [before[3]], last: [before[0]])
        XCTAssertEqual(library.visibleWantOrder, [before[3], before[1], before[2], before[0]])
        library.restoreReadingOrder(undo)
        XCTAssertEqual(library.visibleWantOrder, before)
    }
}
