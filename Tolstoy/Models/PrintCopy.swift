import Foundation

/// A paper copy the reader owns: a hardcover or paperback. Kept in `Books/print.json` by book id, beside the book
/// (no change to `Book`). A book that exists only on paper has no file; its `Book` has no pages.
struct PrintCopy: Codable, Equatable {
    enum Format: String, Codable, CaseIterable, Identifiable {
        case hardcover, paperback
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    var format: Format = .hardcover
    var isbn: String?
    /// Printed pages in the book, when known.
    var pages: Int?
    /// The last printed page reached.
    var page: Int?
    /// True for a book added from paper, with no file behind it.
    var paperOnly = false
    /// When the print timer was started, while it runs.
    var timerStart: Date?

    enum CodingKeys: String, CodingKey { case format, isbn, pages, page, paperOnly, timerStart }

    init(format: Format = .hardcover, isbn: String? = nil, pages: Int? = nil, page: Int? = nil, paperOnly: Bool = false) {
        self.format = format; self.isbn = isbn; self.pages = pages; self.page = page; self.paperOnly = paperOnly
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = (try? c.decodeIfPresent(Format.self, forKey: .format)) ?? .hardcover
        isbn = try c.decodeIfPresent(String.self, forKey: .isbn)
        pages = try c.decodeIfPresent(Int.self, forKey: .pages)
        page = try c.decodeIfPresent(Int.self, forKey: .page)
        paperOnly = try c.decodeIfPresent(Bool.self, forKey: .paperOnly) ?? false
        timerStart = try c.decodeIfPresent(Date.self, forKey: .timerStart)
    }

    /// How far through, from the printed page, when both are known.
    var fraction: Double? {
        guard let page, let pages, pages > 0 else { return nil }
        return min(1, max(0, Double(page) / Double(pages)))
    }
}
