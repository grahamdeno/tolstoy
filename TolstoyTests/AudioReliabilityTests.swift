import AVFoundation
import XCTest
@testable import Tolstoy

/// 0.71.0: listening that keeps working through calls, directions, the car, AirPods and Siri.
final class AudioReliabilityTests: XCTestCase {
    func testResumesOnlyAfterAShortInterruptionIOSSaysToResume() {
        XCTAssertTrue(SpeechPlayer.shouldResumeAfterInterruption(wasPlaying: true, shouldResume: true, pausedFor: 20))
        XCTAssertFalse(SpeechPlayer.shouldResumeAfterInterruption(wasPlaying: true, shouldResume: false, pausedFor: 20),
                       "another app took the sound: stay paused")
        XCTAssertFalse(SpeechPlayer.shouldResumeAfterInterruption(wasPlaying: false, shouldResume: true, pausedFor: 20),
                       "it wasn't playing before")
        XCTAssertFalse(SpeechPlayer.shouldResumeAfterInterruption(wasPlaying: true, shouldResume: true, pausedFor: 11 * 60),
                       "a long call: don't start on its own")
    }

    func testReadingOnIsMoreThanAGlance() {
        let here = ReadingPosition(page: 4, chunk: 2)
        XCTAssertFalse(SpeechPlayer.readOn(from: here, to: ReadingPosition(page: 4, chunk: 3)))
        XCTAssertTrue(SpeechPlayer.readOn(from: here, to: ReadingPosition(page: 4, chunk: 5)))
        XCTAssertTrue(SpeechPlayer.readOn(from: here, to: ReadingPosition(page: 5, chunk: 0)))
    }

    func testRemoteSkipIsThirtySeconds() {
        XCTAssertEqual(SpeechPlayer.remoteSkip, 30)
        XCTAssertTrue(SpeechPlayer.remoteRates.contains(1))
        XCTAssertEqual(SpeechPlayer.remoteRates, SpeechPlayer.remoteRates.sorted())
    }

    func testLogKeepsTheLastEvents() {
        var list: [ListeningLog.Entry] = []
        for i in 0..<(ListeningLog.limit + 25) { list = ListeningLog.appending(.init(at: Date(), text: "\(i)"), to: list) }
        XCTAssertEqual(list.count, ListeningLog.limit)
        XCTAssertEqual(list.last?.text, "\(ListeningLog.limit + 24)")
        XCTAssertEqual(ListeningLog.ports([.carAudio, .bluetoothA2DP]), "car + Bluetooth")
        XCTAssertEqual(ListeningLog.ports([]), "nothing")
    }

    func testSiriMatchesTitlesByEveryWord() {
        let books = [BookEntity(id: UUID(), title: "Anna Karénina"), BookEntity(id: UUID(), title: "War and Peace")]
        XCTAssertEqual(BookQuery.matching("anna karenina", in: books).map(\.title), ["Anna Karénina"])
        XCTAssertEqual(BookQuery.matching("peace", in: books).map(\.title), ["War and Peace"])
        XCTAssertTrue(BookQuery.matching("", in: books).isEmpty)
    }

    func testWordAndParagraphCountsAgree() {
        let page = "One two three.\n\nFour five six seven.\n\nEight."
        XCTAssertEqual(Library.chunkIndex(in: page, word: 0), 0)
        XCTAssertEqual(Library.chunkIndex(in: page, word: 3), 1)
        XCTAssertEqual(Library.chunkIndex(in: page, word: 7), 2)
        let chunks = TextChunker.chunks(from: page)
        XCTAssertEqual(chunks.count, 3)
        let range = NarratorFollow.range(in: chunks, chunk: 1, word: 4)
        XCTAssertEqual(range.map { (chunks[1] as NSString).substring(with: $0) }, "five")
        XCTAssertNil(NarratorFollow.range(in: chunks, chunk: 0, word: 4))
    }

    func testReadyAheadTakesEachRecordingOnce() {
        let audio = UUID(), ebook = UUID(), other = UUID()
        let pairs = [ebook: audio]
        let found = AudioStorage.aheadCandidates(last: ebook, firstWanted: audio, audioFor: { pairs[$0] ?? ($0 == audio ? audio : nil) })
        XCTAssertEqual(found, [audio])
        XCTAssertEqual(AudioStorage.aheadCandidates(last: other, firstWanted: nil, audioFor: { _ in nil }), [])
    }
}
