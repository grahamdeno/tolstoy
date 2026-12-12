import XCTest
@testable import Tolstoy

final class AudioChapterTests: XCTestCase {
    func testChaptersAreCleanedAndStartAtZero() {
        let found = [AudioChapter(title: "Two", start: 600), AudioChapter(title: "One", start: 30), AudioChapter(title: "Dup", start: 600.2)]
        let chapters = AudioChapters.make(found, duration: 1200)
        XCTAssertEqual(chapters.map(\.title), ["Opening", "One", "Two"])
        XCTAssertEqual(chapters.first?.start, 0)
    }

    func testNoChapterMarksMeansFifteenMinuteParts() {
        let chapters = AudioChapters.make([], duration: 40 * 60)
        XCTAssertEqual(chapters.map(\.title), ["Part 1", "Part 2", "Part 3"])
        XCTAssertEqual(chapters[1].start, 900)
    }

    func testChapterAtATime() {
        let info = AudioInfo(fileName: "source.m4b", duration: 1000,
                             chapters: [AudioChapter(title: "A", start: 0), AudioChapter(title: "B", start: 400)])
        XCTAssertEqual(info.chapter(at: 399), 0)
        XCTAssertEqual(info.chapter(at: 400), 1)
        XCTAssertEqual(info.end(of: 0), 400)
        XCTAssertEqual(info.end(of: 1), 1000)
        XCTAssertEqual(AudioChapters.durationLabel(3600 * 4 + 12 * 60), "4 h 12 min")
        XCTAssertEqual(AudioChapters.durationLabel(38 * 60), "38 min")
    }

    func testNarratorSpeedStaysInRange() {
        XCTAssertEqual(SpeechPlayer.narratorRate(3), 2.5)
        XCTAssertEqual(SpeechPlayer.narratorRate(0.2), 0.5)
        XCTAssertEqual(SpeechPlayer.narratorRate(1.25), 1.25)
    }
}

final class PairedPlaceTests: XCTestCase {
    func testFractionAndBackAgain() {
        let counts = [4, 6]   // pages 10 and 11
        let chunks: (Int) -> Int = { counts[$0 - 10] }
        let place = ReadingPosition(page: 11, chunk: 1)
        let fraction = PairedPlace.fraction(of: place, in: 10...11, chunksOnPage: chunks)
        XCTAssertEqual(fraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(PairedPlace.position(at: fraction, in: 10...11, chunksOnPage: chunks), place)
        XCTAssertEqual(PairedPlace.position(at: 1, in: 10...11, chunksOnPage: chunks), ReadingPosition(page: 11, chunk: 5))
    }

    func testSameChapterAboutTheSamePoint() {
        let audio = AudioInfo(fileName: "a.m4b", duration: 3000,
                              chapters: [AudioChapter(title: "1", start: 0), AudioChapter(title: "2", start: 1000)])
        XCTAssertEqual(PairedPlace.seconds(chapter: 1, fraction: 0.5, in: audio), 2000)
        XCTAssertEqual(PairedPlace.seconds(chapter: 9, fraction: 0, in: audio), 1000, "past the last chapter goes to the last")
        let back = PairedPlace.chapterAndFraction(at: 2000, in: audio)
        XCTAssertEqual(back.chapter, 1)
        XCTAssertEqual(back.fraction, 0.5, accuracy: 0.001)
    }
}

final class TitleMatchTests: XCTestCase {
    func testSubtitlesArticlesAndPunctuationAreIgnored() {
        XCTAssertTrue(TitleMatch.same("The Idiot: A Novel (Unabridged)", "Idiot"))
        XCTAssertTrue(TitleMatch.same("War and Peace", "war & peace".replacingOccurrences(of: "&", with: "and")))
        XCTAssertFalse(TitleMatch.same("The Idiot", "The Gambler"))
        XCTAssertFalse(TitleMatch.same("", ""))
        XCTAssertEqual(TitleMatch.key("A"), "a", "a one-word title keeps its word")
    }
}

@MainActor
final class PairingAndDuplicateTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func audiobook(_ title: String, store: BookStore, chapters: Int = 2) throws -> Book {
        var book = Book(title: title, pageCount: chapters)
        for i in 0..<chapters { book.pages[i].text = "Chapter \(i + 1)" }
        try store.save(book)
        let info = AudioInfo(fileName: "source.m4b", duration: Double(chapters) * 1000,
                             chapters: (0..<chapters).map { AudioChapter(title: "Chapter \($0 + 1)", start: Double($0) * 1000) })
        try store.saveAudioInfo(info, for: book.id)
        return book
    }

