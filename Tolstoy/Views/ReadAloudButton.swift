import SwiftUI
import UIKit

/// Listen to a chat reply in a natural voice (0.60.0), on the phone with Kokoro: no Google characters, nothing sent.
/// Under every reply in every chat. Touch and hold to choose the voice.
struct ReadAloudButton: View {
    let text: String
    let id: String

    @Environment(SpeechPlayer.self) private var player
    @State private var offerDownload = false

    private var voices: NaturalVoices { NaturalVoices.shared }
    private var isReading: Bool { voices.reading == id }
    private var isPreparing: Bool { isReading && voices.rendering != nil || voices.state == .downloading }

    var body: some View {
        Button {
            toggle()
        } label: {
            HStack(spacing: 6) {
                if isPreparing && isReading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: isReading ? "stop.fill" : "speaker.wave.2")
                }
                Text(isReading ? "Stop" : "Listen")
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(NaturalVoices.voices) { voice in
                Button {
                    NaturalVoices.chatVoice = voice
                } label: {
                    if voice == NaturalVoices.chatVoice {
                        Label("\(voice.name), \(voice.accent)", systemImage: "checkmark")
                    } else {
                        Text("\(voice.name), \(voice.accent)")
                    }
                }
            }
        }
        .accessibilityLabel(isReading ? "Stop reading aloud" : "Listen to this reply")
        .accessibilityHint("Reads it in \(NaturalVoices.chatVoice.name), a natural voice on this iPhone. Touch and hold to choose the voice.")
        .sheet(isPresented: $offerDownload) {
            NavigationStack { NaturalVoicesView() }
        }
    }

    private func toggle() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if isReading { voices.stopReading(); return }
        guard voices.downloadedBefore || voices.state == .ready else { offerDownload = true; return }
        if player.isPlaying { player.pause() }
        Task {
            await voices.prepare()
            guard voices.state == .ready else { offerDownload = true; return }
            await voices.read(text, id: id, voice: NaturalVoices.chatVoice)
        }
    }
}

/// A reply's text with its Markdown shown (bold, italics, links) instead of the raw marks (0.60.0).
struct ReplyText: View {
    let text: String

    var body: some View {
        Text(Self.attributed(text))
    }

    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
