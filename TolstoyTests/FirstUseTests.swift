import XCTest
@testable import Tolstoy

final class WantListTests: XCTestCase {
    func testSeedFromOldCountsKeepsMostWantedFirst() {
        let a = Book(title: "A", pageCount: 1), b = Book(title: "B", pageCount: 1), c = Book(title: "C", pageCount: 1)
        let order = WantList.seed(fromCounts: [c.id: 3, a.id: 1, b.id: 1], books: [a, b, c])
        XCTAssertEqual(order, [c.id, a.id, b.id], "highest count first; ties keep library order")
    }

    func testOnlyEverComparesWithTheBookAbove() {
        let a = UUID(), b = UUID(), c = UUID()
        let order = [a, b, c]
        XCTAssertEqual(WantList.above(c, in: order), b)
        XCTAssertNil(WantList.above(a, in: order))
        XCTAssertEqual(WantList.below(a, in: order), b)
        XCTAssertEqual(WantList.movingUp(c, in: order), [a, c, b])
        XCTAssertNil(WantList.movingUp(a, in: order), "nothing above the top")
        XCTAssertEqual(WantList.scores(order)[a], 3)
        XCTAssertEqual(WantList.scores(order)[c], 1)
        XCTAssertEqual(WantList.swapping(a, c, in: order), [c, b, a])
    }

    @MainActor
    func testABookThatDidntLoadKeepsItsPlace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let a = Book(title: "A", pageCount: 1), b = Book(title: "B", pageCount: 1)
        try store.save(a)
        try store.save(b)
        let missing = UUID()
        try store.saveWantOrder([a.id, missing, b.id])
        let library = Library(store: store)
        XCTAssertEqual(library.wantRank(b.id), 2, "numbers count only books that loaded")
        XCTAssertEqual(library.wantAbove(b.id), a.id)
        XCTAssertTrue(library.moveWantUp(b.id))
        XCTAssertEqual(library.wantOrder, [b.id, missing, a.id], "the missing book keeps its place")
    }

    @MainActor
    func testLibraryKeepsTheOrderAndForgetsDeletedBooks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let a = Book(title: "A", pageCount: 1), b = Book(title: "B", pageCount: 1)
        try store.save(a)
        try store.save(b)
        let library = Library(store: store)
        library.toggleWant(a.id)
        library.toggleWant(b.id)
        XCTAssertEqual(library.wantRank(b.id), 2)
        XCTAssertEqual(library.wantAbove(b.id), a.id)
        XCTAssertTrue(library.moveWantUp(b.id))
        XCTAssertEqual(library.wantRank(b.id), 1)
        XCTAssertFalse(library.moveWantUp(b.id))

        let reopened = Library(store: BookStore(root: root))
        XCTAssertEqual(reopened.wantOrder, [b.id, a.id], "order is saved")
        XCTAssertEqual(reopened.items(.mostWanted).map(\.title), ["B", "A"])

        reopened.delete(bookID: b.id)
        XCTAssertEqual(reopened.wantOrder, [a.id])
    }

    @MainActor
    func testOldCountsSeedTheOrderOnceAndAreLeftInPlace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let a = Book(title: "A", pageCount: 1), b = Book(title: "B", pageCount: 1)
        try store.save(a)
        try store.save(b)
        try store.saveWants([a.id: 1, b.id: 4])
        let library = Library(store: store)
        XCTAssertEqual(library.wantOrder, [b.id, a.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.wantsURL.path), "old counts are never deleted")
    }

    func testDamagedOrderFileIsSetAsideNotDeleted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.wantOrderURL)
        XCTAssertNil(store.loadWantOrder(), "set aside, then seeded again from the old counts")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("want-order") && $0 != "want-order.json" }, "set aside: \(files)")
    }
}

final class ConvertCostTests: XCTestCase {
    func testPricesFromTheListedRates() {
        XCTAssertEqual(ConvertCost.perPage(.accurate), 0.0108, accuracy: 0.0001)
        XCTAssertEqual(ConvertCost.perPage(.economical), 0.00054, accuracy: 0.00001)
    }

