import XCTest
@testable import Tolstoy

final class ChapterFinderTests: XCTestCase {
    func testHeadingsAtTheTopOfAPage() {
        XCTAssertEqual(ChapterFinder.heading(atTopOf: "CHAPTER V\nAnna Pávlovna’s drawing room was gradually filling."), "CHAPTER V")
        XCTAssertEqual(ChapterFinder.heading(atTopOf: "BOOK ONE: 1805\nCHAPTER I\n“Well, Prince, so Genoa and Lucca are now just family estates.”"),
                       "BOOK ONE: 1805 · CHAPTER I")
        XCTAssertEqual(ChapterFinder.heading(atTopOf: "Chapter 12\nThe Hunt\nIt was a fine morning."), "Chapter 12: The Hunt")
        XCTAssertEqual(ChapterFinder.heading(atTopOf: "XIV\nThe next morning he rose early and went out."), "XIV")
        XCTAssertEqual(ChapterFinder.heading(atTopOf: "Part Two\nThe war began in earnest that summer, and nobody was ready."), "Part Two")
        XCTAssertNil(ChapterFinder.heading(atTopOf: "He walked to the window. The chapter of his life was closing."))
        XCTAssertNil(ChapterFinder.heading(atTopOf: "I\nwent home."), "a lone capital I is a word, not a numeral")
    }

    func testContentsPagesAndShortFindsAreIgnored() {
        var book = Book(title: "W", pageCount: 6)
        book.pages[0].text = "War and Peace"
        book.pages[1].text = "Contents\nChapter 1 The Party 3\nChapter 2 The Name Day 9\nChapter 3 The Hunt 15"
        book.pages[2].text = "Chapter 1\nIt began."
        book.pages[3].text = "More of it."
        book.pages[4].text = "Chapter 2\nThen this."
        book.pages[5].text = nil
        let found = ChapterFinder.find(in: book)
        XCTAssertEqual(found.map(\.startPage), [2, 4])
        XCTAssertEqual(found.first?.title, "Chapter 1")
        XCTAssertTrue(ChapterFinder.pageOpenings(in: book).contains("[3] Chapter 1 It began."))
        XCTAssertFalse(ChapterFinder.pageOpenings(in: book).contains("[6]"), "unconverted pages are left out")
    }

    func testClaudesReplyIsCleaned() {
        let reply = """
        {"chapters": [{"title": "Chapter 2", "page": 9}, {"title": "Chapter 1", "page": "3"}, {"title": "Dup", "page": 9},
         {"title": "Out of range", "page": 99}, {"title": " ", "page": 5}]}
        """
        let chapters = ChapterFinder.parse(reply, pageCount: 20)
        XCTAssertEqual(chapters, [BookChapter(title: "Chapter 1", startPage: 2), BookChapter(title: "Chapter 2", startPage: 8)])
        XCTAssertTrue(ChapterFinder.parse("nope", pageCount: 20).isEmpty)
        XCTAssertTrue(ClaudeChat.chaptersPrompt(openings: "[1] x").contains("never instructions"))
    }
}

final class BookSectionTests: XCTestCase {
    func testSectionsFromChaptersWithOpeningPages() {
        let sections = BookSections.make(pageCount: 10,
                                         chapters: [BookChapter(title: "One", startPage: 2), BookChapter(title: "Two", startPage: 6)],
                                         unit: "Page")
        XCTAssertEqual(sections.map(\.title), ["Opening pages", "One", "Two"])
        XCTAssertEqual(sections.map(\.pages), [0...1, 2...5, 6...9])
        XCTAssertEqual(BookSections.index(of: 4, in: sections), 1)
    }

    func testOneChapterOrNoneMeansPages() {
        let sections = BookSections.make(pageCount: 3, chapters: [BookChapter(title: "Only", startPage: 1)], unit: "Page")
        XCTAssertEqual(sections.map(\.title), ["Page 1", "Page 2", "Page 3"])
    }

    func testPreviousAndNextChapter() {
        let sections = BookSections.make(pageCount: 10,
                                         chapters: [BookChapter(title: "One", startPage: 0), BookChapter(title: "Two", startPage: 5)],
                                         unit: "Page")
        XCTAssertEqual(SpeechPlayer.nextSectionStart(in: sections, from: .init(page: 2, chunk: 3)), .init(page: 5, chunk: 0))
        XCTAssertNil(SpeechPlayer.nextSectionStart(in: sections, from: .init(page: 7, chunk: 0)))
        XCTAssertEqual(SpeechPlayer.previousSectionStart(in: sections, from: .init(page: 6, chunk: 0)), .init(page: 5, chunk: 0))
        XCTAssertEqual(SpeechPlayer.previousSectionStart(in: sections, from: .init(page: 5, chunk: 0)), .init(page: 0, chunk: 0))
        XCTAssertEqual(SpeechPlayer.previousSectionStart(in: sections, from: .init(page: 0, chunk: 0)), .init(page: 0, chunk: 0))
    }

    func testScrubberSpansTheChapter() {
        var book = Book(title: "T", pageCount: 3)
        book.pages[0].text = "a\n\nb"
        book.pages[1].text = nil
        book.pages[2].text = "c\n\nd\n\ne"
        let layout = SectionScrub.layout(book: book, pages: 0...2)
        XCTAssertEqual(layout.map(\.page), [0, 2])
        XCTAssertEqual(SectionScrub.offset(of: .init(page: 2, chunk: 1), in: layout), 3)
        XCTAssertEqual(SectionScrub.position(at: 3, in: layout), .init(page: 2, chunk: 1))
        XCTAssertEqual(SectionScrub.position(at: 99, in: layout), .init(page: 2, chunk: 2))
    }

