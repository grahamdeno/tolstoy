import AVFoundation
import SwiftUI

/// Settings › Voice › Google voices: the reader's key, this month's count against the limit, and samples.
struct GoogleVoicesView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @State private var keyText = ""
    @State private var hasKey = Keychain.readGoogleKey() != nil
    @State private var limit = GoogleVoice.monthlyLimit
    @State private var used = GoogleVoice.usedThisMonth
    @State private var sampling: String?
    @State private var problem: String?
    @State private var samplePlayer: AVAudioPlayer?

    var body: some View {
        Form {
            Section {
                if hasKey {
                    Label("Your Google key is saved on this iPhone", systemImage: "checkmark.seal").foregroundStyle(Theme.ink)
                    Button("Remove the key", role: .destructive) { Keychain.deleteGoogleKey(); hasKey = false }
                } else {
                    SecureField("Paste the key from your Google account", text: $keyText)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Save key") {
                        if Keychain.saveGoogleKey(keyText) { hasKey = true; keyText = "" }
                    }
                    .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: { Text("Key") } footer: {
                Text("Kept in this iPhone's Keychain only.")
            }

            Section {
                Picker("When listening", selection: Binding(
                    get: { settings.cloudVoiceName },
                    set: { settings.cloudVoiceName = $0; if $0 != nil { CloudSpeechWorker.shared.kick() } }
                )) {
                    Text("This iPhone's voice").tag(String?.none)
                    ForEach(GoogleVoice.voices) { voice in
                        Text("\(voice.label), \(voice.accent)").tag(Optional(voice.name))
                    }
                }
            } header: { Text("Listening") } footer: {
                Text("A Cloud voice reads ahead of you and keeps the audio on this iPhone, on Wi-Fi or cellular. When the month's allowance is used, or Google can't be reached, this iPhone's voice carries on from the same place. Turn on Background App Refresh for Tolstoy so it can keep working while the app is closed. The phone may wait until it is plugged in.")
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(min(used, limit)), total: Double(max(limit, 1))).tint(Theme.gold)
                    Text("\(used.formatted()) characters used, \(max(0, limit - used).formatted()) left")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                    Text(hoursLeft)
                        .font(.footnote).foregroundStyle(Theme.secondary)
                    Text(pace)
                        .font(.footnote).foregroundStyle(Theme.secondary)
                    if let ready = bookReady {
                        Text(ready).font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Stepper(value: $limit, in: 100_000...CloudAllowance.hardStop, step: 50_000) {
                    Text("Monthly limit: \(limit.formatted())")
                }
                .onChange(of: limit) { _, v in GoogleVoice.monthlyLimit = v }
            } header: { Text("This month") } footer: {
                Text("Chirp 3 HD includes a million characters a month, free. Tolstoy stops at \(CloudAllowance.hardStop.formatted()) so the month stays inside that. Each day prepares its share: the book you're listening to first, then your Now reading books and the next in your reading order. A missed day's share moves to the days after it, and the last days of the month use what's left, until the 1st, Pacific time, when Google's count resets.")
            }

            Section {
                ForEach(GoogleVoice.voices) { voice in
                    Button { Task { await sample(voice) } } label: {
                        HStack {
                            if sampling == voice.id { ProgressView() } else { Image(systemName: "play.circle").foregroundStyle(Theme.accent) }
                            VStack(alignment: .leading) {
                                Text(voice.label).foregroundStyle(Theme.ink)
                                Text(voice.accent).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                    .disabled(!hasKey || sampling != nil)
                }
                if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.secondary) }
            } header: { Text("Voices") } footer: {
                Text("A sample sends one sentence to Google. The Listening choice above reads your books with that voice. Make an audiobook, from a book's menu, still saves a linked audiobook.")
            }
        }
        .navigationTitle("Google voices")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { used = GoogleVoice.usedThisMonth; limit = GoogleVoice.monthlyLimit }
    }

    /// Today's share of the month (0.72.0): what's left over the days left, so a missed day isn't lost.
    private var pace: String {
        let days = GoogleVoice.daysLeftInMonth
        let today = GoogleVoice.usedToday
        let target = CloudPacing.todayTarget(remainingMonth: max(0, limit - used), usedToday: today, daysLeft: days)
        if days <= CloudPacing.endOfMonthDays {
            return "Last \(days == 1 ? "day" : "\(days) days") of the month: the rest goes to books in your reading order."
        }
        return "Today \(today.formatted()) of \(target.formatted()) · \(days) days left. A missed day raises the days after it."
    }

    private var hoursLeft: String {
        let hours = CloudAllowance.hoursLeft(remaining: max(0, limit - used))
        if hours < 0.1 { return "Less than a few minutes of Cloud voice left" }
        return "About \(hours.formatted(.number.precision(.fractionLength(1)))) hours of Cloud voice left"
    }

    private var bookReady: String? {
        guard let voice = settings.cloudVoice else { return nil }
        let book = player.bookID.flatMap { library.book(id: $0) } ?? library.mostRecentlyOpened
        guard let book else { return nil }
        let ahead = CloudSpeechWorker.passages(of: book, readsCaptions: settings.readsCaptions)
            .filter { $0.isAtOrAfter(book.position) }
        let cached = CloudSpeechCache.cachedCount(bookID: book.id, voice: voice.name, passages: ahead)
        let share = CloudSpeechPlan.preparedFraction(ahead: ahead.count, cached: cached)
        let percent = Int((share * 100).rounded())
        return "\(percent)% of \(book.title) is ready from where you are"
    }

    private func sample(_ voice: GoogleVoice.Voice) async {
        sampling = voice.id
        problem = nil
        defer { sampling = nil; used = GoogleVoice.usedThisMonth }
        do {
            let audio = try await GoogleVoice.speak("It was a quiet evening, and the house was full of books, letters and old photographs.", voice: voice)
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .spokenAudio)
            try? session.setActive(true)
            samplePlayer = try AVAudioPlayer(data: audio)
            samplePlayer?.play()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't play the sample."
        }
    }
}