    func testShortPriceForButtons() {
        XCTAssertEqual(ConvertCost.short(0.004), "under 1¢")
        XCTAssertEqual(ConvertCost.short(0.0108), "about 2¢")
        XCTAssertEqual(ConvertCost.short(0.05), "about 5¢")
        XCTAssertEqual(ConvertCost.short(1.32), "about $1.40")
    }

    func testLabelRoundsUpSoItNeverReadsLow() {
        XCTAssertEqual(ConvertCost.label(3.21), "about $3.30")
        XCTAssertEqual(ConvertCost.label(0.04), "less than 10 cents")
        XCTAssertEqual(ConvertCost.label(ConvertCost.estimate(pages: 300, model: .accurate)), "about $3.30")
    }

    func testConfirmationWording() {
        XCTAssertEqual(ConvertAsk.title(books: 1, pages: 312, again: false), "Convert 312 pages?")
        XCTAssertEqual(ConvertAsk.title(books: 3, pages: 812, again: false), "Convert 3 books, 812 pages?")
        XCTAssertEqual(ConvertAsk.title(books: 1, pages: 1, again: true), "Convert all 1 page again?")
        let message = ConvertAsk.message(pages: 100, model: .economical, again: false)
        XCTAssertTrue(message.contains("less than 10 cents"))
        XCTAssertTrue(message.contains("quicker reading"))
        XCTAssertTrue(message.contains("Tolstoy adds nothing"))
    }
}

final class ClaudeErrorTests: XCTestCase {
    func testNoCreditIsNamedPlainly() {
        let body = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}"#.utf8)
        XCTAssertEqual(ClaudeTranscriber.error(status: 400, body: body), .noCredit)
        XCTAssertTrue(TranscribeError.noCredit.errorDescription!.contains("out of credit"))
        XCTAssertFalse(TranscribeError.noCredit.isTransient)
    }

    func testOtherBadRequestsStayServerErrors() {
        let body = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"image too large"}}"#.utf8)
        XCTAssertEqual(ClaudeTranscriber.error(status: 400, body: body), .server(400, "image too large"))
    }

    func testNoConnectionReadsPlainly() {
        XCTAssertEqual(TranscribeError.network("The Internet connection appears to be offline.").errorDescription,
                       "Can't reach Claude. Check your internet connection, then try again.")
    }
}

final class PermissionAndTipTests: XCTestCase {
    @MainActor
    func testNothingIsAllowedUntilTheReaderSaysSo() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.sendsToAnthropic, "off until Allow is tapped")
        XCTAssertFalse(settings.canUseClaude)
        settings.sendsToAnthropic = true
        XCTAssertTrue(AppSettings(defaults: defaults).sendsToAnthropic, "remembered")
    }

    @MainActor
    func testEachTipShowsOnce() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.hasShownTip(Tip.playerVoice.rawValue))
        settings.markTipShown(Tip.playerVoice.rawValue)
        XCTAssertTrue(AppSettings(defaults: defaults).hasShownTip(Tip.playerVoice.rawValue))
        XCTAssertFalse(settings.hasShownTip(Tip.widget.rawValue))
    }

    func testTipWordingIsTheApprovedWording() {
        XCTAssertEqual(Tip.playerVoice.text, "For a more natural voice, tap Voice.")
        XCTAssertEqual(Tip.readerHold.text, "Tap the page for the controls. Double-tap a word to listen from it; touch and hold for more.")
        XCTAssertEqual(Tip.widget.text, "Add the Tolstoy widget to keep this book on your Lock Screen.")
    }

    func testWaitingMessageIsHonestAboutLocking() {
        let message = SpeechPlayer.waitingMessage(page: 11)
        XCTAssertTrue(message.hasPrefix("Waiting for page 12"))
        XCTAssertTrue(message.contains("pauses when your iPhone locks"))
        XCTAssertTrue(SpeechPlayer.notConvertedMessage(page: 0).contains("Continue converting"))
    }

    func testExactAmountsDontGainADime() {
        XCTAssertEqual(ConvertCost.label(ConvertCost.estimate(pages: 250, model: .accurate)), "about $2.70")
    }

    @MainActor
    func testLibraryTellsThePlayerWhenAPageArrives() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let book = Book(title: "T", pageCount: 2)
        try store.save(book)
        let library = Library(store: store)
        var heard: [Int] = []
        library.onPageConverted = { _, index in heard.append(index) }
        XCTAssertTrue(library.setPageText(bookID: book.id, index: 1, text: "Hello."))
        XCTAssertEqual(heard, [1])
    }
}

