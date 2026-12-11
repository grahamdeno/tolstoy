import Foundation
import Observation
import PDFKit
import UIKit

/// Converts a book's pages to text, one page at a time, in order.
/// Picks up where it left off, so stopping or closing the app loses nothing already converted.
@MainActor
@Observable
final class ConversionQueue {
    private(set) var activeBookID: UUID?
    private(set) var lastError: String?
    private var task: Task<Void, Never>?
    private let library: Library
    private let settings: AppSettings

    /// A page that fails this many times is skipped and left marked unconverted.
    static let maxFailuresPerPage = 3

    init(library: Library, settings: AppSettings) {
        self.library = library
        self.settings = settings
    }

    /// Books waiting their turn, in the order they were added.
    private(set) var waiting: [UUID] = []

    var isRunning: Bool { task != nil }

    func isConverting(_ bookID: UUID) -> Bool { activeBookID == bookID }

    func isWaiting(_ bookID: UUID) -> Bool { waiting.contains(bookID) }

    /// Converts this book now, or after the books already in line.
    func start(bookID: UUID) {
        enqueue([bookID])
    }

    /// Adds books to the line (skipping any already converting or waiting) and starts if idle.
    func enqueue(_ bookIDs: [UUID]) {
        waiting = Self.merged(waiting: waiting, adding: bookIDs, active: activeBookID)
        if task == nil { startNext() }
    }

    /// Pauses converting and clears the line. Converted pages are kept.
    func stop() {
        waiting.removeAll()
        task?.cancel()
    }

    /// Takes a removed book out of the line, or stops it if it is converting now. Other books carry on.
    func remove(bookID: UUID) {
        waiting.removeAll { $0 == bookID }
        if activeBookID == bookID { task?.cancel() }
    }

    func clearError() { lastError = nil }

    static func merged(waiting: [UUID], adding: [UUID], active: UUID?) -> [UUID] {
        var result = waiting
        for id in adding where id != active && !result.contains(id) {
            result.append(id)
        }
        return result
    }

    /// The next book in line that still exists and still has pages to convert.
    static func nextInLine(waiting: [UUID], books: [Book]) -> (next: UUID?, remaining: [UUID]) {
        var line = waiting
        while !line.isEmpty {
            let id = line.removeFirst()
            if let book = books.first(where: { $0.id == id }), book.nextPageToConvert != nil {
                return (id, line)
            }
        }
        return (nil, [])
    }

    private func startNext() {
        let pick = Self.nextInLine(waiting: waiting, books: library.books)
        waiting = pick.remaining
        guard let bookID = pick.next else { return }
        guard let apiKey = Keychain.readAPIKey() else {
            lastError = TranscribeError.missingKey.errorDescription
            waiting.removeAll()
            return
        }
        lastError = nil
        activeBookID = bookID
        let transcriber = ClaudeTranscriber(apiKey: apiKey, model: settings.model)
        task = Task { [weak self] in
            let keepGoing = await self?.run(bookID: bookID, transcriber: transcriber) ?? false
            self?.finish(keepGoing: keepGoing)
        }
    }

    private func finish(keepGoing: Bool) {
        task = nil
        activeBookID = nil
        if keepGoing {
            startNext()
        } else {
            waiting.removeAll()
        }
    }

    /// Returns true when the line should move on to the next book.
    private func run(bookID: UUID, transcriber: ClaudeTranscriber) async -> Bool {
        guard let document = PDFDocument(url: library.pdfURL(for: bookID)) else {
            lastError = "The saved PDF for this book couldn't be opened."
            return true
        }

        // Ask iOS for a little extra time if the app goes to the background mid-page.
        let backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Convert pages")
        defer { UIApplication.shared.endBackgroundTask(backgroundID) }

        while !Task.isCancelled {
            guard let book = library.book(id: bookID) else { return true }
            guard let index = book.pages.first(where: {
                $0.text == nil && $0.failedAttempts < Self.maxFailuresPerPage
            })?.index else { return true }

            guard let page = document.page(at: index),
                  let pageImage = PDFPageRenderer.image(for: page),
                  let jpeg = pageImage.jpegData(compressionQuality: 0.8) else {
                library.markPageFailed(bookID: bookID, index: index)
                continue
            }

            do {
                let raw = try await transcriber.transcribe(imageJPEG: jpeg, pageNumber: index + 1)
                let segments = FigureMarkup.parse(raw)
                var ids: [String?] = []
                for case .figure(let spec) in segments {
                    let crop = PDFPageRenderer.cropFigure(from: pageImage, normalized: spec.rect)
                    ids.append(crop.flatMap { library.saveFigure($0, bookID: bookID) })
                }
                let text = FigureMarkup.assemble(segments, ids: ids)
                library.setPageText(bookID: bookID, index: index, text: text)
            } catch is CancellationError {
                // Cancelled because this book was removed: carry on with the line.
                // Cancelled by Pause: stop() has already emptied the line, so nothing follows.
                return true
            } catch let error as TranscribeError {
                switch error {
                case .badKey, .missingKey:
                    lastError = error.errorDescription
                    return false
                case .rateLimited, .overloaded, .network:
                    // Retries are already used up inside the transcriber. Stop and let the user resume.
                    lastError = error.errorDescription
                    return false
                default:
                    library.markPageFailed(bookID: bookID, index: index)
                    lastError = error.errorDescription
                }
            } catch {
                library.markPageFailed(bookID: bookID, index: index)
                lastError = error.localizedDescription
            }
        }
        return true
    }
}
