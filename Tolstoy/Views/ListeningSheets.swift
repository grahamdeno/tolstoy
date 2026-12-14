import AVFoundation
import SwiftUI

/// Sleep timer and speed, with the small listening comforts: shake to extend, fade out, rewind after a long pause.
struct ListeningSheet: View {
    enum Focus { case timer, speed }
    /// The player opens Speed and Timer as separate sheets; each shows only its own section.
    var focus: Focus = .timer

    @Environment(SpeechPlayer.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    private let minuteChoices = [15, 30, 45, 60]

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            List {
                if focus == .timer {
                Section {
                    choiceRow("Off", selected: player.sleepTimer == .off) { player.setSleepTimer(.off) }
                    ForEach(minuteChoices, id: \.self) { m in
                        choiceRow("\(m) minutes", selected: player.sleepTimer == .minutes(m),
                                  detail: player.sleepTimer == .minutes(m) ? remaining : nil) {
                            player.setSleepTimer(.minutes(m))
                        }
                    }
                    choiceRow("End of this \(unitWord)", selected: player.sleepTimer == .endOfUnit,
                              detail: player.sleepTimer == .endOfUnit ? remaining.map { "in \($0)" } : nil) {
                        player.setSleepTimer(.endOfUnit)
                    }
                    Toggle("Shake to add 10 minutes", isOn: $settings.shakeToExtend)
                        .frame(minHeight: 44)
                        .onChange(of: settings.shakeToExtend) { _, _ in player.refreshShakeWatcher() }
                    Toggle("Fade the voice out", isOn: $settings.fadeOut)
                        .frame(minHeight: 44)
                    Toggle("Quiet check before it ends", isOn: $settings.driftCheck)
                        .frame(minHeight: 44)
                    Toggle("Open Night Glass with the timer", isOn: $settings.nightGlassWithTimer)
                        .frame(minHeight: 44)
                } header: {
                    Text("Sleep timer")
                } footer: {
                    Text("The timer counts only while the book is playing. Shaking works while listening, even with the screen locked. The quiet check plays a soft chime two minutes before the end: touch Night Glass, press play or pause, or shake (when shaking is on, the only way with the screen locked) to keep listening. Let it go and Tolstoy marks where you drifted off.")
                }
                }
                if focus == .speed {

                Section {
                    VStack(spacing: 4) {
                        Text(AppSettings.speedLabel(settings.speedMultiplier))
                            .font(.largeTitle.weight(.bold).monospacedDigit())
                            .foregroundStyle(Theme.ink)
                        Text(bookLeftLine)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                    .accessibilityElement(children: .combine)
                    // Drag for any speed in steps of 0.05; the small buttons nudge one step.
                    HStack(spacing: 8) {
                        Button {
                            settings.speedMultiplier = max(AppSettings.speedRange.lowerBound,
                                                           settings.speedMultiplier - AppSettings.speedStep)
                        } label: {
                            Image(systemName: "tortoise.fill").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Slower")
                        Slider(value: $settings.speedMultiplier, in: AppSettings.speedRange, step: AppSettings.speedStep)
                            .accessibilityLabel("Speed")
                            .accessibilityValue(AppSettings.speedLabel(settings.speedMultiplier))
                        Button {
                            settings.speedMultiplier = min(AppSettings.speedRange.upperBound,
                                                           settings.speedMultiplier + AppSettings.speedStep)
                        } label: {
                            Image(systemName: "hare.fill").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Faster")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.accent)
                    // Common speeds, one line, each label kept whole.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { ForEach(Self.presets, id: \.self) { presetChip($0) } }
                        presetRow(columns: 3)
                    }
                    Toggle("Rewind a little after a long pause", isOn: $settings.smartRewind)
                        .frame(minHeight: 44)
                } header: {
                    Text("Speed")
                } footer: {
                    Text("Drag for any speed in steps of 0.05, or tap the tortoise or hare for one step. A new speed starts within a paragraph or two. After a pause of two minutes or more, listening starts the paragraph again.")
                }
                }
            }
            .sensoryFeedback(.selection, trigger: settings.speedMultiplier)
            .navigationTitle(focus == .timer ? "Sleep timer" : "Speed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var unitWord: String {
        guard let id = player.bookID else { return "chapter" }
        return library.sectionWord(for: id)
    }

    private var remaining: String? {
        player.sleepRemaining.map { ListeningTime.label($0) }
    }

    private var bookLeftLine: String {
        guard let id = player.bookID ?? library.mostRecentlyOpened?.id, let book = library.book(id: id) else {
            return "1.00× is the voice's natural pace"
        }
        let at = player.isActive(for: id) ? player.position : book.position
        let left = ListeningTime.estimate(book: book, at: at, speed: settings.speedMultiplier).bookLeft
        return "About \(ListeningTime.label(left)) left at this speed"
    }

    private static let presets: [Double] = [0.8, 1.0, 1.2, 1.5, 2.0]

    /// "0.8×", "1×", "1.5×": no trailing zeros.
    private static func presetLabel(_ speed: Double) -> String {
        var s = String(format: "%.2f", speed)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s + "×"
    }

    private func presetRow(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(Self.presets, id: \.self) { presetChip($0) }
        }
    }

    private func presetChip(_ preset: Double) -> some View {
        let on = abs(settings.speedMultiplier - preset) < 0.001
        return Button { settings.speedMultiplier = preset } label: {
                    Text(Self.presetLabel(preset))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .fixedSize()
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? Theme.onAccent : Theme.accent)
                        .background(on ? Theme.accent : Theme.accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppSettings.speedLabel(preset))
                .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func choiceRow(_ title: String, selected: Bool, detail: String? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Theme.ink)
                Spacer()
                if let detail { Text(detail).foregroundStyle(Theme.accent).monospacedDigit() }
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Pick the voice, with a sample.
struct VoiceSheet: View {
    /// Before the first listen: sample with this book's own opening sentence, and say why we ask.
    var firstListen = false
    var sampleText: String? = nil

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var sampler = AVSpeechSynthesizer()
    @Environment(SpeechPlayer.self) private var player

    var body: some View {
        NavigationStack {
            List {
                if firstListen {
                    Section {
                        Text("Choose the voice that reads to you. Tap one to hear it read this book's first sentence. You can change it any time under More, then Voice.")
                            .foregroundStyle(Theme.ink)
                    }
                }
                if !voices.isEmpty, !voices.contains(where: { $0.quality == .premium || $0.quality == .enhanced }) {
                    Section {
                        Label("More natural voices are free from Apple. In Settings, open Accessibility, then Spoken Content (Read & Speak on newer iPhones), then Voices, and download one marked Premium or Enhanced.", systemImage: "arrow.down.circle")
                            .foregroundStyle(Theme.ink)
                    }
                }
                // Google voices, in the same place as the iPhone's (0.54.0). Shown once a Google key is set.
                if Keychain.readGoogleKey() != nil {
                    Section {
                        Picker("Google voice", selection: Binding(
                            get: { settings.cloudVoiceName },
                            set: { settings.cloudVoiceName = $0; if $0 != nil { CloudSpeechWorker.shared.kick() } }
                        )) {
                            Text("Off: this iPhone's voice").tag(String?.none)
                            ForEach(GoogleVoice.voices) { voice in
                                Text("\(voice.label), \(voice.accent)").tag(Optional(voice.name))
                            }
                        }
                        .frame(minHeight: 44)
                    } header: { Text("Google") } footer: {
                        Text(settings.cloudVoiceName == nil
                             ? "Off. The iPhone voice below reads."
                             : "On. The Google voice reads, and the iPhone voice below fills in when it can't.")
                    }
                }
                Section {
                    ForEach(voices, id: \.identifier) { voice in
                        Button {
                            settings.voiceIdentifier = voice.identifier
                            sample(voice)
                        } label: {
                            HStack {
                                Text(VoiceList.label(for: voice)).foregroundStyle(Theme.ink)
                                Spacer()
                                if settings.voiceIdentifier == voice.identifier {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(settings.voiceIdentifier == voice.identifier ? .isSelected : [])
                    }
                } footer: {
                    Text("Tap a voice to hear it. For the most natural sound, download a Premium or Enhanced voice in your iPhone's Settings: Accessibility, then Spoken Content (Read & Speak on newer iPhones), then Voices. The new voice starts within a paragraph or two.")
                }
            }
            .navigationTitle(firstListen ? "Choose a voice" : "Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { voices = VoiceList.forPicker(selected: settings.voiceIdentifier) }
            .onDisappear { sampler.stopSpeaking(at: .immediate) }
        }
    }

    private func sample(_ voice: AVSpeechSynthesisVoice) {
        player.pause()   // don't talk over the book
        sampler.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: sampleText.map(Self.firstSentence) ?? "The lamp was lit, and the shelves went on.")
        utterance.voice = voice
        utterance.rate = settings.speechRate
        sampler.speak(utterance)
    }

    /// The opening sentence of a passage, capped so a sample stays short.
    static func firstSentence(_ text: String) -> String {
        let start = Sentences.starts(in: text)
        let end = start.count > 1 ? start[1] : (text as NSString).length
        let sentence = (text as NSString).substring(to: min(end, (text as NSString).length)).trimmingCharacters(in: .whitespacesAndNewlines)
        return sentence.count > 220 ? String(sentence.prefix(220)) : sentence
    }
}

/// Every chapter (or page, when no chapters are known), with what's been heard, where listening is, and about how
/// long each takes. Scanned books can ask Claude to find their chapters from each page's first words.
struct ContentsSheet: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var finding = false
    @State private var error: String?
    @State private var confirmFind = false
    @Environment(\.claudeAccess) private var claudeAccess
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            if let book = library.book(id: bookID) {
                let here = player.isActive(for: bookID) ? player.position : book.position
                let sections = library.sections(for: bookID)
                let now = BookSections.index(of: here.page, in: sections)
                ScrollViewReader { proxy in
                    List {
                        if !library.isEPUB(bookID) {
                            Section { findRow(book) }
                        }
                        Section {
                            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                                ContentsRow(book: book, section: section, index: index, now: now, here: here,
                                            chaptered: library.hasChapters(bookID), speed: settings.speedMultiplier) {
                                    go(to: section.pages.lowerBound)
                                }
                                .id(index)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .onAppear { if let now { proxy.scrollTo(now, anchor: .center) } }
                }
                .navigationTitle("Contents")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
                .alert("Find chapters with Claude?", isPresented: $confirmFind) {
                    Button("Find chapters") { claudeAccess(.use(.findChapters) { find(book) }) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Sends the first words of each converted page to Anthropic on your Claude key, usually a few cents. Nothing else from the book is sent.")
                }
                .onDisappear { task?.cancel() }
            }
        }
    }

    @ViewBuilder
    private func findRow(_ book: Book) -> some View {
        let has = library.hasChapters(bookID)
        let source = library.chapterMap(for: bookID)?.source
        VStack(alignment: .leading, spacing: 6) {
            Text(summary(has: has, source: source))
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if finding {
                HStack(spacing: 8) { ProgressView(); Text("Claude is finding the chapters…").font(.subheadline) }
            } else {
                if book.convertedCount > 0 && !library.isEPUB(bookID) {
                    rowButton(has ? "Chapters look wrong? Ask Claude" : "Find chapters with Claude") { confirmFind = true }
                }
                if has {
                    rowButton("List pages instead") { library.usePages(for: bookID) }
                }
                if source == .pages || source == .claude {
                    rowButton("Look for chapter headings again") { library.findChaptersAgain(for: bookID) }
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func rowButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }

    private func summary(has: Bool, source: ChapterMap.Source?) -> String {
        let count = library.chapterCount(for: bookID)
        switch (has, source) {
        case (true, .claude?): return "\(count) chapters, found by Claude from the pages converted then."
        case (true, _): return "\(count) chapters, found from the headings at the top of the pages."
        case (false, .pages?): return "Listed by page, as you chose."
        default: return "No chapter headings found yet, so this lists pages."
        }
    }

    private func find(_ book: Book) {
        guard settings.sendsToAnthropic, let key = Keychain.readAPIKey() else { return }
        finding = true
        error = nil
        let client = ClaudeChat(apiKey: key, model: settings.model)
        task = Task { @MainActor in
            defer { finding = false }
            do {
                let chapters = try await client.findChapters(book: book)
                if chapters.count >= 2 {
                    library.setClaudeChapters(chapters, for: bookID)
                } else {
                    error = "Claude didn't find chapters in this book. It may not have any, or they may be on pages not converted yet."
                }
            } catch is CancellationError {
            } catch let e as TranscribeError {
                error = e.errorDescription
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func go(to page: Int) {
        let target = ReadingPosition(page: page, chunk: 0)
        if player.isActive(for: bookID) {
            player.go(to: target, in: bookID)
        } else {
            library.setPosition(bookID: bookID, position: target)
        }
        dismiss()
    }
}

private struct ContentsRow: View {
    let book: Book
    let section: BookSection
    let index: Int
    let now: Int?
    let here: ReadingPosition
    let chaptered: Bool
    let speed: Double
    let go: () -> Void

    private var converted: Bool { section.pages.contains { book.pages[safe: $0]?.text != nil } }

    var body: some View {
        let isNow = index == now
        Button(action: go) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(isNow ? Theme.accent : .clear)
                    .frame(width: 4, height: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title)
                        .foregroundStyle((now.map { index < $0 } ?? false) ? Theme.secondary : Theme.ink)
                        .multilineTextAlignment(.leading)
                    if chaptered {
                        Text(section.pages.count == 1 ? "Page \(section.pages.lowerBound + 1)"
                             : "Pages \(section.pages.lowerBound + 1)–\(section.pages.upperBound + 1)")
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                    }
                }
                Spacer()
                Text(detail)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(isNow ? Theme.accent : Theme.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(!converted)
        .accessibilityLabel("\(section.title), \(detail)")
        .accessibilityAddTraits(isNow ? .isSelected : [])
    }

    private var detail: String {
        guard converted else { return "Not converted yet" }
        if let now, index < now { return "Heard" }
        if index == now { return "Now" }
        let words = section.pages.reduce(0) { $0 + (book.pages[safe: $1]?.text.map(ListeningTime.cachedWords) ?? 0) }
        return ListeningTime.label(ListeningTime.seconds(words: words, speed: speed))
    }
}
