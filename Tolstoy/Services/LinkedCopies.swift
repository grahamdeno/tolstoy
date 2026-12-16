import Foundation

/// The copies of one book the reader has: an audiobook, an ebook or scan, and a paper copy. They're linked through
/// pairing (audiobook and text) and "I have it in print", and shown together so they aren't taken for duplicates.
struct LinkedCopy: Identifiable, Equatable {
    enum Kind: Equatable { case audiobook, epub, scan, paper(PrintCopy.Format) }
    var id: String
    var bookID: UUID
    var kind: Kind

    var name: String {
        switch kind {
        case .audiobook: return "Audiobook"
        case .epub: return "EPUB"
        case .scan: return "Scanned PDF"
        case .paper(let f): return f.title
        }
    }

    var symbol: String {
        switch kind {
        case .audiobook: return "headphones"
        case .epub, .scan: return "book"
        case .paper: return "book.closed"
        }
    }
}

extension Library {
    /// Every copy linked to this book, audiobook first. One entry means nothing is linked.
    func linkedCopies(of bookID: UUID) -> [LinkedCopy] {
        let audio: UUID? = isAudio(bookID) ? bookID : pairedAudio(forText: bookID)
        let text: UUID? = isAudio(bookID) ? pairedText(forAudio: bookID) : bookID
        var out: [LinkedCopy] = []
        if let audio { out.append(LinkedCopy(id: "a-\(audio)", bookID: audio, kind: .audiobook)) }
        if let text, !isPaperOnly(text) {
            out.append(LinkedCopy(id: "t-\(text)", bookID: text, kind: isEPUB(text) ? .epub : .scan))
        }
        let paperHolder = [text, audio].compactMap { $0 }.first { printCopy($0) != nil }
        if let holder = paperHolder, let copy = printCopy(holder) {
            out.append(LinkedCopy(id: "p-\(holder)", bookID: holder, kind: .paper(copy.format)))
        }
        return out
    }

    /// An unlinked audiobook or ebook with the same title, ready to link with this one.
    func linkCandidate(for bookID: UUID) -> UUID? {
        guard let book = book(id: bookID), !isPaperOnly(bookID), partner(of: bookID) == nil else { return nil }
        let audio = isAudio(bookID)
        return books.first { other in
            other.id != bookID && isAudio(other.id) != audio && !isPaperOnly(other.id) && partner(of: other.id) == nil
                && kind(of: other) == .book && TitleMatch.same(other.title, book.title)
        }?.id
    }

    /// An audiobook already in the library, not linked to anything, that looks like this ebook's: the same title,
    /// or failing that a title alike (as "Notes from Underground" and "Notes From the Underground"). From 0.48.0.
    func audiobookYouHave(for textID: UUID) -> UUID? {
        guard let text = book(id: textID), !isAudio(textID), !isPaperOnly(textID), pairedAudio(forText: textID) == nil else { return nil }
        let free = books.filter { isAudio($0.id) && pairedText(forAudio: $0.id) == nil }
        // 0.64.1: never two books whose authors are both known and differ.
        let theirs = lastName(author(of: textID))
        let fits: (Book) -> Bool = { audio in
            guard let a = self.lastName(self.author(of: audio.id)), let b = theirs else { return true }
            return a == b
        }
        // 0.66.1 (design audit D-33): a merely similar title is offered only when both authors are known and agree.
        let agree: (Book) -> Bool = { audio in
            guard let a = self.lastName(self.author(of: audio.id)), let b = theirs else { return false }
            return a == b
        }
        return free.first { TitleMatch.same($0.title, text.title) && fits($0) }?.id
            ?? free.first { TitleMatch.similar($0.title, text.title) && agree($0) }?.id
    }

    private func lastName(_ name: String?) -> String? {
        guard let name, let last = name.split(whereSeparator: { $0 == " " || $0 == "," }).last else { return nil }
        let key = TitleMatch.key(String(last))
        return key.isEmpty ? nil : key
    }

    /// Links an audiobook and an ebook found by title.
    @discardableResult
    func link(_ a: UUID, _ b: UUID) -> Bool {
        isAudio(a) ? pair(audio: a, text: b) : pair(audio: b, text: a)
    }

    /// For the delete question: the other copies that stay, in words ("your EPUB and hardcover").
    /// A paper copy marked on the deleted book moves to its partner (see `delete`), so it stays too.
    func otherCopiesLine(deleting bookID: UUID) -> String? {
        let copies = linkedCopies(of: bookID)
        let movesPaper: Bool = !isPaperOnly(bookID) && partner(of: bookID) != nil
        let others = copies.filter { copy in
            copy.bookID != bookID || (copy.kind.isPaper && movesPaper)
        }
        guard !others.isEmpty else { return nil }
        let names: [String] = others.map { copy in
            switch copy.kind {
            case .epub, .scan: return copy.name
            default: return copy.name.lowercased()
            }
        }
        let list: String
        if names.count == 1 {
            list = names[0]
        } else {
            list = names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
        }
        let ending: String = others.count == 1 ? "That stays." : "They stay."
        return "It's linked to your \(list). \(ending)"
    }
}

extension LinkedCopy.Kind {
    var isPaper: Bool { if case .paper = self { return true } else { return false } }
}
