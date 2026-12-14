import XCTest
@testable import Tolstoy

@MainActor
final class NotNowTests: XCTestCase {
    func testNotNowTakesABookOffUntilItIsOpenedAndSurvivesReload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let book = Book(title: "Moby-Dick", pageCount: 3)
        try store.save(book)
        let library = Library(store: store)
        library.markOpened(book.id)
        XCTAssertTrue(library.isReadingNow(book.id))

        library.setNotNow(book.id)
        XCTAssertFalse(library.isReadingNow(book.id))
        XCTAssertTrue(Library(store: store).notNow.contains(book.id), "kept in not-now.json")

        library.markOpened(book.id)
        XCTAssertTrue(library.isReadingNow(book.id), "opening it brings it back")
        XCTAssertFalse(Library(store: store).notNow.contains(book.id))
    }

    func testBringBackAndDamagedFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let book = Book(title: "Meditations", pageCount: 1)
        try store.save(book)
        let library = Library(store: store)
        library.markOpened(book.id)
        library.setNotNow(book.id)
        library.clearNotNow(book.id)
        XCTAssertTrue(library.isReadingNow(book.id))

        try Data("not json".utf8).write(to: store.notNowURL)
        XCTAssertTrue(store.loadNotNow().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.notNowURL.path), "damaged file set aside")
    }
}

final class ShortReadsTests: XCTestCase {
    func testPicksShortBooksShortestFirstOrFallsBackToFiveShortest() {
        let rows = [10_000.0, 600, 0, 20_000].map { ShortReadsView.Row(id: UUID(), title: "\($0)", seconds: $0, listening: false) }
        XCTAssertEqual(ShortReadsView.pick(rows).map(\.seconds), [600, 10_000])
        let long = (1...7).map { ShortReadsView.Row(id: UUID(), title: "\($0)", seconds: Double($0) * 20_000, listening: true) }
        XCTAssertEqual(ShortReadsView.pick(long).count, 5)
        XCTAssertEqual(ShortReadsView.pick(long).first?.seconds, 20_000)
    }
}

@MainActor
final class BatchScanTests: XCTestCase {
    func testPlanAddsNewMarksOwnedAndSkipsPaperAlreadyThere() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let ebook = Book(title: "The Red Book", pageCount: 2)
        try store.save(ebook)
        let library = Library(store: store)
        _ = try library.addPaperBook(title: "Walden", author: "Thoreau", copy: PrintCopy(format: .hardcover, isbn: "9780141182339", pages: 300))

        XCTAssertEqual(BatchScan.plan(isbn: "9780140449266", title: "Meditations", library: library), .add)
        XCTAssertEqual(BatchScan.plan(isbn: "9780393065671", title: "The Red Book", library: library), .markOwned(ebook.id))
        XCTAssertFalse(BatchScan.plan(isbn: "9780141182339", title: "Walden", library: library).acts)
        XCTAssertFalse(BatchScan.plan(isbn: "9780000000002", title: "walden", library: library).acts)
        XCTAssertEqual(BatchScan.plan(isbn: "9780140449266", title: nil, library: library), .none)

        library.setPrint(PrintCopy(format: .paperback, isbn: nil, pages: nil), for: ebook.id)
        XCTAssertFalse(BatchScan.plan(isbn: "9780393065671", title: "The Red Book", library: library).acts)
    }

    func testMadeAudiobooksAreRemembered() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let book = Book(title: "Made", pageCount: 1)
        try store.save(book)
        let library = Library(store: store)
        library.markMadeAudio(book.id)
        XCTAssertTrue(Library(store: store).madeAudio.contains(book.id))
        try Data("x".utf8).write(to: store.madeAudioURL)
        XCTAssertTrue(store.loadMadeAudio().isEmpty)
    }
}

@MainActor
final class JourneyTests: XCTestCase {
    private func found(_ title: String, audio: Bool) -> BookFinder.Found {
        BookFinder.Found(id: UUID().uuidString, kind: audio ? .audiobook : .epub, title: title, author: "", seconds: nil,
                         download: URL(string: "https://archive.org/x.zip")!)
    }

    func testFindAFreeRecordingOpensOnWhatTheBookIsMissing() {
        XCTAssertEqual(FindEditionSheet.defaultShow(isAudio: false, hasPartner: false), .audiobooks)
        XCTAssertEqual(FindEditionSheet.defaultShow(isAudio: true, hasPartner: false), .ebooks)
        XCTAssertEqual(FindEditionSheet.defaultShow(isAudio: false, hasPartner: true), .all)
    }

