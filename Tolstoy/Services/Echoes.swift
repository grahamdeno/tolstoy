import Foundation
import NaturalLanguage

/// Echoes: your books talk to each other. While you listen, the passage is compared with the highlights and saved
/// moments in your other books, using Apple's sentence embedding (the model is part of iOS; the app sends nothing).
/// Only strong matches are shown, and never as a sound or an interruption.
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
    /// Up to three strong echoes for the passage, strongest first (Lens swipes through them).
    private(set) var matches: [Echo] = []
    /// Below this cosine distance a match counts as strong.
    static let threshold = 0.55

    private var vectors: [UUID: [Double]] = [:]
    private var lastPassage = ""
    private var work: Task<Void, Never>?

    /// Part of iOS for English and a few other languages; nil (and so no echoes) for the rest. Loaded once per language.
    nonisolated static func embedding(for text: String) -> NLEmbedding? {
        let language = NLLanguageRecognizer.dominantLanguage(for: text) ?? .english
        modelLock.lock(); defer { modelLock.unlock() }
        if let model = models[language] { return model }
        let model = NLEmbedding.sentenceEmbedding(for: language)
        models[language] = model
        return model
    }
    private nonisolated(unsafe) static var models: [NLLanguage: NLEmbedding?] = [:]
    private nonisolated static let modelLock = NSLock()
    private nonisolated static let useLock = NSLock()

    nonisolated static func vector(_ model: NLEmbedding, _ text: String) -> [Double]? {
        useLock.lock(); defer { useLock.unlock() }
        return model.vector(for: text)
    }

    func update(passage: String?, bookID: UUID?, library: Library) {
        guard passage != lastPassage else { return }
        // A new passage: the old echo no longer applies.
        current = nil
        matches = []
        lastPassage = passage ?? ""
        guard let passage, let bookID, passage.count >= 80 else { return }
        let candidates: [(UUID, String, ReadingNote)] = library.books
            .filter { $0.id != bookID }
            .flatMap { book in library.notes(for: book.id).filter { $0.text.count >= 40 }.map { (book.id, book.title, $0) } }
        guard !candidates.isEmpty else { current = nil; return }
        let known = vectors
        work?.cancel()
        work = Task.detached(priority: .utility) { [weak self] in
            guard let embedding = Echoes.embedding(for: passage), let here = Echoes.vector(embedding, passage) else { return }
            var found: [Echo] = []
            var fresh: [UUID: [Double]] = [:]
            for (book, title, note) in candidates {
                // Cancelled by the next paragraph: keep the vectors worked out so far, so the next pass is quicker.
                if Task.isCancelled { break }
                // One pass at a time uses the shared model.
                guard let v = known[note.id] ?? Echoes.vector(embedding, note.text) else { continue }
                fresh[note.id] = v
                let d = Echoes.cosineDistance(here, v)
                if d < Echoes.threshold { found.append(Echo(bookID: book, bookTitle: title, note: note, distance: d)) }
            }
            let top = Array(found.sorted { $0.distance < $1.distance }.prefix(3))
            let cancelled = Task.isCancelled
            await MainActor.run {
                guard let self else { return }
                self.vectors.merge(fresh) { a, _ in a }
                if !cancelled {
                    self.matches = top
                    self.current = top.first
                }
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
