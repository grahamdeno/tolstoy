import AVFoundation
import Foundation
import Observation

/// User choices kept in UserDefaults. The API key lives in the Keychain, never here.
@MainActor
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var model: TranscriptionModel {
        didSet { defaults.set(model.rawValue, forKey: Keys.model) }
    }

    /// AVSpeechUtterance rate, 0...1. Apple's default is 0.5.
    var speechRate: Float {
        didSet { defaults.set(speechRate, forKey: Keys.rate) }
    }

    var voiceIdentifier: String? {
        didSet { defaults.set(voiceIdentifier, forKey: Keys.voice) }
    }

    var hasAPIKey: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        model = TranscriptionModel(rawValue: defaults.string(forKey: Keys.model) ?? "") ?? .accurate
        let storedRate = defaults.object(forKey: Keys.rate) as? Float
        speechRate = storedRate ?? AVSpeechUtteranceDefaultSpeechRate
        voiceIdentifier = defaults.string(forKey: Keys.voice)
        hasAPIKey = Keychain.readAPIKey() != nil
    }

    func refreshKeyState() {
        hasAPIKey = Keychain.readAPIKey() != nil
    }

    private enum Keys {
        static let model = "transcriptionModel"
        static let rate = "speechRate"
        static let voice = "voiceIdentifier"
    }
}
