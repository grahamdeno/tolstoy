import XCTest
@testable import Tolstoy

final class ListeningModeTests: XCTestCase {
    private let text = "It was late. The lamp was lit. Nobody spoke."

    func testSentenceStarts() {
        XCTAssertEqual(Sentences.starts(in: text), [0, 13, 31])
    }

    func testSentenceTargets() {
        XCTAssertEqual(Sentences.target(in: text, at: 15, moving: 1), .within(31))
        XCTAssertEqual(Sentences.target(in: text, at: 15, moving: -1), .within(0))
        XCTAssertEqual(Sentences.target(in: text, at: 35, moving: 1), .nextParagraph)
        XCTAssertEqual(Sentences.target(in: text, at: 2, moving: -1), .previousParagraph)
    }

    func testVoiceSampleIsTheFirstSentence() {
        XCTAssertEqual(VoiceSheet.firstSentence(text), "It was late.")
    }

    func testChimeIsAValidShortWav() throws {
        let data = try XCTUnwrap(SoftChime.wav())
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(data.count, 44 + Int(22_050 * 0.9) * 2)
    }

    func testDriftMarkIsOfferedFirst() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ p: Int) -> ReadingPosition { ReadingPosition(page: p, chunk: 0) }
        let log = [
            ListenEvent(kind: .timerStopped, date: now.addingTimeInterval(-60), position: at(12)),
            ListenEvent(kind: .drifted, date: now.addingTimeInterval(-61), position: at(10)),
            ListenEvent(kind: .play, date: now.addingTimeInterval(-3000), position: at(4)),
        ]
        let found = DozedOff.find(in: log, now: now)
        XCTAssertEqual(found?.drifted, at(10))
        XCTAssertEqual(found?.lastTouched, at(4))
    }
}

final class SentenceMoveTests: XCTestCase {
    private func book() -> Book {
        var b = Book(title: "T", pageCount: 3)
        b.pages[0].text = "A one. A two."
        b.pages[1].text = "B one. B two. B three."
        b.pages[2].text = "C one."
        return b
    }

    private func move(_ from: ReadingPosition, _ offset: Int, _ delta: Int) -> (ReadingPosition, Int) {
        let b = book()
        let r = SpeechPlayer.position(book: b, from: from, offset: offset, movingSentences: delta) { p in
            b.pages[safe: p.page]?.text.flatMap { TextChunker.chunks(from: $0)[safe: p.chunk] }
        }
        return (r.position, r.offset)
    }

    func testCarriesAcrossParagraphs() {
        let r = move(ReadingPosition(page: 0, chunk: 0), 7, 3)   // from "A two." forward 3: B three
        XCTAssertEqual(r.0, ReadingPosition(page: 1, chunk: 0))
        XCTAssertEqual(r.1, 14)
    }

    func testBackAcrossParagraphs() {
        let r = move(ReadingPosition(page: 1, chunk: 0), 0, -2)  // from "B one." back 2: A one
        XCTAssertEqual(r.0, ReadingPosition(page: 0, chunk: 0))
        XCTAssertEqual(r.1, 0)
    }

    func testStopsAtTheEnds() {
        XCTAssertEqual(move(ReadingPosition(page: 2, chunk: 0), 0, 5).0, ReadingPosition(page: 2, chunk: 0))
        XCTAssertEqual(move(ReadingPosition(page: 0, chunk: 0), 7, -9).1, 0)
    }
}

final class SmoothReadingTests: XCTestCase {
    func testPausesFollowTheWriting() {
        XCTAssertEqual(SpeechPlayer.pause(after: "and then, without a word to anyone in the house, he walked out into the"), 0, "a sentence running over a page break")
        XCTAssertEqual(SpeechPlayer.pause(after: "PART ONE"), 0.5, accuracy: 0.001)
        XCTAssertEqual(SpeechPlayer.pause(after: "Chapter 3"), 0.5, accuracy: 0.001)
        XCTAssertEqual(SpeechPlayer.pause(after: "“Come here,” she said."), 0.15, accuracy: 0.001)
        XCTAssertEqual(SpeechPlayer.pause(after: "It was a long winter, and the house was quiet for most of it."), 0.35, accuracy: 0.001)
    }
}
