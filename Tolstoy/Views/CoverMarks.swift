import SwiftUI

/// Time left in a book, as covers and Find a short read show it. A book with an audiobook counts the
/// audiobook's time left; otherwise the text's at 1x. Worked out on the phone.
enum TimeLeft {
    enum Source: Sendable { case narrator, madeVoice, text }

    /// The audio answer, which is quick. Nil when the text must be counted (see `text(_:)`), or when there's
    /// nothing to count: finished books and paper-only books.
    @MainActor
    static func audio(_ bookID: UUID, library: Library) -> (seconds: Double, source: Source)? {
        guard !library.isFinished(bookID), !library.isPaperOnly(bookID) else { return nil }
        let audioID: UUID? = library.isAudio(bookID) ? bookID : library.pairedAudio(forText: bookID)
        guard let audioID, let info = library.audioInfo(for: audioID) else { return nil }
        return (max(0, info.duration - info.seconds), library.madeAudio.contains(audioID) ? .madeVoice : .narrator)
    }

    /// Seconds left in the text at 1x. Counting words can take a moment for a long book: call it off the main actor.
    nonisolated static func text(_ book: Book) -> Double {
        ListeningTime.estimate(book: book, at: book.position, speed: 1).bookLeft
    }

    static func symbol(_ source: Source) -> String {
        switch source {
        case .narrator: return "headphones"
        case .madeVoice: return "waveform"
        case .text: return "book"
        }
    }
}

/// The marks on a cover (from 0.47.0): at top right, one mark per copy (headphones for a narrator's audiobook,
/// a waveform for one made with a Google voice, a book for the ebook or scan, a closed book for paper); at
/// bottom left, the time left. Both are read out by VoiceOver.
struct CoverMarks: ViewModifier {
    let book: Book
    /// Lifts the time chip when a mood line sits along the bottom of the cover.
    var chipLift: CGFloat = 0

    @Environment(Library.self) private var library
    @State private var textSeconds: Double?

    private struct Mark: Identifiable { let id: String; let symbol: String; let name: String }

    private var marks: [Mark] {
        let copies = library.linkedCopies(of: book.id)
        guard copies.count > 1 || library.isAudio(book.id) else { return [] }
        return copies.map { copy in
            if copy.kind == .audiobook, library.madeAudio.contains(copy.bookID) {
                return Mark(id: copy.id, symbol: "waveform", name: "Audiobook made with a Google voice")
            }
            // 0.56.0: a narrator's audiobook whose sound was removed to save space.
            if copy.kind == .audiobook, AudioStorage.shared.isRemoved(copy.bookID) {
                return Mark(id: copy.id, symbol: "icloud.and.arrow.down", name: "Narrator's audiobook, not downloaded")
            }
            return Mark(id: copy.id, symbol: copy.symbol, name: copy.kind == .audiobook ? "Narrator's audiobook" : copy.name)
        }
    }

    private var left: (seconds: Double, source: TimeLeft.Source)? {
        if let audio = TimeLeft.audio(book.id, library: library) { return audio }
        guard !library.isFinished(book.id), !library.isPaperOnly(book.id), let textSeconds else { return nil }
        return (textSeconds, .text)
    }

    func body(content: Content) -> some View {
        let marks = self.marks
        let left = self.left
        content
            .overlay(alignment: .topTrailing) {
                if !marks.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(marks) { Image(systemName: $0.symbol) }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(5)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(marks.map(\.name).joined(separator: ", "))
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let left, left.seconds >= 60 {
                    Label(ListeningTime.short(left.seconds), systemImage: TimeLeft.symbol(left.source))
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.62), in: Capsule())
                        .padding(5)
                        .padding(.bottom, chipLift)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("About \(ListeningTime.short(left.seconds)) left")
                }
            }
            .task(id: TextKey(book: book)) {
                guard TimeLeft.audio(book.id, library: library) == nil, !library.isFinished(book.id),
                      !library.isPaperOnly(book.id), book.convertedCount > 0 else { textSeconds = nil; return }
                let snapshot = book
                textSeconds = await Task.detached(priority: .utility) { TimeLeft.text(snapshot) }.value
            }
    }

    /// Recount when the place or the converted text changes.
    private struct TextKey: Equatable {
        let id: UUID, page: Int, chunk: Int, converted: Int
        init(book: Book) { id = book.id; page = book.position.page; chunk = book.position.chunk; converted = book.convertedCount }
    }
}

extension View {
    func coverMarks(_ book: Book, chipLift: CGFloat = 0) -> some View {
        modifier(CoverMarks(book: book, chipLift: chipLift))
    }
}
