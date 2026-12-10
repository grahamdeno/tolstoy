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

    var isRunning: Bool { task != nil }

    func isConverting(_ bookID: UUID) -> Bool { activeBookID == bookID }

    func start(bookID: UUID) {
        guard task == nil else { return }
        guard let apiKey = Keychain.readAPIKey() else {
            lastError = TranscribeError.missingKey.errorDescription
            return
        }
        lastError = nil
        activeBookID = bookID
        let transcriber = ClaudeTranscriber(apiKey: apiKey, model: settings.model)
        task = Task { [weak self] in
            await self?.run(bookID: bookID, transcriber: transcriber)
            self?.finish()
        }
    }

    func stop() {
        task?.cancel()
    }

    func clearError() { lastError = nil }

    private func finish() {
        task = nil
        activeBookID = nil
    }

    private func run(bookID: UUID, transcriber: ClaudeTranscriber) async {
        guard let document = PDFDocument(url: library.pdfURL(for: bookID)) else {
            lastError = "The saved PDF for this book couldn't be opened."
            return
        }

        // Ask iOS for a little extra time if the app goes to the background mid-page.
        let backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Convert pages")
        defer { UIApplication.shared.endBackgroundTask(backgroundID) }

        while !Task.isCancelled {
            guard let book = library.book(id: bookID) else { return }
            guard let index = book.pages.first(where: {
                $0.text == nil && $0.failedAttempts < Self.maxFailuresPerPage
            })?.index else { return }

            guard let page = document.page(at: index),
                  let jpeg = PDFPageRenderer.jpegData(for: page) else {
                library.markPageFailed(bookID: bookID, index: index)
                continue
            }

            do {
                let text = try await transcriber.transcribe(imageJPEG: jpeg, pageNumber: index + 1)
                library.setPageText(bookID: bookID, index: index, text: text)
            } catch is CancellationError {
                return
            } catch let error as TranscribeError {
                switch error {
                case .badKey, .missingKey:
                    lastError = error.errorDescription
                    return
                case .rateLimited, .overloaded, .network:
                    // Retries are already used up inside the transcriber. Stop and let the user resume.
                    lastError = error.errorDescription
                    return
                default:
                    library.markPageFailed(bookID: bookID, index: index)
                    lastError = error.errorDescription
                }
            } catch {
                library.markPageFailed(bookID: bookID, index: index)
                lastError = error.localizedDescription
            }
        }
    }
}
