import Foundation

/// Where the listener left off: a page and a paragraph-sized chunk on that page.
struct ReadingPosition: Codable, Hashable {
    var page: Int
    var chunk: Int

    static let start = ReadingPosition(page: 0, chunk: 0)
}

/// The text for one PDF page. `text == nil` means the page has not been converted yet.
struct PageText: Codable, Hashable {
    var index: Int
    var text: String?
    var failedAttempts: Int = 0
}

struct Book: Codable, Identifiable, Hashable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = Book.currentSchemaVersion
    var id: UUID
    var title: String
    var createdAt: Date
    var pages: [PageText]
    var position: ReadingPosition = .start

    init(id: UUID = UUID(), title: String, pageCount: Int, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.pages = (0..<pageCount).map { PageText(index: $0, text: nil) }
    }

    var pageCount: Int { pages.count }
    var convertedCount: Int { pages.filter { $0.text != nil }.count }
    var isFullyConverted: Bool { convertedCount == pageCount }

    /// Index of the first page that still needs converting, if any.
    var nextPageToConvert: Int? { pages.first(where: { $0.text == nil })?.index }

    /// All converted text, in page order, for export.
    var fullText: String {
        pages.compactMap { $0.text }
            .filter { !$0.isEmpty }
            .map(FigureMarkup.plainText)
            .joined(separator: "\n\n")
    }

    var statusLine: String {
        if isFullyConverted { return "\(pageCount) pages, ready" }
        return "\(convertedCount) of \(pageCount) pages converted"
    }
}