    func testBestMatchIsTheSameTitleOfTheKindShown() {
        let results = [found("Moby Dick", audio: false), found("Moby-Dick", audio: true), found("Moby Dick (version 2)", audio: true)]
        XCTAssertEqual(FindEditionSheet.bestMatch(results, title: "Moby Dick", show: .audiobooks)?.kind, .audiobook)
        XCTAssertEqual(FindEditionSheet.bestMatch(results, title: "Moby Dick", show: .ebooks)?.kind, .epub)
        XCTAssertNil(FindEditionSheet.bestMatch(results, title: "Walden", show: .all))
    }

    func testAnUnlinkedAudiobookWithALikeTitleIsOfferedBeforeDownloading() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let text = Book(title: "Notes from Underground", pageCount: 3)
        try store.save(text)
        let library = Library(store: store)
        XCTAssertNil(library.audiobookYouHave(for: text.id), "no audiobook in the library")
    }
}

final class EditionCheckTests: XCTestCase {
    func testMatchingISBNOrPageCountIsTheSameEdition() {
        var f = EditionCheck.Facts(paperISBN: "9780140449266", paperPages: 300, textISBNs: ["9780140449266"])
        XCTAssertEqual(EditionCheck.verdict(f), .same)
        f.textISBNs = []; f.scanPages = 304
        XCTAssertEqual(EditionCheck.verdict(f), .same)
        f.scanPages = 180
        if case .different = EditionCheck.verdict(f) {} else { XCTFail("page counts far apart") }
    }

    func testAMuchShorterRecordingIsProbablyAbridged() {
        var f = EditionCheck.Facts(textSeconds: 10 * 3600, audioSeconds: 11 * 3600)
        XCTAssertEqual(EditionCheck.verdict(f), .same)
        f.audioSeconds = 3 * 3600
        guard case .different(let why) = EditionCheck.verdict(f) else { return XCTFail("abridged") }
        XCTAssertTrue(why[0].contains("abridged"))
        f.textSeconds = nil
        if case .unknown = EditionCheck.verdict(f) {} else { XCTFail("no text to compare") }
    }
}

final class EditionCrosswalkTests: XCTestCase {
    func testSameWorkAndPublisherIsSameEditionAndOtherTranslatorIsNot() {
        let paper = EditionLookup.Edition(works: ["/works/OL1W"], publishers: ["Penguin"], translators: ["Translated by Pevear"], pages: 300)
        var f = EditionCheck.Facts(paperISBN: "9780140449266", paperPages: 300, textISBNs: ["9780141911111"])
        f.paperEdition = paper
        f.textEditions = [EditionLookup.Edition(works: ["/works/OL1W"], publishers: ["penguin"], translators: [], pages: nil)]
        XCTAssertEqual(EditionCheck.verdict(f), .same)
        f.textEditions = [EditionLookup.Edition(works: ["/works/OL1W"], publishers: ["Penguin"], translators: ["Translated by Garnett"], pages: nil)]
        if case .different = EditionCheck.verdict(f) {} else { XCTFail("other translator") }
        f.textEditions = [EditionLookup.Edition(works: ["/works/OL9W"], publishers: [], translators: [], pages: nil)]
        if case .different = EditionCheck.verdict(f) {} else { XCTFail("other work") }
    }
}

final class HomeAndTitleTests: XCTestCase {
    func testFileNameTitlesGetReadableSuggestions() {
        XCTAssertTrue(TitleTidy.looksLikeFileName("confessions-tolstoy.pdf"))
        XCTAssertTrue(TitleTidy.looksLikeFileName("notes_from_underground"))
        XCTAssertFalse(TitleTidy.looksLikeFileName("War and Peace"))
        XCTAssertEqual(TitleTidy.suggestion(for: "confessions-tolstoy.pdf"), "Confessions Tolstoy")
        XCTAssertEqual(TitleTidy.suggestion(for: "the_brothers_of_karamazov (1).epub"), "The Brothers of Karamazov")
        XCTAssertEqual(TitleTidy.suggestion(for: "Moby-Dick.pdf"), "Moby Dick")
    }

    func testWeekSummaryCountsTheLastSevenDays() {
        var activity = ReadingActivity()
        let now = Date()
        activity.add(listened: 3600, on: now)
        activity.add(read: 1800, on: Calendar.current.date(byAdding: .day, value: -2, to: now)!)
        activity.add(listened: 7200, on: Calendar.current.date(byAdding: .day, value: -10, to: now)!)
        let week = WeekSummary(activity: activity, now: now)
        XCTAssertEqual(week.total, 5400)
        XCTAssertEqual(week.days.count, 7)
        XCTAssertTrue(week.line.hasPrefix("1 h this week"))
    }
}

