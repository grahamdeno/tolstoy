import AVFoundation
import SwiftUI

/// Settings > Voice > Natural voices (test): hear a passage from the book you're reading in each natural voice,
/// next to your Apple voice, before deciding whether Tolstoy should read with them.
struct NaturalVoicesView: View {
    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(AppSettings.self) private var settings
    @State private var voices = NaturalVoices.shared
    @State private var apple = AVSpeechSynthesizer()

    /// A paragraph from the book in the player (or the most recent book), else a passage everyone knows.
    private var sample: String {
        if let id = player.bookID ?? library.books.first?.id, let book = library.book(id: id) {
            let page = player.isActive(for: id) ? player.position.page : book.position.page
            for p in page..<min(book.pageCount, page + 6) {
                if let text = book.pages[safe: p]?.text,
                   let chunk = TextChunker.chunks(from: text).first(where: { $0.count > 160 && FigureMarkup.token(in: $0) == nil }) {
                    return String(chunk.prefix(420))
                }
            }
        }
        return "All happy families are alike; each unhappy family is unhappy in its own way. Everything was in confusion in the Oblonskys' house."
    }

    var body: some View {
        Form {
            Section {
                Text(sample).font(.system(.body, design: .serif)).foregroundStyle(Theme.ink)
            } header: {
                Text("The passage")
            } footer: {
                Text("From the book you're reading. Each voice reads it on this iPhone.")
            }

            Section {
                Button {
                    voices.stop()
                    apple.stopSpeaking(at: .immediate)
                    let u = AVSpeechUtterance(string: sample)
                    if let id = settings.voiceIdentifier { u.voice = AVSpeechSynthesisVoice(identifier: id) }
                    apple.speak(u)
                } label: {
                    Label("Your Apple voice", systemImage: "play.circle")
                        .frame(minHeight: 44)
                }
            } header: {
                Text("Now")
            }

            Section {
                switch voices.state {
                case .notDownloaded:
                    Button(voices.downloadedBefore ? "Load the natural voices" : "Download the natural voices (about 170 MB)") {
                        Task { await voices.prepare() }
                    }
                        .frame(minHeight: 44)
                case .downloading:
                    HStack { ProgressView(); Text("Downloading…") }.frame(minHeight: 44)
                case .failed(let why):
                    Text(why).foregroundStyle(Theme.warning)
                    Button("Try again") { Task { await voices.prepare() } }.frame(minHeight: 44)
                case .ready:
                    ForEach(NaturalVoices.voices) { voice in
                        Button {
                            apple.stopSpeaking(at: .immediate)
                            if voices.speaking == voice.id || voices.rendering == voice.id { voices.stop() } else { Task { await voices.play(sample, voice: voice) } }
                        } label: {
                            HStack {
                                if voices.rendering == voice.id { ProgressView() } else {
                                    Image(systemName: voices.speaking == voice.id ? "stop.circle.fill" : "play.circle")
                                        .foregroundStyle(Theme.accent)
                                }
                                VStack(alignment: .leading) {
                                    Text(voice.name).foregroundStyle(Theme.ink)
                                    Text(voice.accent).font(.footnote).foregroundStyle(Theme.secondary)
                                }
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
            } header: {
                Text("Kokoro (fast, small)")
            } footer: {
                Text("These voices run on your iPhone. The voice model comes from Hugging Face, downloaded once when you tap Download; no book text is ever sent. A test: the player still uses your Apple voice.")
            }

        }
        .settingsPage("Natural voices")
        .onAppear { if player.isPlaying { player.pause() } }
        .onDisappear { voices.finish(); apple.stopSpeaking(at: .immediate); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: voices.rendering) { _, now in UIApplication.shared.isIdleTimerDisabled = now != nil }
    }
}
