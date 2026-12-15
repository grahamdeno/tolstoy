import XCTest
@testable import Tolstoy

/// 0.56.0: audiobooks that don't need to live on the phone.
final class AudioMatchTests: XCTestCase {
    private func found(_ title: String, author: String = "Leo Tolstoy", seconds: Int?, sections: Int?) -> BookFinder.Found {
        BookFinder.Found(id: "lv1", kind: .audiobook, title: title, author: author, seconds: seconds,
                         download: URL(string: "https://archive.org/download/x/x.zip")!, sections: sections)
    }

    func testSeveralFilesMatchWithinOnePercentAndSameFiles() {
        XCTAssertTrue(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                      title: "Confession", author: "Tolstoy", duration: 10_080, parts: 12))
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                       title: "Confession", author: "Tolstoy", duration: 10_150, parts: 12))
    }

    func testLengthOffByMoreThanTwoPercentDoesNotMatch() {
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                       title: "Confession", author: "Tolstoy", duration: 10_300, parts: 12))
    }

    func testDifferentFileCountDoesNotMatch() {
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                       title: "Confession", author: "Tolstoy", duration: 10_000, parts: 11))
    }

    func testSeveralFilesNeedAKnownSectionCount() {
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: nil),
                                       title: "Confession", author: "Tolstoy", duration: 10_000, parts: 12))
    }

    func testSingleFileNeedsHalfAPercentAndAnAuthor() {
        XCTAssertTrue(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                      title: "Confession", author: "Leo Tolstoy", duration: 10_040, parts: nil))
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                       title: "Confession", author: "Leo Tolstoy", duration: 10_100, parts: nil))
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                       title: "Confession", author: nil, duration: 10_000, parts: nil))
    }

    func testAuthorsNeedTheSameLastName() {
        XCTAssertFalse(AudioMatch.authorFits("Marcus Tullius Cicero", "Marcus Aurelius"))
        XCTAssertTrue(AudioMatch.authorFits("Leo Tolstoy", "Tolstoy, Leo".components(separatedBy: ", ").reversed().joined(separator: " ")))
        XCTAssertTrue(AudioMatch.authorFits("Marcus Aurelius", "Marcus Aurelius"))
    }

    func testSeveralFittingRecordingsMeansNoMatch() {
        let a = found("A Confession", seconds: 10_000, sections: nil)
        var b = a
        b.id = "lv2"
        XCTAssertNil(AudioMatch.only([a, b], title: "Confession", author: "Tolstoy", duration: 10_000, parts: nil))
        XCTAssertEqual(AudioMatch.only([a], title: "Confession", author: "Tolstoy", duration: 10_000, parts: nil)?.id, "lv1")
    }

    func testOtherTitleOrAuthorDoesNotMatch() {
        XCTAssertFalse(AudioMatch.fits(found("War and Peace", seconds: 10_000, sections: nil),
                                       title: "Confession", author: "Tolstoy", duration: 10_000, parts: nil))
        XCTAssertFalse(AudioMatch.fits(found("A Confession", author: "Augustine of Hippo", seconds: 10_000, sections: nil),
                                       title: "Confession", author: "Leo Tolstoy", duration: 10_000, parts: nil))
    }

    func testNoLengthNeverMatches() {
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: nil, sections: nil),
                                       title: "Confession", author: "Tolstoy", duration: 10_000, parts: nil))
    }

    func testOnlyDownloadsOrConfirmedMatchesAreTrusted() {
        let link = URL(string: "https://archive.org/download/a/a.zip")!
        XCTAssertTrue(AudioSource(id: "lv1", download: link, match: .download, date: Date()).trusted)
        XCTAssertFalse(AudioSource(id: "lv1", download: link, match: .title, date: Date()).trusted)
        XCTAssertTrue(AudioSource(id: "lv1", download: link, match: .title, date: Date(), confirmed: true).trusted)
    }

    func testQueryDropsSubtitle() {
        XCTAssertEqual(AudioMatch.query(for: "Meditations: A New Translation"), "Meditations")
        XCTAssertEqual(AudioMatch.query(for: "Walden (Version 2)"), "Walden")
    }
}

