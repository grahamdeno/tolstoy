import Foundation

/// Makes an audiobook of a text book with a Google voice: one MP3 per chapter, made in order and kept on the phone,
/// then added as an audiobook linked to the book. A finished chapter is never made (or paid for) twice: an
/// interrupted run picks up at the next chapter.
@MainActor
@Observable
final class AudiobookMaker {
    static let shared = AudiobookMaker()

    struct Job: Equatable {
        var bookID: UUID
        var done: Int
        var total: Int
        var chapter: String
    }

    private(set) var job: Job?
    private(set) var problem: String?
    private(set) var finished: UUID?
    private var task: Task<Void, Never>?

    struct Part { var title: String; var text: String }

    /// The book's chapters as text to speak (figure captions read as captions).
    static func parts(of book: Book, sections: [BookSection]) -> [Part] {
        let ranges = sections.isEmpty ? [BookSection(title: book.title, pages: 0...max(0, book.pageCount - 1))] : sections
        return ranges.compactMap { section in
            let text = section.pages.compactMap { i -> String? in
                guard i < book.pages.count, let t = book.pages[i].text else { return nil }
                return FigureMarkup.plainText(t)
            }.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Part(title: section.title, text: text)
        }
    }

    /// Characters the whole book would send.
    static func characters(in parts: [Part]) -> Int { parts.reduce(0) { $0 + $1.text.count } }

    private static func folder(for bookID: UUID, title: String) -> URL {
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GoogleVoice/\(bookID.uuidString)/\(safe.prefix(80))", isDirectory: true)
    }

    private static func fileName(_ index: Int, _ title: String) -> String {
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
        return String(format: "%03d ", index + 1) + safe.prefix(60) + ".mp3"
    }

    func start(bookID: UUID, voice: GoogleVoice.Voice, library: Library) {
        guard task == nil, let book = library.book(id: bookID) else { return }
        let parts = Self.parts(of: book, sections: library.sections(for: bookID))
        guard !parts.isEmpty else { problem = "This book has no text yet. Convert it first."; return }
        problem = nil
        finished = nil
        let folder = Self.folder(for: bookID, title: book.title)
        job = Job(bookID: bookID, done: 0, total: parts.count, chapter: parts[0].title)
        task = Task {
            defer { task = nil }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for (i, part) in parts.enumerated() {
                    try Task.checkCancellation()
                    job?.chapter = part.title
                    let file = folder.appendingPathComponent(Self.fileName(i, part.title))
                    if !FileManager.default.fileExists(atPath: file.path) {
                        let audio = try await GoogleVoice.speak(part.text, voice: voice)
                        try audio.write(to: file, options: .atomic)
                    }
                    job?.done = i + 1
                }
                let made = try await library.importFile(from: folder)
                library.pair(audio: made.id, text: bookID)
                if let author = library.author(of: bookID) { library.setAuthor(author, for: made.id) }
                try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
                finished = made.id
                job = nil
                Haptics.success()
            } catch is CancellationError {
                job = nil
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "Something went wrong. Try again; finished chapters are kept."
                job = nil
            }
        }
    }

    func stop() { task?.cancel() }
}
