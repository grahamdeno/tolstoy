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
    /// The want-to-read list, in the reader's order.
    case mostWanted
    /// Books marked finished.
    case finished
    /// Everything on Now reading, last opened first, in any format (0.61.3). Worked out by the Library.
    case readingNow

    static func items(_ books: [Book], filter: LibraryFilter, shelves: [Shelf], kindOf: (Book) -> LibraryKind,
                      wants: [UUID: Int] = [:], finished: Set<UUID> = []) -> [Book] {
        switch filter {
        case .all:
            return books
        case .finished:
            return books.filter { finished.contains($0.id) }
        case .readingNow:
            return []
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
    /// The reader, opened straight from the home screen's player.
    case reader(UUID)
}

/// How a list of books is ordered. Want-to-read order is the default.
enum LibrarySort: String, CaseIterable, Identifiable {
    case mostWanted, recentlyAdded, title

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mostWanted: return "Reading order"
        case .recentlyAdded: return "Recently added"
        case .title: return "Title"
        }
    }

    /// Want to read: the reader's order first (highest score), then the rest newest first. Books come in newest-first order already.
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

/// The want-to-read list: an ordered list of book ids, first is wanted most.
/// Ranking only ever compares a book with the one just above it.
enum WantList {
    /// Higher is wanted more, so sorts that put the highest first keep the reader's order.
    static func scores(_ order: [UUID]) -> [UUID: Int] {
        var result: [UUID: Int] = [:]
        for (i, id) in order.enumerated() { result[id] = order.count - i }
        return result
    }

    /// The first order from the old "+" counts: most plussed first, ties in library order (newest first).
    static func seed(fromCounts counts: [UUID: Int], books: [Book]) -> [UUID] {
        books.enumerated()
            .filter { (counts[$0.element.id] ?? 0) > 0 }
            .sorted { a, b in
                let ca = counts[a.element.id] ?? 0, cb = counts[b.element.id] ?? 0
                return ca != cb ? ca > cb : a.offset < b.offset
            }
            .map(\.element.id)
    }

    static func above(_ id: UUID, in order: [UUID]) -> UUID? {
        guard let i = order.firstIndex(of: id), i > 0 else { return nil }
        return order[i - 1]
    }

    static func below(_ id: UUID, in order: [UUID]) -> UUID? {
        guard let i = order.firstIndex(of: id), i + 1 < order.count else { return nil }
        return order[i + 1]
    }

    /// The order with two books' places swapped. Nil when either isn't listed.
    static func swapping(_ a: UUID, _ b: UUID, in order: [UUID]) -> [UUID]? {
        guard let i = order.firstIndex(of: a), let j = order.firstIndex(of: b) else { return nil }
        var result = order
        result.swapAt(i, j)
        return result
    }

    /// Where new books go in the reading order (0.67.0), chosen once per add or batch.
    enum Placement: String, CaseIterable, Sendable {
        case next, middle, last
        var title: String {
            switch self {
            case .next: return "Read next"
            case .middle: return "Somewhere in the middle"
            case .last: return "Read last"
            }
        }
    }

    /// The saved order with `moving` taken out and put back together: at the top, halfway down the books still
    /// shown, or after the last book still shown. Ids in `order` that aren't shown (finished, or didn't load) keep
    /// their relative places.
    static func placing(_ moving: [UUID], at placement: Placement, in order: [UUID], shown: Set<UUID>) -> [UUID] {
        let movingSet = Set(moving)
        var rest = order.filter { !movingSet.contains($0) }
        let restShown = rest.filter { shown.contains($0) }
        let index: Int
        switch placement {
        case .next:
            index = 0
        case .last:
            index = (rest.lastIndex { shown.contains($0) } ?? -1) + 1
        case .middle:
            // Halfway down the shown books (rounded down), placed just before that book in the saved order.
            let half = restShown.count / 2
            if half < restShown.count, let i = rest.firstIndex(of: restShown[half]) {
                index = i
            } else {
                index = (rest.lastIndex { shown.contains($0) } ?? -1) + 1
            }
        }
        rest.insert(contentsOf: moving, at: index)
        return rest
    }

    /// The order with this book swapped with the one above it. Nil at the top or when it isn't listed.
    static func movingUp(_ id: UUID, in order: [UUID]) -> [UUID]? {
        guard let i = order.firstIndex(of: id), i > 0 else { return nil }
        var result = order
        result.swapAt(i, i - 1)
        return result
    }
}
