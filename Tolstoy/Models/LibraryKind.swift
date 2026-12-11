import Foundation

/// What an item in the library is. Stored overrides live in Books/kinds.json; anything not set there is guessed.
enum LibraryKind: String, Codable, CaseIterable, Identifiable {
    case book
    case document

    var id: String { rawValue }

    var title: String { self == .book ? "Book" : "Document" }
    var pluralTitle: String { self == .book ? "Books" : "Documents" }
    var systemImage: String { self == .book ? "book.closed" : "doc.text" }

    /// Long scans are usually books; short ones are papers, manuals, letters and articles.
    static let bookPageThreshold = 50

    static func guess(pageCount: Int) -> LibraryKind {
        pageCount >= bookPageThreshold ? .book : .document
    }
}

/// Which part of the library a grid shows.
enum LibraryFilter: Hashable {
    case all
    case kind(LibraryKind)
    case shelf(UUID)

    static func items(_ books: [Book], filter: LibraryFilter, shelves: [Shelf], kindOf: (Book) -> LibraryKind) -> [Book] {
        switch filter {
        case .all:
            return books
        case .kind(let kind):
            return books.filter { kindOf($0) == kind }
        case .shelf(let id):
            guard let shelf = shelves.first(where: { $0.id == id }) else { return [] }
            let byID = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
            return shelf.bookIDs.compactMap { byID[$0] }
        }
    }
}

/// Places the library can open.
enum LibraryRoute: Hashable {
    case book(UUID)
    case collection(LibraryFilter)
}
