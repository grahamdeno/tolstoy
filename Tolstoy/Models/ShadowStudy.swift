import Foundation

/// Shadow study: before reading, go chapter by chapter, guess what each is about from its title,
/// and get feedback on the guess. Kept with the book as preview.json.
struct ShadowStudy: Codable, Equatable {
    enum Status: String, Codable { case offered, declined, inProgress, done }

    struct Entry: Codable, Equatable {
        var chapter: Int
        var title: String
        var guess: String
        var feedback: String?
        var skipped = false
    }

    var status: Status = .offered
    var chapters: [String] = []
    var entries: [Entry] = []

    /// The next chapter without an answer, or nil when every chapter has one.
    var nextChapter: Int? {
        let answered = Set(entries.map(\.chapter))
        return chapters.indices.first { !answered.contains($0) }
    }
}

enum ChapterTitles {
    /// For EPUBs: each chapter's first line when it reads like a heading, otherwise "Chapter n".
    static func fromChapters(_ book: Book) -> [String] {
        book.pages.enumerated().map { i, page in
            let first = page.text.map { TextChunker.chunks(from: $0) }?.first { FigureMarkup.token(in: $0) == nil }
            if let first, first.count <= 120 { return first }
            return "Chapter \(i + 1)"
        }
    }

    /// Pulls a JSON array of strings out of a model reply, tolerating text around it.
    static func parseList(_ reply: String) -> [String] {
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