final class AudioRestoreTests: XCTestCase {
    private func info(_ starts: [Double], duration: Double, seconds: Double = 0) -> AudioInfo {
        var i = AudioInfo(fileName: "part-001.mp3", duration: duration,
                          chapters: starts.enumerated().map { AudioChapter(title: "New \($0.offset)", start: $0.element) })
        i.seconds = seconds
        return i
    }

    func testSameChapterCountKeepsTitlesAtNewTimes() {
        var old = info([0, 100, 200], duration: 300, seconds: 150)
        old.chapters = old.chapters.enumerated().map { AudioChapter(title: "Old \($0.offset)", start: $0.element.start) }
        let merged = AudioRestore.merged(old: old, new: info([0, 110, 210], duration: 310))
        XCTAssertEqual(merged.chapters.map(\.title), ["Old 0", "Old 1", "Old 2"])
        XCTAssertEqual(merged.chapters.map(\.start), [0, 110, 210])
        XCTAssertEqual(merged.seconds, 150)
    }

    func testDifferentChapterCountKeepsOldChaptersScaledAndPlaceByTime() {
        let old = info([0, 100, 200], duration: 300, seconds: 250)
        let merged = AudioRestore.merged(old: old, new: info([0, 50, 100, 150], duration: 240))
        XCTAssertEqual(merged.chapters.map(\.title), old.chapters.map(\.title))
        XCTAssertEqual(merged.chapters.map { $0.start.rounded() }, [0, 80, 160])
        XCTAssertEqual(merged.seconds, 240, "The place is kept by time, within the new length.")
        XCTAssertEqual(merged.duration, 240)
    }
}

final class TimingTests: XCTestCase {
    func testTimingMovedWhenLengthOrChaptersShift() {
        let a = AudioInfo(fileName: "x", duration: 100, chapters: [AudioChapter(title: "1", start: 0), AudioChapter(title: "2", start: 50)])
        var b = a
        XCTAssertFalse(Library.timingMoved(old: a, new: b))
        b.chapters[1].start = 52
        XCTAssertTrue(Library.timingMoved(old: a, new: b))
    }
}

final class StorageSuggestionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func c(_ id: UUID = UUID(), source: Bool = true, downloaded: Bool = true, finished: Bool = false,
                   readingNow: Bool = false, seconds: Double = 0, opened: Date? = nil, bytes: Int64 = 100) -> StorageSuggestions.Candidate {
        .init(id: id, canDownloadAgain: source, downloaded: downloaded, finished: finished, readingNow: readingNow,
              seconds: seconds, lastOpened: opened, bytes: bytes)
    }

    func testOrderFinishedThenNotStartedThenUntouched() {
        let old = now.addingTimeInterval(-100 * 86_400)
        let list = StorageSuggestions.suggestions([
            c(seconds: 500, opened: old, bytes: 900),
            c(bytes: 50),
            c(finished: true, seconds: 500, opened: now, bytes: 10),
        ], now: now)
        XCTAssertEqual(list.map(\.reason), [.finished, .notStarted, .untouched])
    }

    func testNeverSuggestsReadingNowNoSourceOrAlreadyRemoved() {
        let list = StorageSuggestions.suggestions([
            c(finished: true, readingNow: true),
            c(source: false, finished: true),
            c(downloaded: false, finished: true),
        ], now: now)
        XCTAssertTrue(list.isEmpty)
    }

    func testRecentlyOpenedIsNotSuggested() {
        let list = StorageSuggestions.suggestions([c(seconds: 500, opened: now.addingTimeInterval(-10 * 86_400))], now: now)
        XCTAssertTrue(list.isEmpty)
    }

    func testLargestFirstWithinAReason() {
        let list = StorageSuggestions.suggestions([c(finished: true, bytes: 10), c(finished: true, bytes: 500)], now: now)
        XCTAssertEqual(list.map(\.bytes), [500, 10])
    }
}

