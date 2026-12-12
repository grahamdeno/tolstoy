import AVFoundation
import SwiftUI

/// Sleep timer and speed, with the small listening comforts: shake to extend, fade out, rewind after a long pause.
struct ListeningSheet: View {
    @Environment(SpeechPlayer.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    private let minuteChoices = [15, 30, 45, 60]

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            List {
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
                } header: {
                    Text("Sleep timer")
                } footer: {
                    Text("The timer counts only while the book is playing. Shaking works while listening, even with the screen locked.")
                }

                Section {
                    HStack(spacing: 16) {
                        Button {
                            settings.speedMultiplier = max(AppSettings.speedRange.lowerBound,
                                                           settings.speedMultiplier - AppSettings.speedStep)
                        } label: {
                            Image(systemName: "minus").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Slower")
                        VStack(spacing: 2) {
                            Text(AppSettings.speedLabel(settings.speedMultiplier))
                                .font(.title.weight(.bold).monospacedDigit())
                            Text(bookLeftLine)
                                .font(.footnote)
                                .foregroundStyle(Theme.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        Button {
                            settings.speedMultiplier = min(AppSettings.speedRange.upperBound,
                                                           settings.speedMultiplier + AppSettings.speedStep)
                        } label: {
                            Image(systemName: "plus").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Faster")
                    }
                    .buttonStyle(.borderless)
                    HStack {
                        ForEach([0.8, 1.0, 1.2, 1.5, 2.0], id: \.self) { preset in
                            Button(AppSettings.speedLabel(preset).replacingOccurrences(of: ".00", with: "")) {
                                settings.speedMultiplier = preset
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    Toggle("Rewind a little after a long pause", isOn: $settings.smartRewind)
                        .frame(minHeight: 44)
                } header: {
                    Text("Speed")
                } footer: {
                    Text("Steps of 0.05. A new speed starts with the next paragraph. After a pause of two minutes or more, listening starts the paragraph again.")
                }
            }
            .navigationTitle("Timer and speed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private var unitWord: String {
        guard let id = player.bookID else { return "page" }
        return library.unitName(for: id).lowercased()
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
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var sampler = AVSpeechSynthesizer()
    @Environment(SpeechPlayer.self) private var player

    var body: some View {
        NavigationStack {
            List {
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
                    Text("Tap a voice to hear it. For the most natural sound, download a Premium or Enhanced voice in Settings > Accessibility > Read & Speak > Voices. The new voice starts with the next paragraph.")
                }
            }
            .navigationTitle("Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { voices = VoiceList.available() }
            .onDisappear { sampler.stopSpeaking(at: .immediate) }
        }
    }

    private func sample(_ voice: AVSpeechSynthesisVoice) {
        player.pause()   // don't talk over the book
        sampler.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: "The lamp was lit, and the shelves went on.")
        utterance.voice = voice
        utterance.rate = settings.speechRate
        sampler.speak(utterance)
    }
}

/// Every page or chapter, with what's been heard, where listening is, and about how long each takes.
struct ContentsSheet: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let book = library.book(id: bookID) {
                let here = player.isActive(for: bookID) ? player.position : book.position
                ScrollViewReader { proxy in
                    List(book.pages, id: \.index) { page in
                        ContentsRow(book: book, page: page, here: here, unit: library.unitName(for: bookID),
                                    speed: settings.speedMultiplier) {
                            go(to: page.index)
                        }
                        .id(page.index)
                    }
                    .listStyle(.plain)
                    .onAppear { proxy.scrollTo(here.page, anchor: .center) }
                }
                .navigationTitle("Contents")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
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
    let page: PageText
    let here: ReadingPosition
    let unit: String
    let speed: Double
    let go: () -> Void

    var body: some View {
        let isNow = page.index == here.page
        Button(action: go) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(isNow ? Theme.accent : .clear)
                    .frame(width: 4, height: 22)
                    .accessibilityHidden(true)
                Text("\(unit) \(page.index + 1)")
                    .foregroundStyle(page.index < here.page ? Theme.secondary : Theme.ink)
                Spacer()
                Text(detail)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(isNow ? Theme.accent : Theme.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(page.text == nil)
        .accessibilityLabel("\(unit) \(page.index + 1), \(detail)")
        .accessibilityAddTraits(isNow ? .isSelected : [])
    }

    private var detail: String {
        guard let text = page.text else { return "Not converted yet" }
        if page.index < here.page { return "Heard" }
        if page.index == here.page { return "Now" }
        return ListeningTime.label(ListeningTime.seconds(words: ListeningTime.words(in: text), speed: speed))
    }
}
