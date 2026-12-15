import XCTest
@testable import Tolstoy

/// 0.56.0: audiobooks that don't need to live on the phone.
final class AudioMatchTests: XCTestCase {
    private func found(_ title: String, author: String = "Leo Tolstoy", seconds: Int?, sections: Int?) -> BookFinder.Found {
        BookFinder.Found(id: "lv1", kind: .audiobook, title: title, author: author, seconds: seconds,
                         download: URL(string: "https://archive.org/download/x/x.zip")!, sections: sections)
    }

    func testMatchesWithinTwoPercentAndSameFiles() {
        XCTAssertTrue(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                      title: "Confession", author: "Tolstoy", duration: 10_150, parts: 12))
    }

    func testLengthOffByMoreThanTwoPercentDoesNotMatch() {
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                       title: "Confession", author: nil, duration: 10_300, parts: 12))
    }

    func testDifferentFileCountDoesNotMatch() {
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                       title: "Confession", author: nil, duration: 10_000, parts: 11))
    }

    func testSeveralFilesNeedAKnownSectionCount() {
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: nil),
                                       title: "Confession", author: nil, duration: 10_000, parts: 12))
    }

    func testSingleFileMatchesOnLengthAndTitle() {
        XCTAssertTrue(AudioMatch.fits(found("A Confession", seconds: 10_000, sections: 12),
                                      title: "Confession", author: nil, duration: 10_000, parts: nil))
    }

    func testOtherTitleOrAuthorDoesNotMatch() {
        XCTAssertFalse(AudioMatch.fits(found("War and Peace", seconds: 10_000, sections: nil),
                                       title: "Confession", author: nil, duration: 10_000, parts: nil))
        XCTAssertFalse(AudioMatch.fits(found("A Confession", author: "Augustine of Hippo", seconds: 10_000, sections: nil),
                                       title: "Confession", author: "Leo Tolstoy", duration: 10_000, parts: nil))
    }

    func testNoLengthNeverMatches() {
        XCTAssertFalse(AudioMatch.fits(found("A Confession", seconds: nil, sections: nil),
                                       title: "Confession", author: nil, duration: 10_000, parts: nil))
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

    func testDifferentChapterCountKeepsOldChaptersAndPlaceByTime() {
        let old = info([0, 100, 200], duration: 300, seconds: 250)
        let merged = AudioRestore.merged(old: old, new: info([0, 50, 100, 150], duration: 240))
        XCTAssertEqual(merged.chapters, old.chapters)
        XCTAssertEqual(merged.seconds, 240, "The place is kept by time, within the new length.")
        XCTAssertEqual(merged.duration, 240)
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

    func testOldDownloadTicketsStillDecode() throws {
        let old = #"{"jobID":"j","title":"T","author":"A","isAudio":true,"seconds":5}"#
        let ticket = try JSONDecoder().decode(DownloadTicket.self, from: Data(old.utf8))
        XCTAssertNil(ticket.restoreFor)
        XCTAssertNil(ticket.sourceID)
    }
}
