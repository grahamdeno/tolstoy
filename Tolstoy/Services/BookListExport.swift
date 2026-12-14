import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A plain-text list of the library's books, in three parts: ebooks with their paired audiobook, ebooks with no
/// audiobook, and audiobooks with no ebook. Made on the phone and shared only where the reader sends it.
/// Documents are left out, unless one is the ebook half of a pair.
enum BookListExport {
    struct Entry: Equatable {
        var title: String
        var author: String?
        var format: String   // "EPUB", "scanned PDF" or "audiobook"
        var isbns: [String] = []
    }

    struct Pair: Equatable {
        var ebook: Entry
        var audiobook: Entry
    }

    static func text(paired: [Pair], ebooksAlone: [Entry], audiobooksAlone: [Entry], documentsLeftOut: Int = 0,
                     date: Date = Date()) -> String {
        let byTitle: (Entry, Entry) -> Bool = { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let total = paired.count + ebooksAlone.count + audiobooksAlone.count
        var lines = [
            "Tolstoy book list, \(date.formatted(date: .long, time: .omitted))",
            "\(total) books: \(paired.count) with both an ebook and an audiobook, "
                + "\(ebooksAlone.count) ebooks without an audiobook, \(audiobooksAlone.count) audiobooks without an ebook.",
            "",
            "## Ebook and audiobook (\(paired.count))",
        ]
        for pair in paired.sorted(by: { byTitle($0.ebook, $1.ebook) }) {
            var line = "- " + describe(pair.ebook)
            if pair.audiobook.title.compare(pair.ebook.title, options: .caseInsensitive) != .orderedSame {
                line += "; audiobook: \(pair.audiobook.title)"
            }
            lines.append(line)
        }
        lines += ["", "## Ebooks without an audiobook (\(ebooksAlone.count))"]
        lines += ebooksAlone.sorted(by: byTitle).map { "- " + describe($0) }
        lines += ["", "## Audiobooks without an ebook (\(audiobooksAlone.count))"]
        lines += audiobooksAlone.sorted(by: byTitle).map { "- " + describe($0) }
        if documentsLeftOut > 0 {
            lines += ["", "\(documentsLeftOut) documents not listed."]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func describe(_ e: Entry) -> String {
        var s = e.title
        if let author = e.author, !author.isEmpty { s += " by \(author)" }
        var notes: [String] = []
        if e.format != "audiobook" { notes.append(e.format) }
        if !e.isbns.isEmpty { notes.append("ISBN " + e.isbns.prefix(3).joined(separator: " or ")) }
        if !notes.isEmpty { s += " (\(notes.joined(separator: ", ")))" }
        return s
    }
}

/// The list as a .txt file for the share sheet.
struct BookListFile: Transferable, Identifiable {
    let id = UUID()
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { Data($0.text.utf8) }
            .suggestedFileName("Tolstoy book list.txt")
    }
}

extension Library {
    /// Every book (not documents), sorted into the three parts of the list. ISBNs are read on the phone, off the
    /// main thread: from an EPUB's package, or from the first pages of a scanned book's text.
    func bookListText() async -> String {
        var sources: [UUID: (epub: URL?, pages: [String])] = [:]
        for book in books where kind(of: book) == .book && !isAudio(book.id) && !isPaperOnly(book.id) {
            sources[book.id] = isEPUB(book.id) ? (store.epubURL(for: book.id), [])
                : (nil, book.pages.prefix(12).compactMap(\.text))
        }
        let isbns: [UUID: [String]] = await Task.detached(priority: .userInitiated) {
            var found: [UUID: [String]] = [:]
            for (id, source) in sources {
                // An EPUB's own ISBN first; otherwise those printed in the first pages.
                let list = source.epub.flatMap(ISBNFinder.epubISBN).map { [$0] } ?? ISBNFinder.inText(source.pages)
                if !list.isEmpty { found[id] = list }
            }
            return found
        }.value
        func entry(_ book: Book) -> BookListExport.Entry {
            let paper = printCopy(book.id)
            var format = isAudio(book.id) ? "audiobook" : isEPUB(book.id) ? "EPUB" : "scanned PDF"
            if let paper {
                format = paper.paperOnly ? paper.format.rawValue : format + ", own the \(paper.format.rawValue)"
            }
            // The paper copy's own ISBN first: it's the edition on the shelf.
            let found = (paper?.isbn.map { [$0] } ?? []) + (isbns[book.id] ?? [])
            var seen = Set<String>()
            return .init(title: book.title, author: author(of: book.id), format: format, isbns: found.filter { seen.insert($0).inserted })
        }
        var paired: [BookListExport.Pair] = []
        var ebooks: [BookListExport.Entry] = []
        var audio: [BookListExport.Entry] = []
        // A pair is listed through its audiobook; an ebook whose audiobook is a document is listed on its own.
        let listedAudio: (UUID) -> Bool = { id in self.book(id: id).map { self.kind(of: $0) == .book } ?? false }
        var documents = 0
        for book in books {
            if isAudio(book.id) {
                guard kind(of: book) == .book else { documents += 1; continue }
                if let textID = pairedText(forAudio: book.id), let text = self.book(id: textID) {
                    paired.append(.init(ebook: entry(text), audiobook: entry(book)))
                } else {
                    audio.append(entry(book))
                }
            } else if let audioID = pairedAudio(forText: book.id), listedAudio(audioID) {
                continue
            } else if kind(of: book) == .book {
                ebooks.append(entry(book))
            } else {
                documents += 1
            }
        }
        return BookListExport.text(paired: paired, ebooksAlone: ebooks, audiobooksAlone: audio,
                                   documentsLeftOut: documents)
    }
}
