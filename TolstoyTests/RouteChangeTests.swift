import AVFoundation
import XCTest
@testable import Tolstoy

/// 0.69.2: the book pauses when Bluetooth, headphones, the car or AirPlay go away, whatever reason iOS gives.
final class RouteChangeTests: XCTestCase {
    private let other = AVAudioSession.RouteChangeReason.categoryChange.rawValue

    func testBluetoothGoneToSpeakerPausesWhateverTheReason() {
        XCTAssertTrue(SpeechPlayer.shouldPauseOnRouteChange(reason: other, previous: [.bluetoothA2DP], current: [.builtInSpeaker]))
        XCTAssertTrue(SpeechPlayer.shouldPauseOnRouteChange(reason: nil, previous: [.carAudio], current: [.builtInSpeaker]))
    }

    func testOldDeviceUnavailableAlwaysPauses() {
        XCTAssertTrue(SpeechPlayer.shouldPauseOnRouteChange(reason: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
                                                            previous: [], current: []))
    }

    func testConnectingOrSwitchingBetweenPersonalOutputsKeepsPlaying() {
        XCTAssertFalse(SpeechPlayer.shouldPauseOnRouteChange(reason: other, previous: [.builtInSpeaker], current: [.bluetoothA2DP]))
        XCTAssertFalse(SpeechPlayer.shouldPauseOnRouteChange(reason: other, previous: [.headphones], current: [.bluetoothA2DP]))
        XCTAssertFalse(SpeechPlayer.shouldPauseOnRouteChange(reason: other, previous: [.builtInSpeaker], current: [.builtInSpeaker]))
    }
}
