import AVFoundation
import SwiftUI

/// Settings › Voice › Google voices: the reader's key, this month's count against the limit, and samples.
struct GoogleVoicesView: View {
    @State private var keyText = ""
    @State private var hasKey = Keychain.readGoogleKey() != nil
    @State private var limit = GoogleVoice.monthlyLimit
    @State private var used = GoogleVoice.usedThisMonth
    @State private var sampling: String?
    @State private var problem: String?
    @State private var player: AVAudioPlayer?

    var body: some View {
        Form {
            Section {
                if hasKey {
                    Label("Your Google key is saved on this iPhone", systemImage: "checkmark.seal").foregroundStyle(Theme.ink)
                    Button("Remove the key", role: .destructive) { Keychain.deleteGoogleKey(); hasKey = false }
                } else {
                    SecureField("Paste your Google Cloud API key", text: $keyText)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Save key") {
                        if Keychain.saveGoogleKey(keyText) { hasKey = true; keyText = "" }
                    }
                    .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: { Text("Key") } footer: {
                Text("Kept in this iPhone's Keychain only. Grok can set up the Google Cloud account, the Text-to-Speech API and a key limited to Tolstoy.")
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(min(used, limit)), total: Double(limit)).tint(Theme.accent)
                    Text("\(used.formatted()) of \(limit.formatted()) characters this month")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                .accessibilityElement(children: .combine)
                Stepper(value: $limit, in: 100_000...10_000_000, step: 250_000) {
                    Text("Monthly limit: \(limit.formatted())")
                }
                .onChange(of: limit) { _, v in GoogleVoice.monthlyLimit = v }
            } header: { Text("This month") } footer: {
                Text(limit <= GoogleVoice.freeCharacters
                     ? "The first million characters a month are free, about one or two books. Tolstoy stops at its own count of your limit; your Google budget alert is the backstop."
                     : "Past the free million, Google charges about $30 per million characters. Tolstoy stops at its own count of your limit.")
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
                Text("A sample sends one sentence to Google. To voice a book, open it and choose Make an audiobook with a Google voice from its menu. Book text goes to Google only then.")
            }
        }
        .navigationTitle("Google voices")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { used = GoogleVoice.usedThisMonth }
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
            player = try AVAudioPlayer(data: audio)
            player?.play()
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
                             ? "This book needs more than is left this month. Chapters are made in order and kept, so you can start now and finish next month, or raise your limit in Google voices."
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
                                ProgressView(value: Double(job.done), total: Double(max(1, job.total))).tint(Theme.accent)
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
