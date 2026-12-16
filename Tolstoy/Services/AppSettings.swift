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

    /// A Chirp 3 HD voice name when listening should use the Cloud voice. Nil uses the iPhone's voice.
    var cloudVoiceName: String? {
        didSet {
            if let cloudVoiceName {
                defaults.set(cloudVoiceName, forKey: Keys.cloudVoice)
            } else {
                defaults.removeObject(forKey: Keys.cloudVoice)
            }
        }
    }

    var cloudVoice: GoogleVoice.Voice? {
        guard let cloudVoiceName else { return nil }
        return GoogleVoice.voices.first { $0.name == cloudVoiceName }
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

    /// After a pause of two minutes or more, start the paragraph again rather than mid-sentence.
    var smartRewind: Bool {
        didSet { defaults.set(smartRewind, forKey: Keys.smartRewind) }
    }

    /// Shaking the phone adds ten minutes to the sleep timer.
    var shakeToExtend: Bool {
        didSet { defaults.set(shakeToExtend, forKey: Keys.shake) }
    }

    /// The voice gets quieter in the sleep timer's last half minute.
    var fadeOut: Bool {
        didSet { defaults.set(fadeOut, forKey: Keys.fade) }
    }

    /// Drift: a very quiet chime two minutes before the sleep timer ends; no answer marks where you drifted off.
    var driftCheck: Bool {
        didSet { defaults.set(driftCheck, forKey: Keys.drift) }
    }

    /// Where new books go in the reading order without asking (0.67.0): "next", "middle" or "last"; nil asks each time.
    /// Set by "Always do this" on the placement sheet; cleared in Settings.
    var newBookPlacement: String? {
        didSet { defaults.set(newBookPlacement, forKey: "newBookPlacement") }
    }

    /// The folder scan the reader answered Not now to (0.68.0); asked again only when the folder holds something new.
    var folderScanDismissed: String? {
        didSet { defaults.set(folderScanDismissed, forKey: "folderScanDismissed") }
    }

    /// Atmosphere: the player's colour follows the mood of the passage (worked out on the phone).
    var moodColours: Bool {
        didSet { defaults.set(moodColours, forKey: "moodColours") }
    }

    /// Atmosphere: also say the mood in words (Warm, Tense).
    var moodWords: Bool {
        didSet { defaults.set(moodWords, forKey: "moodWords") }
    }

    /// Undertone: a barely audible room tone under the voice that follows the mood.
    var undertone: Bool {
        didSet { defaults.set(undertone, forKey: "undertone") }
    }

    /// Bedside: the sentence being read on the Lock Screen and in StandBy.
    var lockScreenSentence: Bool {
        didSet { defaults.set(lockScreenSentence, forKey: "lockScreenSentence") }
    }

    /// Converting progress on the Lock Screen, and a notification when a book is ready.
    var lockScreenProgress: Bool {
        didSet { defaults.set(lockScreenProgress, forKey: "lockScreenProgress") }
    }

    /// Ask Claude what to read next by itself whenever a book is finished (off until the reader turns it on).
    var suggestOnFinish: Bool {
        didSet { defaults.set(suggestOnFinish, forKey: "suggestOnFinish") }
    }

    /// Free books download over Wi-Fi only (off by default: cellular is fine). From 0.48.0.
    var downloadsWiFiOnly: Bool {
        didSet { defaults.set(downloadsWiFiOnly, forKey: "downloadsWiFiOnly") }
    }

    /// Finished audiobooks that can be downloaded again lose their sound files a day later (0.56.0; off by default).
    var removeFinishedAudio: Bool {
        didSet { defaults.set(removeFinishedAudio, forKey: "removeFinishedAudio") }
    }

    /// New scanned PDFs are read on the iPhone first (free); Claude is the upgrade.
    var readOnPhoneFirst: Bool {
        didSet { defaults.set(readOnPhoneFirst, forKey: "readOnPhoneFirst") }
    }

    /// Matte: the printed, paper look (Look.shared follows it so every colour token does).
    var matte: Bool {
        didSet { defaults.set(matte, forKey: "matte"); Look.shared.paper = matte }
    }

    /// Matte in black and white only.
    var matteGreyscale: Bool {
        didSet { defaults.set(matteGreyscale, forKey: "matteGreyscale"); Look.shared.greyscale = matteGreyscale }
    }

    /// Light, dark, or following the iPhone, for the whole app.
    var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: "appearance") }
    }


    /// Echoes: show when a passage resembles a highlight or saved moment in another of your books (on the phone).
    var echoes: Bool {
        didSet { defaults.set(echoes, forKey: "echoes") }
    }

    /// Undertone's own volume, 0 to 1 (it always sits far below the voice).
    var undertoneVolume: Double {
        didSet { defaults.set(undertoneVolume, forKey: "undertoneVolume") }
    }

    /// Open Night Glass on its own when a sleep timer starts.
    var nightGlassWithTimer: Bool {
        didSet { defaults.set(nightGlassWithTimer, forKey: Keys.nightGlass) }
    }

    /// Optional minutes a day. Zero means off, which is the default. There are no streaks.
    var dailyGoalMinutes: Int {
        didSet { defaults.set(dailyGoalMinutes, forKey: Keys.goal) }
    }

    /// Speed as people say it (1.20×), mapped onto AVSpeechUtterance's rate. 1× is Apple's default rate.
    var speedMultiplier: Double {
        get { Self.multiplier(forRate: speechRate) }
        set { speechRate = Self.rate(forMultiplier: newValue) }
    }

    nonisolated static let speedRange: ClosedRange<Double> = 0.5...2.5
    nonisolated static let speedStep = 0.05

    nonisolated static func rate(forMultiplier m: Double) -> Float {
        let clamped = min(max(m, speedRange.lowerBound), speedRange.upperBound)
        let rate = 0.5 + (clamped - 1) * 0.2
        return Float(min(max(rate, Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate)))
    }

    nonisolated static func multiplier(forRate rate: Float) -> Double {
        let m = 1 + (Double(rate) - 0.5) / 0.2
        let stepped = (m / speedStep).rounded() * speedStep
        return min(max(stepped, speedRange.lowerBound), speedRange.upperBound)
    }

    nonisolated static func speedLabel(_ m: Double) -> String { String(format: "%.2f×", m) }

    var hasAPIKey: Bool

    /// The reader agreed to send material to Anthropic (asked once, before the first request; withdrawn in Settings).
    /// Nothing goes to Anthropic without it.
    var sendsToAnthropic: Bool {
        didSet { defaults.set(sendsToAnthropic, forKey: Keys.consent) }
    }

    /// Claude can be asked: a key is saved and the reader agreed to send to Anthropic.
    var canUseClaude: Bool { hasAPIKey && sendsToAnthropic }

    /// One-time tips already shown, by name.
    private(set) var tipsShown: Set<String>

    func hasShownTip(_ tip: String) -> Bool { tipsShown.contains(tip) }

    func markTipShown(_ tip: String) {
        guard tipsShown.insert(tip).inserted else { return }
        defaults.set(Array(tipsShown).sorted(), forKey: Keys.tips)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        model = TranscriptionModel(rawValue: defaults.string(forKey: Keys.model) ?? "") ?? .accurate
        // 0.52.0: with Max's monthly API credit, the more accurate model is the default; switched once, then the
        // reader's own choice in Settings stands.
        if !defaults.bool(forKey: "accurateDefault052") {
            defaults.set(true, forKey: "accurateDefault052")
            model = .accurate
            defaults.set(TranscriptionModel.accurate.rawValue, forKey: Keys.model)
        }
        let storedRate = defaults.object(forKey: Keys.rate) as? Float
        speechRate = storedRate ?? AVSpeechUtteranceDefaultSpeechRate
        voiceIdentifier = defaults.string(forKey: Keys.voice)
        cloudVoiceName = defaults.string(forKey: Keys.cloudVoice)
        readerTextSize = ReaderTextSize(rawValue: defaults.string(forKey: Keys.textSize) ?? "") ?? .standard
        readerLeading = ReaderLeading(rawValue: defaults.string(forKey: Keys.leading) ?? "") ?? .comfortable
        if let storedTheme = defaults.string(forKey: Keys.theme) {
            readerTheme = ReaderTheme(rawValue: storedTheme)
        } else {
            readerTheme = nil
        }
        readsCaptions = defaults.object(forKey: Keys.captions) as? Bool ?? true
        smartRewind = defaults.object(forKey: Keys.smartRewind) as? Bool ?? true
        shakeToExtend = defaults.object(forKey: Keys.shake) as? Bool ?? true
        fadeOut = defaults.object(forKey: Keys.fade) as? Bool ?? true
        driftCheck = defaults.object(forKey: Keys.drift) as? Bool ?? false
        moodColours = defaults.object(forKey: "moodColours") as? Bool ?? false
        newBookPlacement = defaults.string(forKey: "newBookPlacement")
        folderScanDismissed = defaults.string(forKey: "folderScanDismissed")
        moodWords = defaults.object(forKey: "moodWords") as? Bool ?? false
        undertone = defaults.object(forKey: "undertone") as? Bool ?? false
        lockScreenSentence = defaults.object(forKey: "lockScreenSentence") as? Bool ?? false
        lockScreenProgress = defaults.object(forKey: "lockScreenProgress") as? Bool ?? false
        undertoneVolume = defaults.object(forKey: "undertoneVolume") as? Double ?? 0.4
        echoes = defaults.object(forKey: "echoes") as? Bool ?? true
        matte = defaults.bool(forKey: "matte")
        matteGreyscale = defaults.bool(forKey: "matteGreyscale")
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .auto
        Look.shared.paper = defaults.bool(forKey: "matte")
        Look.shared.greyscale = defaults.bool(forKey: "matteGreyscale")
        // 0.66.1 (design audit 6.3): always; Claude is offered on the book's page for hard pages.
        readOnPhoneFirst = true
        downloadsWiFiOnly = defaults.bool(forKey: "downloadsWiFiOnly")
        removeFinishedAudio = defaults.bool(forKey: "removeFinishedAudio")
        suggestOnFinish = defaults.bool(forKey: "suggestOnFinish")
        nightGlassWithTimer = defaults.object(forKey: Keys.nightGlass) as? Bool ?? false
        dailyGoalMinutes = defaults.integer(forKey: Keys.goal)
        hasAPIKey = Keychain.readAPIKey() != nil
        sendsToAnthropic = defaults.bool(forKey: Keys.consent)
        tipsShown = Set(defaults.stringArray(forKey: Keys.tips) ?? [])
    }

    func resolvedTheme(for scheme: ColorScheme) -> ReaderTheme {
        ReaderTheme.resolved(stored: readerTheme, dark: scheme == .dark)
    }

    func refreshKeyState() {
        hasAPIKey = Keychain.readAPIKey() != nil
        sendsToAnthropic = defaults.bool(forKey: Keys.consent)
        tipsShown = Set(defaults.stringArray(forKey: Keys.tips) ?? [])
    }

    private enum Keys {
        static let drift = "driftCheck"
        static let nightGlass = "nightGlassWithTimer"
        static let model = "transcriptionModel"
        static let rate = "speechRate"
        static let voice = "voiceIdentifier"
        static let cloudVoice = "cloudVoiceName"
        static let textSize = "readerTextSize"
        static let leading = "readerLeading"
        static let theme = "readerTheme"
        static let captions = "readsCaptions"
        static let smartRewind = "smartRewind"
        static let shake = "shakeToExtend"
        static let fade = "sleepFadeOut"
        static let goal = "dailyGoalMinutes"
        static let consent = "sendsToAnthropic"
        static let tips = "tipsShown"
    }
}