    private func ebook(_ title: String, store: BookStore) throws -> Book {
        var book = Book(title: title, pageCount: 2)
        book.pages[0].text = "Chapter 1\n\nOne.\n\nTwo."
        book.pages[1].text = "Chapter 2\n\nThree.\n\nFour."
        try store.save(book)
        return book
    }

    func testPairingHidesTheAudiobookAndUnpairingBringsItBack() throws {
        let store = BookStore(root: root)
        let audio = try audiobook("Idiot (Unabridged)", store: store)
        let text = try ebook("The Idiot", store: store)
        let library = Library(store: store)
        XCTAssertEqual(library.pairCandidate(for: audio.id), text.id)
        XCTAssertNil(library.duplicate(of: audio.id), "an audiobook and an ebook are a pair, not duplicates")
        XCTAssertTrue(library.pair(audio: audio.id, text: text.id))
        XCTAssertEqual(library.shelfBooks.map(\.id), [text.id], "only the ebook shows")
        XCTAssertEqual(Library(store: BookStore(root: root)).pairedAudio(forText: text.id), audio.id, "saved")
        library.unpair(text.id)
        XCTAssertEqual(Set(library.shelfBooks.map(\.id)), [audio.id, text.id])
        XCTAssertNotNil(library.book(id: audio.id), "nothing deleted")
    }

    func testListeningMovesTheEbookToTheSameChapter() throws {
        let store = BookStore(root: root)
        let audio = try audiobook("Idiot", store: store)
        let text = try ebook("Idiot", store: store)
        let library = Library(store: store)
        library.pair(audio: audio.id, text: text.id)
        library.setAudioSeconds(1500, for: audio.id)   // halfway through chapter 2
        library.syncPairedText(fromAudio: audio.id)
        XCTAssertEqual(library.book(id: text.id)?.position.page, 1)
        let start = try XCTUnwrap(library.narratorStart(forText: text.id))
        XCTAssertEqual(start.seconds, 1500, "nobody read on, so the narrator resumes exactly")
        library.setPosition(bookID: text.id, position: ReadingPosition(page: 0, chunk: 0))
        XCTAssertEqual(library.narratorStart(forText: text.id)?.seconds, 0, "read back to the start: the narrator follows")
    }

    func testDuplicatesByFingerprintAndByTitle() throws {
        let store = BookStore(root: root)
        let a = try ebook("Middlemarch", store: store)
        let b = try ebook("Middlemarch: A Study of Provincial Life", store: store)
        let c = try ebook("Persuasion", store: store)
        let library = Library(store: store)
        XCTAssertEqual(library.duplicate(of: b.id)?.existing, a.id)
        XCTAssertEqual(library.duplicate(of: b.id)?.identical, false)
        library.setFingerprint("abc", for: a.id)
        library.setFingerprint("abc", for: c.id)
        XCTAssertEqual(library.duplicate(of: c.id)?.existing, a.id)
        XCTAssertEqual(library.duplicate(of: c.id)?.identical, true, "same file whatever its name")
        XCTAssertNil(library.duplicate(of: c.id, ignoring: [a.id]), "books added later in the same batch are ignored")
        library.delete(bookID: a.id)
        XCTAssertNil(library.duplicate(of: c.id))
    }

    func testLossMessageNamesWhatGoes() throws {
        let store = BookStore(root: root)
        let blank = Book(title: "Blank", pageCount: 2)
        try store.save(blank)
        let book = try ebook("Emma", store: store)
        let library = Library(store: store)
        XCTAssertTrue(ImportDecisionsView.lossMessage(library: library, bookID: blank.id).hasPrefix("Nothing you've added"))
        library.addNote(ReadingNote(kind: .moment, position: .start, text: "x"), to: book.id)
        library.setPosition(bookID: book.id, position: ReadingPosition(page: 1, chunk: 0))
        let message = ImportDecisionsView.lossMessage(library: library, bookID: book.id)
        XCTAssertTrue(message.hasPrefix("Your place, 1 note"), message)
    }

    func testFinishedFilterAndSearch() throws {
        let store = BookStore(root: root)
        let a = try ebook("Emma", store: store)
        _ = try ebook("Persuasion", store: store)
        let library = Library(store: store)
        library.setFinished(a.id, true)
        XCTAssertEqual(library.items(.finished).map(\.title), ["Emma"])
        let hits = LibrarySearchResults.hits(query: "emm", library: library)
        XCTAssertEqual(hits.first?.bookID, a.id)
    }
}

final class BackupTests: XCTestCase {
    private var base: URL!