final class ShelfOrderTests: XCTestCase {
    @MainActor
    func testShelvesMoveOnePlaceAtATime() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(store: BookStore(root: root))
        let a = try XCTUnwrap(library.addShelf(named: "A"))
        let b = try XCTUnwrap(library.addShelf(named: "B"))
        XCTAssertTrue(library.nudgeShelf(b, by: -1))
        XCTAssertEqual(library.shelves.map(\.name), ["B", "A"])
        XCTAssertFalse(library.nudgeShelf(b, by: -1), "already first")
        XCTAssertEqual(Library(store: BookStore(root: root)).shelves.map(\.name), ["B", "A"], "saved")
        _ = a
    }

    @MainActor
    func testReadingOrderHoldsEveryUnfinishedBook() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        var old = Book(title: "Old", pageCount: 1); old.createdAt = Date(timeIntervalSince1970: 100)
        var new = Book(title: "New", pageCount: 1); new.createdAt = Date(timeIntervalSince1970: 200)
        let placed = Book(title: "Placed", pageCount: 1), done = Book(title: "Done", pageCount: 1)
        for b in [old, new, placed, done] { try store.save(b) }
        try store.saveWantOrder([placed.id])
        let library = Library(store: store)
        library.setFinished(done.id, true)
        XCTAssertEqual(library.visibleWantOrder, [new.id, old.id, placed.id], "new books first, newest added first; finished left out")
        XCTAssertTrue(library.isWanted(old.id))
        XCTAssertFalse(library.isWanted(done.id))
        library.moveWantToTop(old.id)
        XCTAssertEqual(library.visibleWantOrder, [old.id, new.id, placed.id])
        library.moveWantToBottom(old.id)
        XCTAssertEqual(library.visibleWantOrder, [new.id, placed.id, old.id])
        var added = Book(title: "Added", pageCount: 1); added.createdAt = Date(timeIntervalSince1970: 300)
        try store.save(added)
        let reopened = Library(store: store)
        XCTAssertEqual(reopened.visibleWantOrder.first, added.id, "a book added later starts at the top")
    }

    func testSameRecordingUnderAnotherTitle() {
        XCTAssertTrue(TitleMatch.similar("War and Peace Part 1", "War & Peace"))
        XCTAssertTrue(TitleMatch.similar("Anna Karenina (Unabridged)", "Anna Karenina, Book One"))
        XCTAssertFalse(TitleMatch.similar("War and Peace", "Peace Talks"))
        // 0.64.1: everyday words and a single shared word no longer match.
        XCTAssertFalse(TitleMatch.similar("How to hypnotize", "The Yes Brain How to Cultivate Courage Curiosity"))
        XCTAssertFalse(TitleMatch.similar("Six metaphysical meditations", "Meditations"))
        XCTAssertFalse(TitleMatch.similar("The Design Thinking Playbook", "Design Thinking in Business and IT"))
        XCTAssertTrue(TitleMatch.similar("Meditations", "Meditations (Unabridged)"))
        XCTAssertTrue(TitleMatch.sameLength(36_000, 36_045))
        XCTAssertFalse(TitleMatch.sameLength(36_000, 36_200))
        XCTAssertFalse(TitleMatch.sameLength(300, 310), "short pieces never match on length")
    }
}
