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

            if voices.state == .ready {
                Section {
                    if !NaturalVoices.chatterboxFits {
                        Text("Chatterbox needs a newer iPhone, with more memory (iPhone 15 Pro or later).")
                            .foregroundStyle(Theme.secondary)
                    } else {
                    switch voices.chatterboxState {
                    case .notDownloaded:
                        Button(voices.chatterboxDownloadedBefore ? "Load Chatterbox" : "Download Chatterbox (about 1.3 GB, Wi-Fi best)") {
                            Task { await voices.prepareChatterbox() }
                        }
                        .frame(minHeight: 44)
                    case .downloading:
                        HStack { ProgressView(); Text("Downloading and loading Chatterbox…") }.frame(minHeight: 44)
                    case .failed(let why):
                        Text(why).foregroundStyle(Theme.warning)
                        Button("Try again") { Task { await voices.prepareChatterbox() } }.frame(minHeight: 44)
                    case .ready:
                        ForEach(NaturalVoices.voices.filter { ["af_heart", "bm_george", "bf_emma"].contains($0.id) }) { voice in
                            let key = "chatterbox:" + voice.id
                            Button {
                                apple.stopSpeaking(at: .immediate)
                                if voices.speaking == key || voices.rendering == key { voices.stop() }
                                else { Task { await voices.playChatterbox(sample, like: voice) } }
                            } label: {
                                HStack {
                                    if voices.rendering == key { ProgressView() } else {
                                        Image(systemName: voices.speaking == key ? "stop.circle.fill" : "play.circle")
                                            .foregroundStyle(Theme.accent)
                                    }
                                    VStack(alignment: .leading) {
                                        Text("Chatterbox, in \(voice.name)'s voice").foregroundStyle(Theme.ink)
                                        Text(voices.rendering == key ? "Preparing; this can take a while" : voice.accent)
                                            .font(.footnote).foregroundStyle(Theme.secondary)
                                    }
                                }
                                .frame(minHeight: 44)
                            }
                        }
                    }
                    }
                } header: {
                    Text("Chatterbox (better emphasis, slower)")
                } footer: {
                    Text("Keep Tolstoy open while a sample is prepared. Chatterbox speaks in the voice of a short line read by a Kokoro voice, with its own more natural delivery. It may be slower than real time on an iPhone; if you choose it, Tolstoy would prepare chapters ahead rather than speak live. Downloaded once from Hugging Face; no text is sent.")
                }
            }
        }
        .settingsPage("Natural voices")
        .onAppear { if player.isPlaying { player.pause() } }
        .onDisappear { voices.finish(); apple.stopSpeaking(at: .immediate); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: voices.rendering) { _, now in UIApplication.shared.isIdleTimerDisabled = now != nil }
    }
}