final class AudioFilesTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("audio-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testOwnAudioFileNames() {
        XCTAssertTrue(BookStore.isOwnAudioFile("source.m4b"))
        XCTAssertTrue(BookStore.isOwnAudioFile("part-001.mp3"))
        XCTAssertFalse(BookStore.isOwnAudioFile("source.pdf"))
        XCTAssertFalse(BookStore.isOwnAudioFile("source.epub"))
        XCTAssertFalse(BookStore.isOwnAudioFile("cover.jpg"))
        XCTAssertFalse(BookStore.isOwnAudioFile("part-.mp3"))
        XCTAssertFalse(BookStore.isOwnAudioFile("partial.mp3"))
    }

    func testRemovingAudioKeepsEverythingElse() throws {
        let store = BookStore(root: root)
        let id = UUID()
        let folder = store.folder(for: id)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("narration"), withIntermediateDirectories: true)
        for name in ["part-001.mp3", "part-002.mp3", "audio.json", "book.json", "cover.jpg", "notes.json", "narration/0.json"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        XCTAssertEqual(store.audioBytes(for: id), 2)
        try store.removeAudioFiles(for: id)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(left, ["audio.json", "book.json", "cover.jpg", "narration", "notes.json"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("narration/0.json").path))
    }

    func testSourcesRoundTripAndDamagedFileIsSetAside() throws {
        let store = BookStore(root: root)
        let id = UUID()
        let source = AudioSource(id: "lv7", download: URL(string: "https://archive.org/download/a/a.zip")!,
                                 match: .title, date: Date(timeIntervalSince1970: 1_700_000_000))
        try store.saveAudioSources([id: source])
        XCTAssertEqual(store.loadAudioSources()[id], source)
        try Data("not json".utf8).write(to: store.audioSourcesURL)
        XCTAssertTrue(store.loadAudioSources().isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("audio-sources.damaged-") }, "Set aside, never deleted.")
    }

    func testNarrationIsSetAsideNotDeleted() throws {
        let store = BookStore(root: root)
        let id = UUID()
        let narration = store.folder(for: id).appendingPathComponent("narration")
        try FileManager.default.createDirectory(at: narration, withIntermediateDirectories: true)
        try Data("m".utf8).write(to: narration.appendingPathComponent("0.json"))
        store.setAsideNarration(for: id)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.folder(for: id).path)
        XCTAssertFalse(names.contains("narration"))
        XCTAssertTrue(names.contains { $0.hasPrefix("narration.set-aside-") })
    }

    func testSourcesWithoutNewFieldsStillDecode() throws {
        let json = #"{"id":"lv1","download":"https://archive.org/download/a/a.zip","match":"download","date":"2026-12-14T00:00:00Z"}"#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let source = try d.decode(AudioSource.self, from: Data(json.utf8))
        XCTAssertNil(source.title)
        XCTAssertTrue(source.trusted)
    }

    func testOldDownloadTicketsStillDecode() throws {
        let old = #"{"jobID":"j","title":"T","author":"A","isAudio":true,"seconds":5}"#
        let ticket = try JSONDecoder().decode(DownloadTicket.self, from: Data(old.utf8))
        XCTAssertNil(ticket.restoreFor)
        XCTAssertNil(ticket.sourceID)
    }
}

