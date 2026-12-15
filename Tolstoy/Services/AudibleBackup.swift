import Foundation

/// Audible books of the reader's own that aren't in Tolstoy as audiobook files yet (0.61.3), so they know to back
/// them up and bring them in. Worked out on the phone from the imported export and the library; nothing is sent.
enum AudibleBackup {
    /// Kept books from the export (bought or an Audible Original, active, an audiobook, not returned) with no matching
    /// audiobook in the library: by ASIN in a backup's file name first, then by title and author.
    static func missing(titles: [AudibleData.Title], audiobooks: [(title: String, author: String?)],
                        importedASINs: Set<String>) -> [AudibleData.Title] {
        titles.filter { t in
            guard t.keeps == true, t.returned != true else { return false }
            if let asin = t.asin?.uppercased(), importedASINs.contains(asin) { return false }
            return !audiobooks.contains { book in
                (TitleMatch.same(book.title, t.title) || TitleMatch.similar(book.title, t.title) && t.author != nil && book.author != nil)
                    && AudibleMatcher.authorFits(t.author, book.author)
            }
        }
        .sorted { ($0.bought ?? .distantPast) > ($1.bought ?? .distantPast) }
    }

    /// ASINs read from the keys of books added from backup folders (Audible's ten-character IDs, such as B002V1OHIW).
    static func asins(in keys: some Sequence<String>) -> Set<String> {
        guard let pattern = try? NSRegularExpression(pattern: #"(?<![0-9A-Z])(B0[0-9A-Z]{8}|[0-9]{9}[0-9X])(?![0-9A-Z])"#) else { return [] }
        var found = Set<String>()
        for key in keys {
            let upper = key.uppercased()
            let range = NSRange(upper.startIndex..., in: upper)
            for match in pattern.matches(in: upper, range: range) {
                if let r = Range(match.range(at: 1), in: upper) { found.insert(String(upper[r])) }
            }
        }
        return found
    }
}

extension Library {
    /// Audible books not backed up into Tolstoy yet, newest bought first.
    var audibleNotBackedUp: [AudibleData.Title] {
        guard let data = audible else { return [] }
        let audiobooks = books.filter { isAudio($0.id) }.map { (title: $0.title, author: author(of: $0.id)) }
        return AudibleBackup.missing(titles: data.titles, audiobooks: audiobooks,
                                     importedASINs: AudibleBackup.asins(in: store.loadSplitImports().keys))
    }
}