    override func setUp() {
        base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: base)
    }

    private func write(_ text: String, _ path: String, in folder: URL) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testBackUpCopiesOnlyChangesAndMirrorsDeletes() throws {
        let root = base.appendingPathComponent("Books")
        let cloud = base.appendingPathComponent("iCloud")
        try write("{}", "A/book.json", in: root)
        try write("notes", "A/notes.json", in: root)
        try write("{}", "B/book.json", in: root)
        let first = try Backup.backUp(root: root, into: cloud, appVersion: "0.15.0")
        XCTAssertEqual(first.copied, 3)
        XCTAssertEqual(first.books, 2)
        let second = try Backup.backUp(root: root, into: cloud, appVersion: "0.15.0")
        XCTAssertEqual(second.copied, 0, "nothing changed")
        try FileManager.default.removeItem(at: root.appendingPathComponent("B"))
        let third = try Backup.backUp(root: root, into: cloud, appVersion: "0.15.0")
        XCTAssertEqual(third.removed, 1)
        XCTAssertNotNil(Backup.marker(in: cloud), "the folder holding Tolstoy Backup is accepted too")
    }

    func testRestoreSetsTheCurrentLibraryAside() throws {
        let root = base.appendingPathComponent("Books")
        let cloud = base.appendingPathComponent("iCloud")
        try write("old", "A/book.json", in: root)
        _ = try Backup.backUp(root: root, into: cloud, appVersion: "0.15.0")
        try write("newer", "A/book.json", in: root)
        try write("{}", "C/book.json", in: root)
        let aside = try Backup.restore(from: cloud.appendingPathComponent(Backup.folderName), root: root)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("A/book.json"), encoding: .utf8), "old")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("C").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: aside.appendingPathComponent("C/book.json").path), "set aside, not deleted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(Backup.markerName).path))
    }

    func testAnEmptyLibraryNeverWipesABackup() throws {
        let root = base.appendingPathComponent("Books")
        let cloud = base.appendingPathComponent("iCloud")
        try write("{}", "A/book.json", in: root)
        _ = try Backup.backUp(root: root, into: cloud, appVersion: "0.15.0")
        let fresh = base.appendingPathComponent("Fresh")
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        XCTAssertThrowsError(try Backup.backUp(root: fresh, into: cloud, appVersion: "0.15.0"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloud.appendingPathComponent("\(Backup.folderName)/A/book.json").path))
    }

    func testIncompleteBackupIsRefusedAndNothingChanges() throws {
        let root = base.appendingPathComponent("Books")
        let cloud = base.appendingPathComponent("iCloud")
        try write("{}", "A/book.json", in: root)
        try write("{}", "B/book.json", in: root)
        _ = try Backup.backUp(root: root, into: cloud, appVersion: "0.15.0")
        try FileManager.default.removeItem(at: cloud.appendingPathComponent("\(Backup.folderName)/B"))
        XCTAssertThrowsError(try Backup.restore(from: cloud, root: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("B/book.json").path))
    }

    func testNotABackupIsRefused() {
        XCTAssertThrowsError(try Backup.restore(from: base, root: base.appendingPathComponent("Books")))
    }

    func testWeeklyIsDue() {
        let now = Date()
        XCTAssertTrue(Backup.isDue(last: nil, now: now))
        XCTAssertFalse(Backup.isDue(last: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(Backup.isDue(last: now.addingTimeInterval(-8 * 24 * 3600), now: now))
    }
}

@MainActor
final class BackupFolderChoiceTests: XCTestCase {
    func testAFolderWithABackupIsNotUsedUntilChosen() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let old = base.appendingPathComponent("OldBooks")
        let book = old.appendingPathComponent("A/book.json")
        try FileManager.default.createDirectory(at: book.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: book)
        let cloud = base.appendingPathComponent("iCloud")
        _ = try Backup.backUp(root: old, into: cloud, appVersion: "0.15.0")

        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let runner = BackupRunner(defaults: defaults)
        let library = Library(store: BookStore(root: base.appendingPathComponent("NewBooks")))
        guard case .backup(let marker) = runner.choose(folder: cloud, library: library) else {
            return XCTFail("the existing backup should be found")
        }
        XCTAssertEqual(marker?.books, 1)
        XCTAssertFalse(runner.hasFolder, "not remembered, so no weekly backup can mirror over it")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloud.appendingPathComponent("\(Backup.folderName)/A/book.json").path))
    }

    func testBackedUpBooksWithoutAMarkerStillCount() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let book = base.appendingPathComponent("\(Backup.folderName)/A/book.json")
        try FileManager.default.createDirectory(at: book.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: book)
        XCTAssertTrue(Backup.holdsBooks(base))
        XCTAssertFalse(Backup.holdsBooks(base.appendingPathComponent("Elsewhere")))
    }
}