/// 0.57.0: your folder.
final class AudioFolderTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("folder-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testSubfolderNameIsSafe() {
        let id = UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000000")!
        XCTAssertEqual(FolderIO.subfolderName(title: "Notes: from the #Underground?", id: id),
                       "Tolstoy - Notes from the Underground - 1a2b3c4d")
    }

    func testMatchNeedsEveryFileBySizeAndHash() {
        let local = [(name: "part-001.mp3", size: Int64(10), sha: { Optional("a") }),
                     (name: "part-002.mp3", size: Int64(20), sha: { Optional("b") })]
        let folder = [(path: "x/1.mp3", size: Int64(10), sha: { Optional("a") }),
                      (path: "x/2.mp3", size: Int64(20), sha: { Optional("b") })]
        let match = FolderIO.match(local: local, folder: folder)
        XCTAssertEqual(match?.map(\.path), ["x/1.mp3", "x/2.mp3"])
        XCTAssertEqual(match?.map(\.local), ["part-001.mp3", "part-002.mp3"])
        XCTAssertNil(FolderIO.match(local: local, folder: [folder[0]]), "A missing file means no match.")
        let wrong = [(path: "x/1.mp3", size: Int64(10), sha: { Optional("z") }), folder[1]]
        XCTAssertNil(FolderIO.match(local: local, folder: wrong), "Same size, different contents: no match.")
    }

    func testOnlySameSizeFilesAreRead() {
        var read = 0
        let local = [(name: "source.m4b", size: Int64(10), sha: { Optional("a") })]
        let folder = [(path: "big.m4b", size: Int64(999), sha: { () -> String? in read += 1; return "q" }),
                      (path: "same.m4b", size: Int64(10), sha: { () -> String? in read += 1; return "a" })]
        XCTAssertEqual(FolderIO.match(local: local, folder: folder)?.first?.path, "same.m4b")
        XCTAssertEqual(read, 1, "A file of another size is never downloaded to be read.")
    }

    func testCoordinatedCopyAndHash() throws {
        let a = root.appendingPathComponent("a.mp3"), b = root.appendingPathComponent("sub/b.mp3")
        try Data("sound".utf8).write(to: a)
        try FolderIO.coordinatedCreateFolder(root.appendingPathComponent("sub"))
        try FolderIO.coordinatedCopy(from: a, to: b)
        XCTAssertEqual(FolderIO.coordinatedHash(b), FileFingerprint.of(a))
        XCTAssertEqual(FolderIO.audioFiles(under: root).map(\.path).sorted(), ["a.mp3", "sub/b.mp3"])
    }

    func testStillThereChecksEveryFileAndSize() throws {
        let sub = root.appendingPathComponent("b", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data("12345".utf8).write(to: sub.appendingPathComponent("part-001.mp3"))
        let good = FolderCopy(files: [FolderFile(path: "b/part-001.mp3", local: "part-001.mp3", sha: "x", size: 5)], date: Date())
        XCTAssertNoThrow(try FolderIO.stillThere(good, under: root))
        var wrongSize = good
        wrongSize.files[0].size = 6
        XCTAssertThrowsError(try FolderIO.stillThere(wrongSize, under: root))
        var gone = good
        gone.files[0].path = "b/part-002.mp3"
        XCTAssertThrowsError(try FolderIO.stillThere(gone, under: root))
    }

    func testEmptyFilesNeverMatch() {
        let local = [(name: "source.mp3", size: Int64(0), sha: { Optional("e") })]
        let folder = [(path: "x.mp3", size: Int64(0), sha: { Optional("e") })]
        XCTAssertNil(FolderIO.match(local: local, folder: folder))
    }

    func testFolderFileRoundTripAndDamagedSetAside() throws {
        let store = BookStore(root: root)
        var folder = AudioFolderStore(bookmark: Data([1, 2]), name: "Tolstoy Audiobooks")
        folder.copies[UUID().uuidString] = FolderCopy(files: [FolderFile(path: "x/source.m4b", local: "source.m4b", sha: "a")],
                                                     date: Date(timeIntervalSince1970: 1_700_000_000))
        try store.saveAudioFolder(folder)
        XCTAssertEqual(store.loadAudioFolder(), folder)
        try Data("nope".utf8).write(to: store.audioFolderURL)
        XCTAssertEqual(store.loadAudioFolder(), AudioFolderStore())
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("audio-folder.damaged-") })
    }
}

/// 0.57.2: an .mp4 audiobook (an "MPEG-4 movie" holding sound) imports and is treated as the book's sound file.
@MainActor
final class Mp4AudiobookTests: XCTestCase {
    func testMp4IsAnAudiobookFile() {
        XCTAssertTrue(AudiobookReader.extensions.contains("mp4"))
        XCTAssertTrue(BookStore.isOwnAudioFile("source.mp4"))
        XCTAssertTrue(ImportRunner.contentTypes.contains(.mpeg4Movie))
    }
}
