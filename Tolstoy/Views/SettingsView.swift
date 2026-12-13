import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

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
    @Environment(BackupRunner.self) private var backup
    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @State private var pickingFolder = false
    @State private var pickPurpose: FolderPick = .backup
    @State private var foundBackup: FoundBackup?

    /// One folder picker, for either choosing where backups go or restoring from one.
    enum FolderPick { case backup, restore }

    /// The chosen backup folder already holds a backup: restore from it, or replace it.
    struct FoundBackup: Identifiable {
        let id = UUID()
        let folder: URL
        let marker: Backup.Marker?
    }
    @State private var restoreCandidate: RestoreCandidate?
    @State private var restoreMessage: String?

    struct RestoreCandidate: Identifiable {
        let id = UUID()
        let folder: URL
        let marker: Backup.Marker
        /// Restoring from the folder just picked for backups makes it the backup folder afterwards.
        var adoptAfterwards = false
    }

    enum KeyCheckState: Equatable {
        case idle
        case checking
        case done(ClaudeTranscriber.KeyCheckResult)
    }

    private var backupFooter: String {
        var text = "Tolstoy keeps a copy of your books, notes, conversations, shelves and places in a \"Tolstoy Backup\" folder where you choose, such as iCloud Drive. Only changed files are copied each time. Your Claude key isn't included."
        if let last = backup.lastBackup {
            text = "Last backup: \(last.formatted(date: .abbreviated, time: .shortened))\(backup.folderName.map { ", in \($0)" } ?? ""). " + text
        }
        return text
    }

    private func pick(_ purpose: FolderPick) {
        pickPurpose = purpose
        pickingFolder = true
    }

    private func restore(_ candidate: RestoreCandidate) {
        player.stop()
        conversion.stop()
        Task {
            if let error = await backup.restore(from: candidate.folder, library: library) {
                restoreMessage = "The restore didn't finish: \(error) Your library wasn't changed."
            } else {
                if candidate.adoptAfterwards { backup.adopt(folder: candidate.folder) }
                settings.refreshKeyState()
                restoreMessage = "Your library is restored."
            }
        }
    }

    private var backupSection: some View {
        Section {
            if backup.hasFolder {
                Button(backup.isWorking && !backup.isRestoring ? "Backing up…" : "Back up now") { backup.backUpNow(library: library) }
                    .disabled(backup.isWorking)
                    .frame(minHeight: 44)
                Toggle("Back up every week", isOn: Binding(get: { backup.weekly }, set: { backup.weekly = $0 }))
                    .frame(minHeight: 44)
                Button("Choose a different folder") { pick(.backup) }
                    .frame(minHeight: 44)
            } else {
                Button("Choose a backup folder") { pick(.backup) }
                    .frame(minHeight: 44)
            }
            Button("Restore from a backup") { pick(.restore) }
                .frame(minHeight: 44)
                .disabled(backup.isWorking)
            if let error = backup.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Backup")
        } footer: {
            Text(backupFooter)
        }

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
                        Text("Best available").tag(String?.none)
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
                                    voices = VoiceList.forPicker(selected: settings.voiceIdentifier)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Listening")
                } footer: {
                    Text("Voices run on your iPhone; nothing you listen to leaves it. For the most natural sound, download a Premium or Enhanced voice in your iPhone's Settings: Accessibility, then Spoken Content (Read & Speak on newer iPhones), then Voices.")
                }

                AtmosphereSettings()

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

                backupSection
                Section {
                    Text("Page images go to Anthropic only to be turned into text. When you talk with an author or Carl Jung, or do a shadow study, the book text and your messages go to Anthropic to answer you. Sorting shelves, when you add books or tap Sort onto shelves, sends titles and short openings. Nothing is sent until you allow it, and you can turn it off above. Story so far sends only the pages you have reached. Finding chapters with Claude, if you ask, sends the first words of each page. Your books, their text, your highlights, the widget (which shows the title and chapter on your Lock Screen if you add it), your listening and your reading time stay on this iPhone (and in your iPhone's own backup if iCloud Backup is on). Writing your reader profile, only when you ask, sends time totals and the titles and shelves of your books, never their text or your notes. Backups go only to the folder you choose. There's no account, no tracking and no analytics.")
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
                        .disabled(backup.isRestoring)
                }
            }
            .sheet(isPresented: $showReading) { ReadingControls() }
            .sheet(item: $settingUp, onDismiss: { settings.refreshKeyState() }) { ClaudeSetupView(start: $0) }
            .backupDialogs(self)
            .onAppear { voices = VoiceList.forPicker(selected: settings.voiceIdentifier) }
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
    /// Only voices worth listening to a book in: Premium and Enhanced voices and your Personal Voice, best first.
    /// The basic compact voices, the older Eloquence voices (Eddy, Flo, Grandma and the rest) and the novelty voices
    /// (Albert, Bells, Whisper, Zarvox and the rest) are left out. If none of the good ones is downloaded yet, the
    /// three best of what's there are shown, with a note on downloading better ones.
    static func available(language: String = AVSpeechSynthesisVoice.currentLanguageCode()) -> [AVSpeechSynthesisVoice] {
        let prefix = String(language.prefix(2))
        let all = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(prefix) && !isNoveltyOrEloquence($0.identifier) }
            .sorted { a, b in
                let ap = a.voiceTraits.contains(.isPersonalVoice), bp = b.voiceTraits.contains(.isPersonalVoice)
                if ap != bp { return ap }
                // The phone's own region first (British English for a UK phone), then quality.
                let ar = a.language == language, br = b.language == language
                if ar != br { return ar }
                if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
                return a.name < b.name
            }
        let good = all.filter { isGood($0) }
        guard good.isEmpty else { return good }
        // None downloaded: the phone's own system voice first, then the next best.
        var fallback = Array(all.prefix(3))
        if let system = AVSpeechSynthesisVoice(language: language), !isNoveltyOrEloquence(system.identifier) {
            fallback.removeAll { $0.identifier == system.identifier }
            fallback.insert(system, at: 0)
            fallback = Array(fallback.prefix(3))
        }
        return fallback
    }

    static func isGood(_ voice: AVSpeechSynthesisVoice) -> Bool {
        voice.voiceTraits.contains(.isPersonalVoice) || voice.quality == .premium || voice.quality == .enhanced
    }

    /// Apple's novelty voices live under com.apple.speech.synthesis.voice.*, and the Eloquence ones under *.eloquence.*.
    static func isNoveltyOrEloquence(_ identifier: String) -> Bool {
        identifier.contains("speech.synthesis.voice.") || identifier.contains(".eloquence.")
    }

    /// The voice to use when none is chosen: the best good one there is. Worked out once and kept; refreshed when the
    /// app comes to the front or voices are downloaded or removed.
    @MainActor static func preferred() -> AVSpeechSynthesisVoice? {
        if let cachedPreferred { return cachedPreferred }
        cachedPreferred = available().first
        return cachedPreferred
    }

    @MainActor private static var cachedPreferred: AVSpeechSynthesisVoice?
    @MainActor static func refresh() { cachedPreferred = nil }

    /// A saved choice of a novelty or Eloquence voice is cleared, so it reads "Best available". A saved basic voice is
    /// kept and still shown, since the reader chose it.
    @MainActor static func tidy(_ settings: AppSettings) {
        if let id = settings.voiceIdentifier, isNoveltyOrEloquence(id) { settings.voiceIdentifier = nil }
    }

    /// The list for a picker: the good voices, plus the reader's current choice if it isn't one of them.
    static func forPicker(selected: String?) -> [AVSpeechSynthesisVoice] {
        var list = available()
        if let id = selected, !list.contains(where: { $0.identifier == id }), let voice = AVSpeechSynthesisVoice(identifier: id) {
            list.append(voice)
        }
        return list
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

extension View {
    /// The backup folder picker, its alerts and the restore overlay, kept apart so Settings type-checks quickly.
    @MainActor
    func backupDialogs(_ settingsView: SettingsView) -> some View {
        settingsView.attachBackupDialogs(to: self)
    }
}

extension SettingsView {
    @MainActor
    func attachBackupDialogs<Content: View>(to content: Content) -> some View {
        content
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let folder) = result else { return }
            switch pickPurpose {
            case .backup:
                if case .backup(let marker) = backup.choose(folder: folder, library: library) {
                    foundBackup = FoundBackup(folder: folder, marker: marker)
                }
            case .restore:
                let scoped = folder.startAccessingSecurityScopedResource()
                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                if let found = Backup.marker(in: folder) {
                    restoreCandidate = RestoreCandidate(folder: folder, marker: found.marker)
                } else {
                    restoreMessage = Backup.BackupError.notABackup.localizedDescription
                }
            }
        }
        .alert(
            "This folder already has a backup",
            isPresented: Binding(get: { foundBackup != nil }, set: { if !$0 { foundBackup = nil } }),
            presenting: foundBackup
        ) { found in
            if let marker = found.marker {
                Button("Restore from it") {
                    restoreCandidate = RestoreCandidate(folder: found.folder, marker: marker, adoptAfterwards: true)
                }
            }
            if !library.books.isEmpty && !backup.isWorking {
                Button("Replace it with this library", role: .destructive) {
                    if backup.adopt(folder: found.folder) { backup.backUpNow(library: library) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { found in
            if let marker = found.marker {
                Text("It's from \(marker.date.formatted(date: .abbreviated, time: .shortened)) and has \(Plural.count(marker.books, "title", "titles")). Nothing has been changed, and this folder isn't used for backups until you choose.")
            } else {
                Text("It holds backed-up books, but its details aren't available yet. If it's in iCloud Drive, open it in Files to download it first. Nothing has been changed.")
            }
        }
        .overlay {
            if backup.isRestoring {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text("Restoring your library…").foregroundStyle(Theme.ink)
                    }
                    .padding(24)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .interactiveDismissDisabled(backup.isRestoring)
        .alert(
            "Replace your library with this backup?",
            isPresented: Binding(get: { restoreCandidate != nil }, set: { if !$0 { restoreCandidate = nil } }),
            presenting: restoreCandidate
        ) { candidate in
            Button("Restore") { restore(candidate) }
            Button("Cancel", role: .cancel) {}
        } message: { candidate in
            Text("The backup from \(candidate.marker.date.formatted(date: .abbreviated, time: .shortened)) has \(Plural.count(candidate.marker.books, "title", "titles")). Your current library is set aside on this iPhone, not deleted. Your Claude key isn't in backups, so you may need to paste it again.")
        }
        .alert("Restore", isPresented: Binding(get: { restoreMessage != nil }, set: { if !$0 { restoreMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(restoreMessage ?? "")
        }
    }
}


/// Atmosphere and Lock Screen settings, kept apart so Settings type-checks quickly.
struct AtmosphereSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("Read new scans on iPhone first", isOn: $settings.readOnPhoneFirst)
        } header: {
            Text("Scanned books")
        } footer: {
            Text("New scanned PDFs are read on your iPhone, free and private, so you can start straight away. Claude is offered on the book's page for old or hard-to-read pages. A PDF paired with an audiobook is read as the narrator gets there.")
        }

        Section {
            Toggle("Open on Lens", isOn: $settings.lensHome)
        } header: {
            Text("Home")
        } footer: {
            Text("Off: Tolstoy opens on your library, with Lens one tap away in the toolbar. On: it opens on Lens instead.")
        }

        Section {
            Toggle("Mood colours", isOn: $settings.moodColours)
            if settings.moodColours {
                Toggle("Say the mood in words", isOn: $settings.moodWords)
            }
            Toggle("Echoes from your other books", isOn: $settings.echoes)
            Toggle("Undertone", isOn: $settings.undertone)
            if settings.undertone {
                Slider(value: $settings.undertoneVolume, in: 0...1) { Text("Undertone volume") }
                    .accessibilityLabel("Undertone volume")
            }
        } header: {
            Text("Atmosphere")
        } footer: {
            Text("Mood colours tint the player and the scrubber by how each passage feels, worked out on your iPhone. It's a guess and can be wrong, so it stays off unless you want it. Undertone is a barely audible room tone under the voice that follows the mood; it's off with Mono Audio and audiobooks.")
        }

        Section {
            Toggle("Sentence on the Lock Screen", isOn: $settings.lockScreenSentence)
            Toggle("Converting progress and Ready", isOn: $settings.lockScreenProgress)
        } header: {
            Text("Lock Screen")
        } footer: {
            Text("Anyone who sees your Lock Screen can read these, so they're off until you turn them on. Late at night the sentence dims to red. It also shows in StandBy.")
        }
    }
}
