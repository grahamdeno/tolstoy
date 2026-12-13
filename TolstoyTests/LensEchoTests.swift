import XCTest
@testable import Tolstoy

final class LensEchoTests: XCTestCase {
    func testCosineDistance() {
        XCTAssertEqual(Echoes.cosineDistance([1, 0], [1, 0]), 0, accuracy: 0.0001)
        XCTAssertEqual(Echoes.cosineDistance([1, 0], [0, 1]), 1, accuracy: 0.0001)
        XCTAssertEqual(Echoes.cosineDistance([1, 0], [-1, 0]), 2, accuracy: 0.0001)
        XCTAssertEqual(Echoes.cosineDistance([], []), 2)
    }

    func testDepthsInOrder() {
        XCTAssertEqual(LensView.Depth.allCases.map(\.title), ["Shelf", "Book", "Sentence"])
    }
}

final class VoiceFilterTests: XCTestCase {
    func testNoveltyAndEloquenceVoicesAreLeftOut() {
        XCTAssertTrue(VoiceList.isNoveltyOrEloquence("com.apple.speech.synthesis.voice.Zarvox"))
        XCTAssertTrue(VoiceList.isNoveltyOrEloquence("com.apple.eloquence.en-US.Grandpa"))
        XCTAssertFalse(VoiceList.isNoveltyOrEloquence("com.apple.voice.premium.en-US.Zoe"))
    }

    func testListOnlyHoldsAllowedVoices() {
        for voice in VoiceList.available() {
            XCTAssertFalse(VoiceList.isNoveltyOrEloquence(voice.identifier))
        }
    }
}
