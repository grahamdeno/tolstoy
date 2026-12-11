import Foundation
import Observation
import PDFKit

enum LibraryError: LocalizedError {
    case unreadablePDF
    case emptyPDF

    var errorDescription: String? {
        switch self {
        case .unreadablePDF: return "That file couldn't be opened as a PDF."
        case .emptyPDF: return "That PDF has no pages."
        }
    }
}

@MainActor
@Observable
final class Library {
    private(set) var books: [Book] = []
    let store: BookStore

    init(store: BookStore = BookStore(root: BookStore.defaultRoot())) {
        self.store = store
        books = store.loadAll()
    }

    func book(id: UUID) -> Book? {
        books.first { $0.id == id }
    }

    /// Imports a PDF picked from Files. Handles security-scoped URLs.
    @discardableResult
    func importPDF(from url: URL) throws -> Book {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let document = PDFDocument(url: url) else { throw LibraryError.unreadablePDF }
        guard document.pageCount > 0 else { throw LibraryError.emptyPDF }

        let title = Library.title(for: document, fallbackURL: url)
        let book = Book(title: title, pageCount: document.pageCount)
        try store.storePDF(from: url, for: book.id)
        try store.save(book)
        books.insert(book, at: 0)
        return book
    }

    static func title(for document: PDFDocument, fallbackURL: URL) -> String {
        if let t = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String {
            let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return fallbackURL.deletingPathExtension().lastPathComponent
    }

    func setPageText(bookID: UUID, index: Int, text: String) {
        mutate(bookID) { book in
            guard book.pages.indices.contains(index) else { return }
            book.pages[index].text = text
        }
    }

    func markPageFailed(bookID: UUID, index: Int) {
        mutate(bookID) { book in
            guard book.pages.indices.contains(index) else { return }
            book.pages[index].failedAttempts += 1
        }
    }

    func setPosition(bookID: UUID, position: ReadingPosition) {
        mutate(bookID) { $0.position = position }
    }

    func rename(bookID: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutate(bookID) { $0.title = trimmed }
    }

    func delete(bookID: UUID) {
        try? store.delete(id: bookID)
        books.removeAll { $0.id == bookID }
    }

    func pdfURL(for bookID: UUID) -> URL {
        store.pdfURL(for: bookID)
    }

    func figureURL(bookID: UUID, figureID: String) -> URL {
        store.figureURL(bookID: bookID, figureID: figureID)
    }

    func saveFigure(_ jpeg: Data, bookID: UUID) -> String? {
        try? store.saveFigure(jpeg, bookID: bookID)
    }

    /// Clears converted text and pictures so the book converts again from the start.
    /// The PDF, title and listening position are kept.
    func resetConversion(bookID: UUID) {
        store.deleteFigures(bookID: bookID)
        mutate(bookID) { book in
            for i in book.pages.indices {
                book.pages[i].text = nil
                book.pages[i].failedAttempts = 0
            }
        }
    }

    private func mutate(_ bookID: UUID, _ change: (inout Book) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == bookID }) else { return }
        change(&books[i])
        try? store.save(books[i])
    }
}
