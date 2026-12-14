import Foundation
import UIKit

/// Makes an audiobook of a text book with a Google voice: one MP3 per chapter, made in order and kept on the phone
/// (Application Support, not backed up), then added as an audiobook linked to the book. Every piece is saved as it
/// arrives, so nothing already paid for is asked for again after a stop, a failure or a lost connection. Work is
/// kept per voice, so changing the voice starts fresh rather than mixing narrators.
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

    /// The book's chapters as text to speak (figure captions read as captions), and how many pages have no text yet.
    static func parts(of book: Book, sections: [BookSection]) -> (parts: [Part], missingPages: Int) {
        let ranges = sections.isEmpty ? [BookSection(title: book.title, pages: 0...max(0, book.pageCount - 1))] : sections
        var missing = 0
        var parts: [Part] = []
        for section in ranges {
            var texts: [String] = []
            for i in section.pages where i < book.pages.count {
                if let t = book.pages[i].text { texts.append(FigureMarkup.plainText(t)) } else { missing += 1 }
            }
            let text = texts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { parts.append(Part(title: section.title, text: text)) }
        }
        return (parts, missing)
    }

    /// Characters the whole book would send, counted as Google counts.
    static func characters(in parts: [Part]) -> Int { parts.reduce(0) { $0 + GoogleVoice.size($1.text) } }

    private static func safe(_ s: String, max: Int) -> String {
        let cleaned: String = s.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
        return String(cleaned.prefix(max)).trimmingCharacters(in: .whitespaces)
    }

    /// Work for one book in one voice.
    private static func workFolder(for bookID: UUID, voice: GoogleVoice.Voice) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("GoogleVoice/\(bookID.uuidString)/\(voice.name)", isDirectory: true)
    }

    private static func chapterName(_ index: Int, _ title: String) -> String {
        let number: String = String(format: "%03d", index + 1)
        let name: String = safe(title, max: 60)
        return "\(number) \(name).mp3"
    }

    func start(bookID: UUID, voice: GoogleVoice.Voice, library: Library) {
        guard task == nil, let book = library.book(id: bookID) else { return }
        let parts = Self.parts(of: book, sections: library.sections(for: bookID)).parts
        guard !parts.isEmpty else { problem = "This book has no text yet. Convert it first."; return }
        problem = nil
        finished = nil
        let work = Self.workFolder(for: bookID, voice: voice)
        let chapters = work.appendingPathComponent(Self.safe(book.title, max: 80), isDirectory: true)
        job = Job(bookID: bookID, done: 0, total: parts.count, chapter: parts[0].title)
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            defer { task = nil; UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: chapters, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var folder = work
                try? folder.setResourceValues(values)
                for (i, part) in parts.enumerated() {
                    try Task.checkCancellation()
                    job?.chapter = part.title
                    let file = chapters.appendingPathComponent(Self.chapterName(i, part.title))
                    if !fm.fileExists(atPath: file.path) {
                        // Each piece is saved as it comes back; only missing pieces are asked for.
                        let pieces = GoogleVoice.pieces(part.text)
                        var audio = Data()
                        for (j, piece) in pieces.enumerated() {
                            try Task.checkCancellation()
                            let pieceFile = work.appendingPathComponent(String(format: "%03d-%03d.part", i, j))
                            if let saved = try? Data(contentsOf: pieceFile) {
                                audio.append(saved)
                            } else {
                                let data = try await GoogleVoice.speakPiece(piece, voice: voice)
                                try data.write(to: pieceFile, options: .atomic)
                                audio.append(data)
                            }
                        }
                        try audio.write(to: file, options: .atomic)
                        for j in pieces.indices {
                            try? fm.removeItem(at: work.appendingPathComponent(String(format: "%03d-%03d.part", i, j)))
                        }
                    }
                    job?.done = i + 1
                }
                let made = try await library.importFile(from: chapters)
                // A single chapter is imported as a file, so its title would be the file name: use the book's.
                library.rename(bookID: made.id, to: book.title)
                library.pair(audio: made.id, text: bookID)
                library.markMadeAudio(made.id)
                if let author = library.author(of: bookID) { library.setAuthor(author, for: made.id) }
                try? fm.removeItem(at: work.deletingLastPathComponent())
                finished = made.id
                job = nil
                Haptics.success()
            } catch is CancellationError {
                job = nil
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "Something went wrong. Try again; what's been made is kept."
                job = nil
            }
        }
    }

    func stop() { task?.cancel() }

    /// Chatterbox was removed in 0.41.0: free the space its model took on phones that downloaded it (about 1.3 GB).
    static func removeOldChatterbox() {
        let key = "chatterboxRemoved"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        UserDefaults.standard.removeObject(forKey: "chatterboxDownloaded")
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("qwen3-speech")
        let folders = ["models/aufklarer/Chatterbox-Multilingual-MLX-fp16", "models/mlx-community/S3TokenizerV2",
                       "aufklarer_Chatterbox-Multilingual-MLX-fp16", "mlx-community_S3TokenizerV2"]
        for folder in folders { try? FileManager.default.removeItem(at: base.appendingPathComponent(folder)) }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("chatterbox-s3-tokenizer"))
    }
}