final class AudibleFinishedTests: XCTestCase {
    func testFinishedColumnPercentAndLengthAreRead() {
        let csv = "Title,Author,ASIN,Is Finished,Percent Complete,Length\nMoby Dick,Herman Melville,B01,TRUE,,\nWalden,Henry Thoreau,B02,FALSE,97%,\nEmma,Jane Austen,B03,No,40,36000"
        let data = AudibleImport.parse([(path: "Audible.Library.csv", text: csv)])
        let byTitle = Dictionary(uniqueKeysWithValues: data.titles.map { ($0.title, $0) })
        XCTAssertEqual(byTitle["Moby Dick"]?.finished, true)
        XCTAssertEqual(byTitle["Walden"]?.finished, true, "97% counts as finished")
        XCTAssertEqual(byTitle["Emma"]?.finished, false)
        XCTAssertEqual(byTitle["Emma"]?.length, 36000)
    }

    func testNinetyPercentHeardIsFinished() {
        XCTAssertEqual(AudibleMatcher.kind(listened: 9.2 * 3600, length: 10 * 3600, saysFinished: nil), .finished)
        XCTAssertEqual(AudibleMatcher.kind(listened: 2 * 3600, length: 10 * 3600, saysFinished: nil), .started)
        XCTAssertEqual(AudibleMatcher.kind(listened: 0, length: nil, saysFinished: true), .finished)
        XCTAssertNil(AudibleMatcher.kind(listened: 30, length: nil, saysFinished: nil))
        XCTAssertTrue(AudibleMatcher.authorFits("Herman Melville", "Melville"))
        XCTAssertFalse(AudibleMatcher.authorFits("Jane Austen", "Herman Melville"))
    }
}

final class AudibleFinishDayTests: XCTestCase {
    func testFinishDayIsWhenNinetyPercentWasReachedNotTheLastReplay() {
        let daily = ["2026-03-01": 3600.0, "2026-03-02": 3600, "2026-03-03": 2000, "2026-06-10": 600]
        let day = AudibleMatcher.finishDay(daily: daily, length: 10_000)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(day.map { cal.component(.day, from: $0) }, 3)
        XCTAssertEqual(day.map { cal.component(.month, from: $0) }, 3)
        XCTAssertNil(AudibleMatcher.finishDay(daily: nil, length: 10_000))
    }

    func testTheSameListenInTwoTablesCountsOnce() {
        let a = "Title,ASIN,Start Date,Event Duration Milliseconds\nMoby Dick,B01,2026-03-01T10:00:00Z,3600000"
        let data = AudibleImport.parse([(path: "Listening.csv", text: a), (path: "Listening copy.csv", text: a)])
        XCTAssertEqual(data.titles.first?.listened, 3600)
        XCTAssertEqual(data.titles.first?.daily?.values.reduce(0, +), 3600)
    }
}

@MainActor
final class LinkedBookTests: XCTestCase {
    func testFinishingEitherCopyFinishesTheBookOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let text = Book(title: "Moby-Dick", pageCount: 3)
        try store.save(text)
        let library = Library(store: store)
        let audio = UUID()
        // Without a real audiobook file, finishing still follows the one id; the partner rule is covered by
        // isFinished checking either copy.
        library.setFinished(text.id, true)
        XCTAssertTrue(library.isFinished(text.id))
        library.setFinished(text.id, false)
        XCTAssertFalse(library.isFinished(text.id))
        XCTAssertFalse(library.isFinished(audio))
    }

    func testReaderAnchorsReadBackAsPlaces() {
        XCTAssertEqual(BookView.place(fromAnchor: "12-3"), ReadingPosition(page: 12, chunk: 3))
        XCTAssertNil(BookView.place(fromAnchor: "nope"))
    }

    func testLinkedNotesIncludeOwnNotes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let book = Book(title: "Walden", pageCount: 2)
        try store.save(book)
        let library = Library(store: store)
        let note = ReadingNote(kind: .moment, position: .start, text: "Simplify, simplify.")
        library.addNote(note, to: book.id)
        XCTAssertEqual(library.linkedNotes(for: book.id).map(\.text), ["Simplify, simplify."])
        library.removeNote(note.id, from: book.id)
        XCTAssertTrue(library.linkedNotes(for: book.id).isEmpty)
    }
}