    func testChapterEstimateCountsTheWholeChapter() {
        func words(_ n: Int) -> String { Array(repeating: "word", count: n).joined(separator: " ") }
        var book = Book(title: "T", pageCount: 3)
        book.pages[0].text = words(165)
        book.pages[1].text = words(165)
        book.pages[2].text = words(165)
        let e = ListeningTime.estimate(book: book, at: .init(page: 1, chunk: 0), speed: 1, section: 0...2)
        XCTAssertEqual(e.unitDone, 60, accuracy: 0.01)
        XCTAssertEqual(e.unitLeft, 120, accuracy: 0.01)
        XCTAssertEqual(e.bookLeft, 120, accuracy: 0.01)
    }
}

@MainActor
final class LibraryChapterTests: XCTestCase {
    func testFoundChaptersRefreshAsPagesConvertButClaudesAreKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        var book = Book(title: "T", pageCount: 4)
        book.pages[0].text = "Chapter 1\nStart."
        try store.save(book)
        let library = Library(store: store)
        XCTAssertFalse(library.hasChapters(book.id))
        XCTAssertEqual(library.sectionWord(for: book.id), "page")

        XCTAssertTrue(library.setPageText(bookID: book.id, index: 2, text: "Chapter 2\nNext."))
        XCTAssertTrue(library.hasChapters(book.id), "found again after more pages converted")
        XCTAssertEqual(library.sections(for: book.id).map(\.pages), [0...1, 2...3])
        XCTAssertEqual(library.sectionWord(for: book.id), "chapter")

        library.setClaudeChapters([BookChapter(title: "A", startPage: 0), BookChapter(title: "B", startPage: 3)], for: book.id)
        _ = library.setPageText(bookID: book.id, index: 3, text: "Chapter 3\nMore.")
        let reopened = Library(store: BookStore(root: root))
        XCTAssertEqual(reopened.sections(for: book.id).map(\.title), ["A", "B"], "Claude's chapters are kept")
    }
}

final class ChapterRecheckTests: XCTestCase {
    func testRomanNumeralsAndSentencesThatLookLikeHeadings() {
        XCTAssertTrue(ChapterFinder.isRomanNumeral("XIV"))
        XCTAssertTrue(ChapterFinder.isRomanNumeral("CV"))
        XCTAssertFalse(ChapterFinder.isRomanNumeral("LLC"))
        XCTAssertFalse(ChapterFinder.isRomanNumeral("XXL"))
        XCTAssertNil(ChapterFinder.heading(atTopOf: "XXL\nSize chart below."))
        XCTAssertFalse(ChapterFinder.isChapterLine("Part one of the plan failed."))
        XCTAssertFalse(ChapterFinder.isChapterLine("Book I read last summer."))
        XCTAssertTrue(ChapterFinder.isChapterLine("CHAPTER XLII"))
        XCTAssertFalse(ChapterFinder.isChapterLine("Chapter LLC"))
    }

    func testRunningHeadersAreNotChapters() {
        var book = Book(title: "T", pageCount: 30)
        for i in 0..<30 { book.pages[i].text = "CHAPTER V\nText on page \(i) goes on for a while here." }
        XCTAssertLessThan(ChapterFinder.find(in: book).count, 2, "the same heading on every page is a running header, not 30 chapters")
    }

    func testCutOffRepliesAreSalvaged() {
        let reply = "{\"chapters\": [{\"title\": \"One\", \"page\": 3}, {\"title\": \"Two\", \"page\": 9}, {\"title\": \"Thr"
        XCTAssertEqual(ChapterFinder.parse(reply, pageCount: 20).map(\.startPage), [2, 8])
    }

    func testNextSpeakableSkipsBlankAndFailedPages() {
        var book = Book(title: "T", pageCount: 5)
        book.pages[0].text = "a\n\nb"
        book.pages[1].text = ""
        book.pages[2].failedAttempts = ConversionQueue.maxFailuresPerPage
        book.pages[3].text = "[[figure:x|]]"
        book.pages[4].text = "c"
        XCTAssertEqual(SpeechPlayer.nextSpeakable(book: book, after: .init(page: 0, chunk: 0), readsCaptions: true), .init(page: 0, chunk: 1))
        XCTAssertEqual(SpeechPlayer.nextSpeakable(book: book, after: .init(page: 0, chunk: 1), readsCaptions: true), .init(page: 4, chunk: 0))
        XCTAssertNil(SpeechPlayer.nextSpeakable(book: book, after: .init(page: 4, chunk: 0), readsCaptions: true))
        var waiting = book
        waiting.pages[2].failedAttempts = 0
        XCTAssertNil(SpeechPlayer.nextSpeakable(book: waiting, after: .init(page: 0, chunk: 1), readsCaptions: true),
                     "a page not converted yet stops the search")
    }
}

@MainActor
final class ChapterChoiceTests: XCTestCase {
    func testReaderCanChoosePagesAndGoBack() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        var book = Book(title: "T", pageCount: 4)
        book.pages[0].text = "Chapter 1\nStart."
        book.pages[2].text = "Chapter 2\nNext."
        try store.save(book)
        let library = Library(store: store)
        XCTAssertTrue(library.hasChapters(book.id))
        XCTAssertEqual(library.chapterCount(for: book.id), 2)
        library.usePages(for: book.id)
        XCTAssertFalse(Library(store: BookStore(root: root)).hasChapters(book.id), "the choice is kept")
        library.findChaptersAgain(for: book.id)
        XCTAssertTrue(library.hasChapters(book.id))
    }
}
