import Foundation

/// A named shelf in the library. Each book sits on at most one shelf.
/// Stored in <root>/shelves.json, separate from the books, so book files never change.
struct Shelf: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var bookIDs: [UUID] = []
}

/// One section of the library list: a shelf, or the books on no shelf.
struct ShelfSection: Identifiable, Equatable {
    var shelfID: UUID?
    var title: String?
    var books: [Book]

    var id: String { shelfID?.uuidString ?? "unshelved" }

    /// Shelves in their order (books in shelf order, missing books dropped), then "Not on a shelf".
    /// With no shelves at all, one untitled section holds every book, so the library looks as before.
    static func sections(books: [Book], shelves: [Shelf]) -> [ShelfSection] {
        guard !shelves.isEmpty else { return [ShelfSection(shelfID: nil, title: nil, books: books)] }
        let byID = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
        var shelved = Set<UUID>()
        var result: [ShelfSection] = []
        for shelf in shelves {
            let onShelf = shelf.bookIDs.compactMap { byID[$0] }
            onShelf.forEach { shelved.insert($0.id) }
            result.append(ShelfSection(shelfID: shelf.id, title: shelf.name, books: onShelf))
        }
        let rest = books.filter { !shelved.contains($0.id) }
        if !rest.isEmpty {
            result.append(ShelfSection(shelfID: nil, title: "Not on a shelf", books: rest))
        }
        return result
    }
}
