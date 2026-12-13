import Foundation
import NaturalLanguage

/// Echoes: your books talk to each other. While you listen, the passage is compared with the highlights and saved
/// moments in your other books, using Apple's built-in sentence embedding (part of iOS, on the phone; it downloads
/// nothing). Only strong matches are shown, and never as a sound or an interruption.
@MainActor
@Observable
final class Echoes {
    struct Echo: Equatable {
        var bookID: UUID
        var bookTitle: String
        var note: ReadingNote
        var distance: Double
    }

    /// The echo for the passage being heard, if there's a strong one.
    private(set) var current: Echo?
    /// Below this cosine distance a match counts as strong.
    static let threshold = 0.55

    private var vectors: [UUID: [Double]] = [:]
    private var lastPassage = ""
    private var work: Task<Void, Never>?

    /// Built in on iOS for English; nil (and so no echoes) for other languages.
    nonisolated static func embedding(for text: String) -> NLEmbedding? {
        let language = NLLanguageRecognizer.dominantLanguage(for: text) ?? .english
        return NLEmbedding.sentenceEmbedding(for: language)
    }

    func update(passage: String?, bookID: UUID?, library: Library) {
        guard let passage, let bookID, passage.count >= 80, passage != lastPassage else {
            if passage == nil { current = nil }
            return
        }
        lastPassage = passage
        let candidates: [(UUID, String, ReadingNote)] = library.books
            .filter { $0.id != bookID }
            .flatMap { book in library.notes(for: book.id).filter { $0.text.count >= 40 }.map { (book.id, book.title, $0) } }
        guard !candidates.isEmpty else { current = nil; return }
        let known = vectors
        work?.cancel()
        work = Task.detached(priority: .utility) { [weak self] in
            guard let embedding = Echoes.embedding(for: passage), let here = embedding.vector(for: passage) else { return }
            var best: Echo?
            var fresh: [UUID: [Double]] = [:]
            for (book, title, note) in candidates {
                if Task.isCancelled { return }
                guard let v = known[note.id] ?? embedding.vector(for: note.text) else { continue }
                fresh[note.id] = v
                let d = Echoes.cosineDistance(here, v)
                if d < Echoes.threshold, d < (best?.distance ?? .infinity) {
                    best = Echo(bookID: book, bookTitle: title, note: note, distance: d)
                }
            }
            let found = best
            await MainActor.run {
                guard let self else { return }
                self.vectors.merge(fresh) { a, _ in a }
                self.current = found
            }
        }
    }

    nonisolated static func cosineDistance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 2 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        guard na > 0, nb > 0 else { return 2 }
        return 1 - dot / (na.squareRoot() * nb.squareRoot())
    }
}
