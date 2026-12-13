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
