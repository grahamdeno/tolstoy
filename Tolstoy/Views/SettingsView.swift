import AVFoundation
import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var personalVoiceStatus = AVSpeechSynthesizer.personalVoiceAuthorizationStatus
    @State private var previewSynth = AVSpeechSynthesizer()
    @State private var showReading = false
    @State private var keyCheck: KeyCheckState = .idle
    @State private var settingUp: ClaudeSetupStep?
    @Environment(ConversionQueue.self) private var conversion

    enum KeyCheckState: Equatable {
        case idle
        case checking
        case done(ClaudeTranscriber.KeyCheckResult)
    }

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            Form {
                Section {
                    if settings.hasAPIKey {
                        Label("API key saved on this iPhone", systemImage: "checkmark.seal")
                        Button {
                            testKey()
                        } label: {
                            HStack {
                                Text("Test key")
                                if keyCheck == .checking {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                            .frame(minHeight: 44)
                        }
                        .disabled(keyCheck == .checking)
                        if case .done(let result) = keyCheck {
                            Label(result.message,
                                  systemImage: result == .works ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(result == .works ? Theme.ink : Theme.warning)
                                .accessibilityLabel(result == .works ? "Key works" : "Key test failed. \(result.message)")
                        }
                        Button("Remove key", role: .destructive) {
                            Keychain.deleteAPIKey()
                            keyCheck = .idle
                            settings.refreshKeyState()
                        }
                    } else {
                        Button("Add your Claude key") { settingUp = .key }
                            .frame(minHeight: 44)
                    }
                } header: {
                    Text("Claude key")
                } footer: {
                    Text("Your own key, kept in this iPhone's Keychain. You pay Anthropic directly for what you use; Tolstoy adds nothing. Reading, listening and EPUB books never need it.")
                }

                Section {
                    Toggle("Send to Anthropic", isOn: Binding(
                        get: { settings.sendsToAnthropic },
                        set: { allow in
                            if allow {
                                settingUp = .permission
                            } else {
                                settings.sendsToAnthropic = false
                                conversion.stop()
                            }
                        }
                    ))
                    .frame(minHeight: 44)
                } header: {
                    Text("Permission")
                } footer: {
                    Text(settings.sendsToAnthropic
                         ? "Claude features send what each needs to Anthropic, only when you use them. Turn this off to stop all of it; converting stops and nothing more is sent."
                         : "Off: nothing is sent to Anthropic. You'll be asked again the next time you use a Claude feature.")
                }

                Section {
                    Picker("Model", selection: $settings.model) {
                        ForEach(TranscriptionModel.allCases) { model in
                            Text(model.label).tag(model)
                        }
                    }
                } header: {
                    Text("Converting pages")
                } footer: {
                    Text("Sonnet handles old type, columns and footnotes best. Haiku costs less and suits clean, modern scans.")
                }

                Section {
                    Picker("Voice", selection: $settings.voiceIdentifier) {
                        Text("System default").tag(String?.none)
                        ForEach(voices, id: \.identifier) { voice in
                            Text(VoiceList.label(for: voice)).tag(Optional(voice.identifier))
                        }
                    }
                    Button("Hear a sample") { previewVoice() }
                    Toggle("Read picture captions aloud", isOn: $settings.readsCaptions)

                    if personalVoiceStatus == .notDetermined {
                        Button("Use my Personal Voice") {
                            AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
                                Task { @MainActor in
                                    personalVoiceStatus = status
                                    voices = VoiceList.available()
                                }
                            }
                        }
                    }
                } header: {
                    Text("Listening")
                } footer: {
                    Text("Voices run on your iPhone; nothing you listen to leaves it. For the most natural sound, download a Premium or Enhanced voice in your iPhone's Settings: Accessibility, then Spoken Content (Read & Speak on newer iPhones), then Voices.")
                }

                Section {
                    Button {
                        showReading = true
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Reading")
                                    .foregroundStyle(Theme.ink)
                                Text(readingSummary)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondary)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                } footer: {
                    Text("Text size follows your iPhone's text size as well. These choices adjust it further.")
                }

                Section {
                    Text("Page images go to Anthropic only to be turned into text. When you talk with an author or Carl Jung, or do a shadow study, the book text and your messages go to Anthropic to answer you. Sorting shelves, when you add books or tap Sort onto shelves, sends titles and short openings. Nothing is sent until you allow it, and you can turn it off above. Story so far sends only the pages you have reached. Finding chapters with Claude, if you ask, sends the first words of each page. Your books, their text, your highlights, the widget (which shows the title and chapter on your Lock Screen if you add it), your listening and your reading time stay on this iPhone, and in your iPhone's own backup if iCloud Backup is on. There's no account, no tracking and no analytics.")
                        .font(.footnote)
                } header: {
                    Text("Privacy")
                }

                Section {
                    LabeledContent("Version", value: versionText)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.ground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showReading) { ReadingControls() }
            .sheet(item: $settingUp, onDismiss: { settings.refreshKeyState() }) { ClaudeSetupView(start: $0) }
            .onAppear { voices = VoiceList.available() }
        }
    }

    private var readingSummary: String {
        let theme = settings.readerTheme?.label ?? "Match appearance"
        return "\(settings.readerTextSize.label), \(settings.readerLeading.label), \(theme)"
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        if version.isEmpty { return build }
        if build.isEmpty { return version }
        return "\(version) (\(build))"
    }

    private func testKey() {
        // Testing sends the key to Anthropic, so it needs permission like everything else.
        guard settings.sendsToAnthropic else {
            settingUp = .permission
            return
        }
        guard let key = Keychain.readAPIKey() else {
            keyCheck = .done(.failed(ClaudeTranscriber.keyCheckReason(for: .missingKey)))
            return
        }
        keyCheck = .checking
        Task { @MainActor in
            let result = await ClaudeTranscriber.checkKey(key)
            keyCheck = .done(result)
            let spoken = result == .works ? "Key works" : "Key test failed. \(result.message)"
            AccessibilityNotification.Announcement(spoken).post()
        }
    }

    private func previewVoice() {
        previewSynth.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: "This is how your books will sound.")
        utterance.rate = settings.speechRate
        if let id = settings.voiceIdentifier {
            utterance.voice = AVSpeechSynthesisVoice(identifier: id)
        }
        previewSynth.speak(utterance)
    }
}

enum VoiceList {
    /// Voices for the phone's language, best quality first, Personal Voice at the top.
    static func available(language: String = AVSpeechSynthesisVoice.currentLanguageCode()) -> [AVSpeechSynthesisVoice] {
        let prefix = String(language.prefix(2))
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(prefix) }
            .sorted { a, b in
                let ap = a.voiceTraits.contains(.isPersonalVoice), bp = b.voiceTraits.contains(.isPersonalVoice)
                if ap != bp { return ap }
                if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
                return a.name < b.name
            }
    }

    static func label(for voice: AVSpeechSynthesisVoice) -> String {
        if voice.voiceTraits.contains(.isPersonalVoice) { return "\(voice.name) (Personal Voice)" }
        switch voice.quality {
        case .premium: return "\(voice.name) (Premium)"
        case .enhanced: return "\(voice.name) (Enhanced)"
        default: return voice.name
        }
    }
}
