import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    // Pushed from You (0.55.0: the only way in), on You's own navigation stack.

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
    @Environment(FilePicker.self) var filePicker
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
        content
    }

    private var content: some View {
            Form {
                Section {
                    page("Appearance", systemImage: "textformat", tint: 0x55588F, summary: appearanceSummary) { appearancePage }
                    page("Voice", systemImage: "speaker.wave.2", tint: 0xC27762, summary: voiceSummary) { voicePage }
                    page("Atmosphere", systemImage: "water.waves", tint: 0xC6A04F, summary: atmosphereSummary) {
                        Form { AtmosphereSection() }.settingsPage("Atmosphere")
                    }
                    page("Daily goal", systemImage: "target", tint: 0x8C7B5A,
                         summary: settings.dailyGoalMinutes > 0 ? "\(settings.dailyGoalMinutes) minutes a day" : "Off") {
                        Form { DailyGoalSection() }.settingsPage("Daily goal")
                    }
                } header: { Text("Reading and listening") }

                Section {
                    page("Scanned books and Claude", systemImage: "doc.viewfinder", tint: 0x7F9474, summary: scannedSummary) { scannedPage }
                    page("Storage", systemImage: "internaldrive", tint: 0x8A8F98,
                         summary: AudioStorage.shared.removed.isEmpty ? "Audiobooks on this iPhone"
                            : "\(AudioStorage.shared.removed.count) not downloaded") {
                        StorageView()
                    }
                    page("Backup", systemImage: "arrow.triangle.2.circlepath", tint: 0x6F86A3, summary: backupSummary) {
                        Form { backupSection }.settingsPage("Backup").backupDialogs(self)
                            .navigationBarBackButtonHidden(backup.isRestoring)
                    }
                    Toggle(isOn: Binding(get: { settings.downloadsWiFiOnly }, set: { settings.downloadsWiFiOnly = $0 })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Download free books on Wi-Fi only")
                            Text("Off: cellular is used too. Audiobooks are often several hundred MB.")
                                .font(.footnote).foregroundStyle(Theme.secondary)
                        }
                    }
                    .frame(minHeight: 44)
                    // 0.67.0: set by "Always do this" on Where it goes; Ask each time clears it.
                    Picker("New books go", selection: Binding(get: { settings.newBookPlacement ?? "ask" },
                                                              set: { settings.newBookPlacement = $0 == "ask" ? nil : $0 })) {
                        Text("Ask each time").tag("ask")
                        ForEach(WantList.Placement.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }
                    .frame(minHeight: 44)
                } header: { Text("Books") }

                Section {
                    page("Lock Screen", systemImage: "lock", tint: 0x86607A, summary: lockSummary) {
                        Form { LockScreenSection() }.settingsPage("Lock Screen")
                    }
                    page("Privacy", systemImage: "hand.raised", tint: 0x3E4160, summary: "What leaves your iPhone, and when") { privacyPage }
                    page("Listening log", systemImage: "waveform.path.ecg", tint: 0x5A4632,
                         summary: "What happened to the sound, kept on this iPhone") {
                        ListeningLogView().settingsPage("Listening log")
                    }
                } header: { Text("This iPhone") }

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

            .onAppear { voices = VoiceList.forPicker(selected: settings.voiceIdentifier) }
            .interactiveDismissDisabled(backup.isRestoring)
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
        // Spoken audio plays even with the ring switch on silent, like the player; without this the sample
        // could be silent (or held by another app's audio session) and the button seemed to do nothing.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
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
        // Newer iOS puts the quality in the name already ("Ava (Premium)"); don't add it twice.
        if voice.name.contains("(") { return voice.name }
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
        .onChange(of: pickingFolder) { _, now in
            guard now else { return }
            pickingFolder = false
            filePicker.pickOne([.folder]) { result in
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


/// Atmosphere settings, kept apart so Settings type-checks quickly.
struct AtmosphereSection: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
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

    }
}

struct LockScreenSection: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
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


// MARK: Pages
extension SettingsView {
    /// A row that opens a page: icon, name, and a line saying what's set now.
    func page<Destination: View>(_ title: String, systemImage: String, tint: UInt32, summary: String,
                                 @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination().roomForMiniPlayer()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Paper.pigment(RGB(hex: tint)), in: RoundedRectangle(cornerRadius: Look.shared.paper ? 2 : 7))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.ink)
                    Text(summary).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(2)
                }
            }
            .frame(minHeight: 52)
        }
    }

    var appearanceSummary: String {
        let look = settings.matte ? (settings.matteGreyscale ? "Matte, black and white" : "Matte, in colour") : "Standard"
        return "\(look) · \(settings.appearance.label) · \(settings.readerTextSize.label) text"
    }

    var voiceSummary: String {
        let name = settings.voiceIdentifier.flatMap { id in voices.first { $0.identifier == id }.map(VoiceList.label) } ?? "Best available"
        return settings.readsCaptions ? "\(name) · captions read aloud" : name
    }

    var atmosphereSummary: String {
        let on = [settings.moodColours ? "Mood colours" : nil, settings.echoes ? "Echoes" : nil, settings.undertone ? "Undertone" : nil].compactMap { $0 }
        return on.isEmpty ? "Off" : on.joined(separator: " · ")
    }

    var scannedSummary: String {
        [settings.readOnPhoneFirst ? "Read on iPhone first" : "Claude converts new scans",
         settings.sendsToAnthropic ? "Claude allowed" : "Claude off",
         settings.model.label].joined(separator: " · ")
    }

    var backupSummary: String {
        guard let last = backup.lastBackup else { return "Not set up" }
        return "\(backup.weekly ? "Weekly" : "On demand") · last \(last.formatted(.relative(presentation: .named)))"
    }

    var lockSummary: String {
        let on = [settings.lockScreenSentence ? "Sentence" : nil, settings.lockScreenProgress ? "Converting progress" : nil].compactMap { $0 }
        return on.isEmpty ? "Off" : on.joined(separator: " · ")
    }

    var appearancePage: some View {
        @Bindable var settings = settings
        return Form {
            Section {
                Picker("Look", selection: $settings.matte) {
                    Text("Standard").tag(false)
                    Text("Matte").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44)
                if settings.matte {
                    Picker("Colour", selection: $settings.matteGreyscale) {
                        Text("Colour").tag(false)
                        Text("Black and white").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                }
                Picker("Light or dark", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44)
            } header: {
                Text("Look")
            } footer: {
                Text(settings.matte
                     ? "Matte is printed, not lit: grey-white paper, soft ink, muted colour and a fine grain, with no glow or glass. It can't stop the screen's glass reflecting; a matte screen protector does that."
                     : "Standard has the colour clouds and glass. Matte is a printed, paper look.")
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

        }
        .settingsPage("Appearance")
        .sheet(isPresented: $showReading) { ReadingControls() }
    }

    var voicePage: some View {
        @Bindable var settings = settings
        return Form {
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
                    Text("These voices run on your iPhone; nothing you listen to with them leaves it. A Cloud voice, under Google voices, sends the words it reads to Google. For the most natural on-iPhone sound, download a Premium or Enhanced voice in your iPhone's Settings: Accessibility, then Spoken Content (Read & Speak on newer iPhones), then Voices.")
                }
            Section {
                NavigationLink {
                    NaturalVoicesView().roomForMiniPlayer()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Voices on this iPhone").foregroundStyle(Theme.ink)
                        Text("Hear voices that sound like a person, side by side").font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    .frame(minHeight: 44)
                }
                NavigationLink {
                    GoogleVoicesView().roomForMiniPlayer()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google voices").foregroundStyle(Theme.ink)
                        Text("Cloud voice for listening, and for making audiobooks. The free month stops at 950,000 characters.")
                            .font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    .frame(minHeight: 44)
                }
            }
        }
        .settingsPage("Voice")
    }

    var scannedPage: some View {
        @Bindable var settings = settings
        return Form {
            Section {
                Label("Read on your iPhone first", systemImage: "iphone")
            } header: {
                Text("New scans")
            } footer: {
                Text("New scanned PDFs are read on your iPhone, free and private, so you can start straight away. Claude is offered on the book's page for old or hard-to-read pages. A PDF linked with an audiobook is read as the narrator gets there.")
            }
                Section {
                    Toggle("Allow Claude", isOn: Binding(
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
                         ? "Claude features send what each one needs, only when you use them. Turn this off to stop all of it; converting stops and nothing more is sent."
                         : "Off: nothing is sent to Claude. You'll be asked again the next time you use a Claude feature.")
                }
                Section {
                    if settings.hasAPIKey {
                        Label("Your Claude key is saved on this iPhone", systemImage: "checkmark.seal")
                        Button {
                            testKey()
                        } label: {
                            HStack {
                                Text("Check the key")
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
                                .accessibilityLabel(result == .works ? "Your Claude key works" : "The key didn't work. \(result.message)")
                        }
                        Button("Remove the key", role: .destructive) {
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
                    Text("Your own key, kept on this iPhone. You pay Claude's maker directly for what you use; Tolstoy adds nothing. Converting shows its price first; other Claude actions show theirs on the button, and talking with Claude costs a cent or two a message. Reading, listening and EPUB books never need it.")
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
                    Text("More careful is best for old type, columns and footnotes. Quicker and cheaper suits clear, modern pages.")
                }
            Section {
                Toggle("Suggest what's next when I finish a book", isOn: $settings.suggestOnFinish)
                    .frame(minHeight: 44)
            } footer: {
                Text("Off: tap What's next? on the finished book. On: Claude's picks are waiting there by themselves (a few cents each time, and only when Claude is allowed).")
            }
        }
        .settingsPage("Scanned books and Claude")
        .sheet(item: $settingUp, onDismiss: { settings.refreshKeyState() }) { ClaudeSetupView(start: $0) }
    }

    var privacyPage: some View {
        Form {
            Section {
                ForEach(PrivacyPoints.all, id: \.self) { point in
                    Text(point).font(.subheadline).foregroundStyle(Theme.ink)
                }
            } footer: {
                Text("There's no account, no tracking and no analytics.")
            }
        }
        .settingsPage("Privacy")
    }
}

/// The privacy statement, as short points.
enum PrivacyPoints {
    static let all = [
        "Nothing goes to Claude until you allow it. Claude is made by Anthropic. You can turn it off under Scanned books and Claude.",
        "New scans are read on your iPhone first, free. Pictures of pages go to Claude only when you ask it to read them.",
        "Talking with an author or Carl Jung, or guessing chapters, sends the book text and your messages to answer you.",
        "Sorting shelves sends titles and short openings. Story so far sends only the pages you've reached. Finding chapters with Claude, if you ask, sends the first words of each page.",
        "Your reader profile, only when you ask, sends time totals and your books' titles and shelves, never their text or your notes.",
        "Finding a free edition sends only the words in the search box to Project Gutenberg and LibriVox.",
        "Finding a cover, when you ask, sends only the book's title and author to Open Library and Apple Books.",
        "Google voices: when a Cloud voice reads or prepares ahead (including in the background while charging), or you make an audiobook or play a sample, that text goes to Google's Text-to-Speech with your own key. The audio is kept on your iPhone. Nothing else is sent to Google.",
        "Books on paper: barcodes, page numbers and passages are read from your photos on your iPhone, and photos aren't kept. A scanned or typed ISBN is sent to Open Library (or, if it doesn't know it, Google Books and then Apple Books) to fill in the book's details and cover.",
        "Talk about your notes, only when you send a message, sends your highlights and bookmarks, with your own words on them, to Claude. Sharing a note sends it only where you choose.",
        "Check editions compares your copies on your iPhone, and sends the ISBNs of your paper copies and their linked ebooks to Open Library to see if they're the same edition.",
        "Free books keep downloading in the background from Project Gutenberg and the Internet Archive. Finding a free recording for a book searches its title straight away.",
        "What to read next, when you ask, sends your reading summary, up to 30 titles from your imported Audible history, and your recent conversations and chapter guesses, both sides, with any book passages quoted in them.",
        "Talk about your library, when you send a message, sends each book's title, author, formats, shelf, place in your reading order and progress to Claude. Never book text, notes or conversations.",
        "Find a cheap copy, when you tap Search, sends the title, author and what you're looking for to Claude, which then searches the web for them.",
        "Natural voices download their voice model from Hugging Face once, when you tap Download, and then run on your iPhone.",
        "Following a narrator on the page, mood colours, Echoes and Undertone all work on your iPhone.",
        "Your books, text, highlights, listening and reading time stay on this iPhone (and in your iPhone's own backup if iCloud Backup is on). Backups go only to the folder you choose.",
    ]
}

extension View {
    /// A settings page: the paper or standard ground, inline title.
    func settingsPage(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}


/// The listening log (0.71.0): newest first, with Share and Clear. Kept on this iPhone; shared only by the reader.
struct ListeningLogView: View {
    @State private var log = ListeningLog.shared
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                if log.entries.isEmpty {
                    Text("Nothing yet. Plays, pauses, calls, directions, headphones and the car are noted here as they happen.")
                        .foregroundStyle(Theme.secondary)
                } else {
                    ForEach(Array(log.entries.reversed().enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.text).foregroundStyle(Theme.ink)
                            Text(entry.at, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                                .font(.caption).foregroundStyle(Theme.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } footer: {
                Text("The last \(ListeningLog.limit) events, kept only on this iPhone. Share sends it only where you choose, such as to look into a problem on a drive.")
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: log.text.isEmpty ? "Tolstoy listening log: empty" : log.text) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Clear", role: .destructive) { confirmClear = true }.disabled(log.entries.isEmpty)
            }
        }
        .confirmationDialog("Clear the listening log?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { log.clear() }
            Button("Cancel", role: .cancel) {}
        }
    }
}
