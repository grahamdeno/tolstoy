import Foundation

// 0.61.10: audiobooks added from folders get their author from the Audible export (by the ASIN in the file name,
// or the same title) and link by themselves with the one ebook, scan or paper book of the same title. Worked out on
// the phone; nothing is sent.

enum AutoLink {
    /// One audiobook and its only possible partner: same title (case, punctuation and subtitles aside), authors not
    /// in conflict, and no other book that could also be it. An ebook or scan wins over a book only on paper.
    static func pick(audio: (title: String, author: String?),
                     texts: [(id: UUID, title: String, author: String?, paper: Bool)]) -> UUID? {
        let fits = texts.filter { TitleMatch.same($0.title, audio.title) && AudibleMatcher.authorFits(audio.author, $0.author) }
        let readable = fits.filter { !$0.paper }
        if readable.count == 1 { return readable[0].id }
        if readable.isEmpty, fits.count == 1 { return fits[0].id }
        return nil
    }
}

extension Library {
    /// Fills in missing authors of audiobooks from the Audible export: the ASIN recorded when the book came from a
    /// backup or the folder first, otherwise the only Audible title with the same name. Returns how many were filled.
    @discardableResult
    func fillAudiobookAuthorsFromAudible() -> Int {
        guard let data = audible else { return 0 }
        let byASIN = Dictionary(data.titles.compactMap { t in t.asin.map { ($0.uppercased(), t) } }, uniquingKeysWith: { a, _ in a })
        var asinFor: [UUID: String] = [:]
        for (key, id) in store.loadSplitImports() where key.hasPrefix("asin:") { asinFor[id] = String(key.dropFirst(5)).uppercased() }
        var filled = 0
        for book in books where isAudio(book.id) && author(of: book.id) == nil {
            let byID = asinFor[book.id].flatMap { byASIN[$0] }
            let named = data.titles.filter { TitleMatch.same($0.title, book.title) && $0.author != nil }
            guard let name = byID?.author ?? (named.count == 1 ? named[0].author : nil), !name.isEmpty else { continue }
            setAuthor(name, for: book.id)
            filled += 1
        }
        return filled
    }

    /// Links unlinked audiobooks with their only matching ebook, scan or paper book. `among` limits it to some
    /// audiobooks. Returns the pairs made, for Undo.
    @discardableResult
    func autoLinkAudiobooks(among only: Set<UUID>? = nil, apply: Bool = true) -> [(audio: UUID, text: UUID)] {
        var made: [(audio: UUID, text: UUID)] = []
        var used = Set<UUID>()
        let audios = books.filter { isAudio($0.id) && pairedText(forAudio: $0.id) == nil && (only?.contains($0.id) ?? true) }
        guard !audios.isEmpty else { return [] }
        // Unlinked books by title key, worked out once (0.61.11), so each audiobook looks only at same-titled books.
        var byTitle: [String: [(id: UUID, title: String, author: String?, paper: Bool)]] = [:]
        for book in books where !isAudio(book.id) && pairedAudio(forText: book.id) == nil && kind(of: book) == .book {
            byTitle[TitleMatch.key(book.title), default: []].append((book.id, book.title, author(of: book.id), isPaperOnly(book.id)))
        }
        for audio in audios {
            let texts = (byTitle[TitleMatch.key(audio.title)] ?? []).filter { !used.contains($0.id) }
            guard !texts.isEmpty, let textID = AutoLink.pick(audio: (audio.title, author(of: audio.id)), texts: texts) else { continue }
            if !apply || pair(audio: audio.id, text: textID) {
                used.insert(textID)
                made.append((audio.id, textID))
            }
        }
        return made
    }

    func undoAutoLinks(_ made: [(audio: UUID, text: UUID)]) {
        for link in made where pairedText(forAudio: link.audio) == link.text { unpair(link.audio) }
    }
}
