import Foundation

/// Reads and writes books on disk. One folder per book:
///   <root>/<book id>/book.json   metadata, page text, reading position
///   <root>/<book id>/source.pdf  the original PDF
/// Everything stays on the phone.
struct BookStore {
    let root: URL

    static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Books", isDirectory: true)
    }

    func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func pdfURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("source.pdf")
    }

    func jsonURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("book.json")
    }

    /// Pictures cropped from pages: <root>/<book id>/figures/<figure id>.jpg
    func figuresFolder(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("figures", isDirectory: true)
    }

    func figureURL(bookID: UUID, figureID: String) -> URL {
        figuresFolder(for: bookID).appendingPathComponent("\(figureID).jpg")
    }

    func saveFigure(_ jpeg: Data, bookID: UUID) throws -> String {
        try FileManager.default.createDirectory(at: figuresFolder(for: bookID), withIntermediateDirectories: true)
        let id = UUID().uuidString
        try jpeg.write(to: figureURL(bookID: bookID, figureID: id), options: [.atomic])
        return id
    }

    func deleteFigures(bookID: UUID) {
        try? FileManager.default.removeItem(at: figuresFolder(for: bookID))
    }

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func save(_ book: Book) throws {
        try FileManager.default.createDirectory(at: folder(for: book.id), withIntermediateDirectories: true)
        let data = try encoder.encode(book)
        try data.write(to: jsonURL(for: book.id), options: [.atomic])
    }

    // MARK: Shelves

    var shelvesURL: URL { root.appendingPathComponent("shelves.json") }

    /// Loads shelves. A damaged file is set aside as shelves.damaged.json (never deleted) and shelves start empty.
    func loadShelves() -> [Shelf] {
        guard let data = try? Data(contentsOf: shelvesURL) else { return [] }
        if let shelves = try? decoder.decode([Shelf].self, from: data) { return shelves }
        let aside = root.appendingPathComponent("shelves.damaged.json")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: shelvesURL, to: aside)
        return []
    }

    // MARK: Kinds (book or document)

    var kindsURL: URL { root.appendingPathComponent("kinds.json") }

    /// Loads kind overrides. A damaged file is set aside as kinds.damaged.json (never deleted).
    func loadKinds() -> [UUID: LibraryKind] {
        guard let data = try? Data(contentsOf: kindsURL) else { return [:] }
        guard let raw = try? decoder.decode([String: LibraryKind].self, from: data) else {
            let aside = root.appendingPathComponent("kinds.damaged.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: kindsURL, to: aside)
            return [:]
        }
        var result: [UUID: LibraryKind] = [:]
        for (key, kind) in raw { if let id = UUID(uuidString: key) { result[id] = kind } }
        return result
    }

    func saveKinds(_ kinds: [UUID: LibraryKind]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: kinds.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: kindsURL, options: [.atomic])
    }

    func saveShelves(_ shelves: [Shelf]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(shelves).write(to: shelvesURL, options: [.atomic])
    }

    /// Loads every readable book. A damaged book.json is skipped, never deleted.
    func loadAll() -> [Book] {
        guard let folders = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        return folders.compactMap { folder in
            let url = folder.appendingPathComponent("book.json")
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(Book.self, from: data)
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    /// Copies the PDF into the book's folder.
    func storePDF(from source: URL, for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        let dest = pdfURL(for: id)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: source, to: dest)
    }

    func delete(id: UUID) throws {
        let folder = folder(for: id)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }
}