/// From a book's menu: make an audiobook of it with a Google voice, linked to the book.
struct MakeAudiobookSheet: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var voice = GoogleVoice.voices[0]
    private var maker: AudiobookMaker { AudiobookMaker.shared }

    var body: some View {
        NavigationStack {
            Form {
                if let book = library.book(id: bookID) {
                    let made = AudiobookMaker.parts(of: book, sections: library.sections(for: bookID))
                    let parts = made.parts
                    let needed = AudiobookMaker.characters(in: parts)
                    Section {
                        LabeledContent("Chapters", value: "\(parts.count)")
                        LabeledContent("Characters", value: needed.formatted())
                        LabeledContent("Left this month", value: GoogleVoice.remaining.formatted())
                        if made.missingPages > 0 {
                            Text("\(made.missingPages) \(made.missingPages == 1 ? "page isn't" : "pages aren't") converted yet and will be left out.")
                                .font(.footnote).foregroundStyle(Theme.secondary)
                        }
                    } footer: {
                        Text(needed > GoogleVoice.remaining
                             ? "This book needs more than is left this month. Chapters are made in order and kept, so you can start now and finish next month."
                             : "The book's text goes to Google to be voiced. The audio is kept on your iPhone as an audiobook linked to this book.")
                    }
                    Section("Voice") {
                        Picker("Voice", selection: $voice) {
                            ForEach(GoogleVoice.voices) { Text("\($0.label), \($0.accent)").tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    Section {
                        if let job = maker.job, job.bookID == bookID {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: Double(job.done), total: Double(max(1, job.total))).tint(Theme.gold)
                                Text("Chapter \(min(job.done + 1, job.total)) of \(job.total): \(job.chapter)")
                                    .font(.footnote).foregroundStyle(Theme.secondary)
                                Text("Keep Tolstoy open while it works.").font(.footnote).foregroundStyle(Theme.secondary)
                            }
                            Button("Stop", role: .destructive) { maker.stop() }
                        } else if maker.finished != nil {
                            Label("Done. The audiobook is in your library, linked to this book.", systemImage: "checkmark.circle")
                        } else {
                            Button("Make the audiobook") { maker.start(bookID: bookID, voice: voice, library: library) }
                                .disabled(Keychain.readGoogleKey() == nil || maker.job != nil)
                            if Keychain.readGoogleKey() == nil {
                                Text("Add your Google key first, in Settings › Voice › Google voices.").font(.footnote).foregroundStyle(Theme.secondary)
                            }
                        }
                        if let problem = maker.problem { Text(problem).font(.footnote).foregroundStyle(Theme.secondary) }
                    }
                }
            }
            .navigationTitle("Google voice audiobook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
