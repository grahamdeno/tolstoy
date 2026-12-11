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
    /// Books plussed at least once, most wanted first.
    case mostWanted

    static func items(_ books: [Book], filter: LibraryFilter, shelves: [Shelf], kindOf: (Book) -> LibraryKind,
                      wants: [UUID: Int] = [:]) -> [Book] {
        switch filter {
        case .all:
            return books
        case .mostWanted:
            return LibrarySort.sorted(books.filter { (wants[$0.id] ?? 0) > 0 }, by: .mostWanted, wants: wants)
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

/// How a list of books is ordered. Most wanted is the default.
enum LibrarySort: String, CaseIterable, Identifiable {
    case mostWanted, recentlyAdded, title

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mostWanted: return "Most wanted"
        case .recentlyAdded: return "Recently added"
        case .title: return "Title"
        }
    }

    /// Most wanted: highest count first, ties newest first. Books come in newest-first order already.
    static func sorted(_ books: [Book], by sort: LibrarySort, wants: [UUID: Int]) -> [Book] {
        switch sort {
        case .recentlyAdded:
            return books.sorted { $0.createdAt > $1.createdAt }
        case .title:
            return books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .mostWanted:
            return books.enumerated().sorted { a, b in
                let wa = wants[a.element.id] ?? 0, wb = wants[b.element.id] ?? 0
                return wa != wb ? wa > wb : a.offset < b.offset
            }.map(\.element)
        }
    }
}
