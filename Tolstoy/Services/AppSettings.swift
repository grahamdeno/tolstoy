import AVFoundation
import Foundation
import Observation
import SwiftUI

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

    var readerTextSize: ReaderTextSize {
        didSet { defaults.set(readerTextSize.rawValue, forKey: Keys.textSize) }
    }

    var readerLeading: ReaderLeading {
        didSet { defaults.set(readerLeading.rawValue, forKey: Keys.leading) }
    }

    /// Nil follows the system appearance: Paper in light, Ink in dark.
    var readerTheme: ReaderTheme? {
        didSet {
            if let readerTheme {
                defaults.set(readerTheme.rawValue, forKey: Keys.theme)
            } else {
                defaults.removeObject(forKey: Keys.theme)
            }
        }
    }

    /// When listening, read each picture's caption aloud ("Figure. ...") or skip pictures.
    var readsCaptions: Bool {
        didSet { defaults.set(readsCaptions, forKey: Keys.captions) }
    }

    var hasAPIKey: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        model = TranscriptionModel(rawValue: defaults.string(forKey: Keys.model) ?? "") ?? .accurate
        let storedRate = defaults.object(forKey: Keys.rate) as? Float
        speechRate = storedRate ?? AVSpeechUtteranceDefaultSpeechRate
        voiceIdentifier = defaults.string(forKey: Keys.voice)
        readerTextSize = ReaderTextSize(rawValue: defaults.string(forKey: Keys.textSize) ?? "") ?? .standard
        readerLeading = ReaderLeading(rawValue: defaults.string(forKey: Keys.leading) ?? "") ?? .comfortable
        if let storedTheme = defaults.string(forKey: Keys.theme) {
            readerTheme = ReaderTheme(rawValue: storedTheme)
        } else {
            readerTheme = nil
        }
        readsCaptions = defaults.object(forKey: Keys.captions) as? Bool ?? true
        hasAPIKey = Keychain.readAPIKey() != nil
    }

    func resolvedTheme(for scheme: ColorScheme) -> ReaderTheme {
        ReaderTheme.resolved(stored: readerTheme, dark: scheme == .dark)
    }

    func refreshKeyState() {
        hasAPIKey = Keychain.readAPIKey() != nil
    }

    private enum Keys {
        static let model = "transcriptionModel"
        static let rate = "speechRate"
        static let voice = "voiceIdentifier"
        static let textSize = "readerTextSize"
        static let leading = "readerLeading"
        static let theme = "readerTheme"
        static let captions = "readsCaptions"
    }
}
