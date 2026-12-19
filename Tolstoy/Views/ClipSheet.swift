import NaturalLanguage
import Speech
import SwiftUI

/// Clip (0.66.0): the player's Save, made visible. Playback pauses; the words from about ten seconds before to ten
/// seconds after appear, sentence by sentence, with the one you were hearing chosen. Tap sentences to add or drop
/// them, add your own words, and save a highlight or a note. The words come from the book's own text, or a linked
/// ebook's; for an audiobook with no text the iPhone writes them down on the phone (iOS 26). Nothing is sent.
struct ClipSheet: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss

    @State private var segments: [String] = []
    @State private var chosen: Set<Int> = []
    @State private var words = ""
    @State private var loading = true
    @State private var status: String?
    @State private var label = ""
    @State private var target: UUID?
    @State private var place: ReadingPosition = .start
    @State private var source = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !label.isEmpty {
                        Text(label).font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    if loading {
                        HStack(spacing: 8) { ProgressView(); Text("Finding the words…") }
                            .foregroundStyle(Theme.secondary)
                    } else if segments.isEmpty {
                        Text(status ?? "No words here to keep. Your bookmark will remember the place.")
                            .foregroundStyle(Theme.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(segments.enumerated()), id: \.offset) { index, sentence in
                                let on = chosen.contains(index)
                                Button {
                                    if on { chosen.remove(index) } else { chosen.insert(index) }
                                    Haptics.tap()
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(on ? Theme.accent : Theme.secondary)
                                            .padding(.top, 3)
                                            .accessibilityHidden(true)
                                        Text(sentence)
                                            .font(.system(.body, design: .serif))
                                            .foregroundStyle(on ? Theme.ink : Theme.secondary)
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(.vertical, 6)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(sentence)
                                .accessibilityValue(on ? "In the bookmark" : "Not in the bookmark")
                                .accessibilityHint("Adds or drops this sentence")
                            }
                        }
                        .padding(14)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        Text("Tap a sentence to add or drop it. \(source)")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    TextField("Your words (optional)", text: $words, axis: .vertical)
                        .lineLimit(3...6)
                        .padding(12)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    ButtonRow {
                        Button("Save highlight") { save(.highlight) }
                            .buttonStyle(.tolstoySecondary)
                            .disabled(chosen.isEmpty)
                        Button("Save note") { save(.moment) }
                            .buttonStyle(.tolstoyPrimary)
                    }
                }
                .padding(18)
            }
            .background(Theme.ground)
            .navigationTitle("Bookmark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .task { await load() }
    }

    private func save(_ kind: ReadingNote.Kind) {
        let text = chosen.sorted().compactMap { segments[safe: $0] }.joined(separator: " ")
        let own = words.trimmingCharacters(in: .whitespacesAndNewlines)
        library.addNote(ReadingNote(kind: kind, position: place, text: text.isEmpty ? label : text,
                                    note: own.isEmpty ? nil : own), to: target ?? bookID)
        Haptics.tap(.heavy)
        UIAccessibility.post(notification: .announcement, argument: kind == .highlight ? "Highlight saved" : "Note saved")
        dismiss()
    }

    // MARK: Finding the words

    private func load() async {
        defer { loading = false }
        if let audio = library.audioInfo(for: bookID) {
            let seconds = player.isActive(for: bookID) ? player.audioSeconds : audio.seconds
            let chapter = audio.chapter(at: seconds)
            let into = Int(max(0, seconds - audio.start(of: chapter)))
            label = "\(audio.chapters[safe: chapter]?.title ?? "Chapter \(chapter + 1)") · \(into / 60):\(String(format: "%02d", into % 60))"
            if let textID = library.pairedText(forAudio: bookID), !library.isPaperOnly(textID) {
                library.syncPairedText(fromAudio: bookID)
                if let text = library.book(id: textID) {
                    target = textID
                    place = text.position
                    fromText(text, at: text.position)
                    source = "From your linked ebook."
                    return
                }
            }
            target = bookID
            place = library.book(id: bookID)?.position ?? .start
            await transcribe(audio, around: seconds)
        } else if let book = library.book(id: bookID) {
            let here = player.isActive(for: bookID) ? player.position : book.position
            target = bookID
            place = here
            label = library.section(for: bookID, page: here.page)?.section.title ?? "Page \(here.page + 1)"
            fromText(book, at: here)
            source = "From the book's text."
        }
    }

    /// The sentence before, the passage being read, and the sentence after; the passage is chosen.
    private func fromText(_ book: Book, at here: ReadingPosition) {
        func chunks(_ page: Int) -> [String] { book.pages[safe: page]?.text.map(TextChunker.chunks(from:)) ?? [] }
        let these = chunks(here.page)
        guard let current = these[safe: here.chunk] ?? these.first else { return }
        let before: String? = here.chunk > 0 ? these[safe: here.chunk - 1] : chunks(here.page - 1).last
        let after: String? = these[safe: here.chunk + 1] ?? chunks(here.page + 1).first
        let lead = before.map { Array(Self.sentences($0).suffix(2)) } ?? []
        let main = Self.sentences(current)
        let tail = after.map { Array(Self.sentences($0).prefix(2)) } ?? []
        segments = (lead + main + tail).filter { FigureMarkup.token(in: $0) == nil }
        chosen = Set(lead.count..<min(lead.count + main.count, segments.count))
    }

    static func sentences(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var out: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let s = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
            return true
        }
        return out.isEmpty ? [text] : out
    }

    /// An audiobook with no text: the iPhone writes down twenty seconds around the place, on the phone.
    private func transcribe(_ audio: AudioInfo, around seconds: Double) async {
        guard #available(iOS 26.0, *) else {
            status = "Writing down the words needs iOS 26. Your note keeps the chapter and time."
            return
        }
        let auth = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard auth == .authorized else {
            status = "Writing down the words needs Speech Recognition, which you can turn on for Tolstoy in Settings. Your note keeps the chapter and time."
            return
        }
        let folder = library.store.folder(for: bookID)
        let files: [(url: URL, start: Double, duration: Double)] = audio.parts.map { parts in
            parts.map { (folder.appendingPathComponent($0.fileName), $0.start, $0.duration) }
        } ?? [(folder.appendingPathComponent(audio.fileName), 0, audio.duration)]
        let from = max(0, seconds - 10)
        guard let file = files.last(where: { $0.start <= from }) else { return }
        let start = from - file.start
        let end = min(file.duration, start + 20)
        let heard = (try? await NarrationTranscriber.words(url: file.url, from: start, to: end)) ?? []
        guard !heard.isEmpty else {
            status = "Nothing clear enough to write down here. Your note keeps the chapter and time."
            return
        }
        // Group the words into short phrases at punctuation, or every twelve words.
        var groups: [(text: String, at: Double)] = []
        var current: [String] = []
        var groupStart = heard[0].1
        for (word, at) in heard {
            if current.isEmpty { groupStart = at }
            current.append(word)
            if word.last.map({ ".?!".contains($0) }) == true || current.count >= 12 {
                groups.append((current.joined(separator: " "), groupStart))
                current = []
            }
        }
        if !current.isEmpty { groups.append((current.joined(separator: " "), groupStart)) }
        segments = groups.map(\.text)
        // Chosen: what was playing, about four seconds either side of the place.
        let here = seconds - file.start
        chosen = Set(groups.indices.filter { abs(groups[$0].at - here) <= 6 })
        if chosen.isEmpty, !groups.isEmpty { chosen = [groups.count / 2] }
        source = "Written down on this iPhone from the recording, so the wording may be rough."
    }
}
