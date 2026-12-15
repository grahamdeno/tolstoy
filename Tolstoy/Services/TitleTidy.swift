import Foundation

/// Titles that look like file names ("confessions-tolstoy.pdf") and a cleaner one to suggest (from 0.51.0).
/// Worked out on the phone. Renaming changes only the title shown and used for matching; every link, note,
/// place and shelf is tied to the book's id, so nothing else changes.
enum TitleTidy {
    static let extensions = ["pdf", "epub", "m4b", "mp3", "m4a", "aac", "mp4", "zip"]
    private static let small: Set<String> = ["a", "an", "and", "as", "at", "but", "by", "for", "from", "in", "into",
                                              "of", "on", "or", "the", "to", "with"]

    static func looksLikeFileName(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespaces)
        let lower = t.lowercased()
        if extensions.contains(where: { lower.hasSuffix("." + $0) }) { return true }
        if t.contains("_") { return true }
        // Words joined by dashes with no spaces, as in "confessions-tolstoy".
        if !t.contains(" "), t.contains("-"), t.count > 6 { return true }
        return false
    }

    /// A readable title: the extension dropped, dashes and underscores as spaces, a trailing "(1)" or "copy" dropped,
    /// and title case when it was all one case.
    static func suggestion(for title: String) -> String {
        var t = title.trimmingCharacters(in: .whitespaces)
        let lower = t.lowercased()
        for ext in extensions where lower.hasSuffix("." + ext) { t = String(t.dropLast(ext.count + 1)) }
        t = t.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        t = t.replacingOccurrences(of: #"\s*\(\d+\)$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+copy$"#, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let oneCase = t == t.lowercased() || t == t.uppercased()
        guard oneCase else { return t }
        let words = t.lowercased().split(separator: " ").map(String.init)
        return words.enumerated().map { i, w in
            (i > 0 && small.contains(w)) ? w : w.prefix(1).uppercased() + w.dropFirst()
        }.joined(separator: " ")
    }
}

extension Library {
    /// Books (not paper-only) whose titles look like file names, with a suggested title for each.
    var titlesToTidy: [(book: Book, suggestion: String)] {
        books.compactMap { book in
            guard TitleTidy.looksLikeFileName(book.title) else { return nil }
            let suggestion = TitleTidy.suggestion(for: book.title)
            return suggestion.isEmpty || suggestion == book.title ? nil : (book, suggestion)
        }
        .sorted { $0.book.title.localizedStandardCompare($1.book.title) == .orderedAscending }
    }

    /// Renames a book and, when asked, its linked audiobook or ebook too, so they keep matching.
    /// Returns the old titles for Undo.
    @discardableResult
    func renameWithCopies(_ bookID: UUID, to title: String, alsoPartner: Bool) -> [UUID: String] {
        var old: [UUID: String] = [:]
        let ids = [bookID] + (alsoPartner ? [partner(of: bookID)].compactMap { $0 } : [])
        for id in ids {
            guard let book = book(id: id) else { continue }
            old[id] = book.title
            rename(bookID: id, to: title)
        }
        return old
    }

    func undoRenames(_ old: [UUID: String]) {
        for (id, title) in old { rename(bookID: id, to: title) }
    }
}
