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
    /// The book the last error belongs to, so it shows only there.
    private(set) var errorBookID: UUID?
    /// True when iOS ran out of background time mid-page; the line resumes when the app is opened again.
    private var pausedByBackground = false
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

    /// For a book converted as a trial ("Convert the first 20 pages"): how many more pages to convert before stopping.
    /// Not saved; converting the rest later has no limit.
    private(set) var pagesLeftInTrial: [UUID: Int] = [:]

    /// Report this page: the one page being converted again. The run stops once it is saved or has failed, so the rest
    /// of a partly converted book is never converted without its own price check.
    private(set) var singlePage: [UUID: Set<Int>] = [:]
    /// The run that just finished was a single page (no "Ready to read" for that).
    private(set) var lastRunWasSinglePage = false

    func startPageAgain(bookID: UUID, page: Int) { startPagesAgain(bookID: bookID, pages: [page]) }

    /// Converts just these pages again (Report this page, or the pages the iPhone found hard to read), then stops.
    func startPagesAgain(bookID: UUID, pages: Set<Int>) {
        for page in pages { library.convertPageAgain(bookID: bookID, page: page) }
        // Already converting this book: the pages simply go first, and the run carries on as the reader chose.
        if activeBookID != bookID, !waiting.contains(bookID) { singlePage[bookID, default: []].formUnion(pages) }
        pausedByBackground = false
        waiting = Self.merged(waiting: waiting, adding: [bookID], active: activeBookID)
        if task == nil { startNext() }
    }

    /// Converts only the next `pages` pages of this book, then stops.
    func startTrial(bookID: UUID, pages: Int) {
        start(bookID: bookID)
        pagesLeftInTrial[bookID] = max(1, pages)
    }

    var isRunning: Bool { task != nil }

    func isConverting(_ bookID: UUID) -> Bool { activeBookID == bookID }

    func isWaiting(_ bookID: UUID) -> Bool { waiting.contains(bookID) }

    /// Converts this book now, or after the books already in line.
    func start(bookID: UUID) {
        pausedByBackground = false
        // Asking to convert again lifts any earlier trial limit.
        pagesLeftInTrial[bookID] = nil
        library.resetFailures(bookID: bookID)
        if errorBookID == bookID { clearError() }
        enqueue([bookID])
    }

    func error(for bookID: UUID) -> String? {
        errorBookID == bookID ? lastError : nil
    }

    /// Called when the app comes back to the front: carries on if iOS paused the line in the background.
    func resumeIfPaused() {
        guard pausedByBackground, task == nil else { return }
        pausedByBackground = false
        startNext()
    }

    /// Adds books to the line (skipping any already converting or waiting) and starts if idle.
    func enqueue(_ bookIDs: [UUID]) {
        // A book added to the line converts in full; an old trial count never carries over.
        for id in bookIDs { pagesLeftInTrial[id] = nil }
        waiting = Self.merged(waiting: waiting, adding: bookIDs, active: activeBookID)
        if task == nil { startNext() }
    }

    /// Pauses converting and clears the line. Converted pages are kept.
    func stop() {
        pausedByBackground = false
        waiting.removeAll()
        task?.cancel()
    }

    /// Takes a removed book out of the line, or stops it if it is converting now. Other books carry on.
    func remove(bookID: UUID) {
        pagesLeftInTrial[bookID] = nil
        waiting.removeAll { $0 == bookID }
        if activeBookID == bookID { task?.cancel() }
    }

    func clearError() {
        lastError = nil
        errorBookID = nil
    }

    private func fail(_ message: String?, bookID: UUID) {
        lastError = message
        errorBookID = bookID
    }

    static func merged(waiting: [UUID], adding: [UUID], active: UUID?) -> [UUID] {
        var result = waiting
        for id in adding where id != active && !result.contains(id) {
            result.append(id)
        }
        return result
    }

    /// The next book in line that still exists and still has pages to convert.
    /// The next book in line that still exists and still has work (by `hasWork`).
    static func nextInLine(waiting: [UUID], books: [Book], hasWork: (Book) -> Bool = { $0.nextPageToConvert != nil }) -> (next: UUID?, remaining: [UUID]) {
        var line = waiting
        while !line.isEmpty {
            let id = line.removeFirst()
            if let book = books.first(where: { $0.id == id }), hasWork(book) {
                return (id, line)
            }
        }
        return (nil, [])
    }

    private func startNext() {
        let pick = Self.nextInLine(waiting: waiting, books: library.books) { [library] in library.nextPageToWork(on: $0) != nil }
        waiting = pick.remaining
        guard let bookID = pick.next else { return }
        guard let apiKey = Keychain.readAPIKey() else {
            fail(TranscribeError.missingKey.errorDescription, bookID: bookID)
            waiting.removeAll()
            return
        }
        // Nothing is sent until the reader has agreed to send pages to Anthropic.
        guard settings.sendsToAnthropic else {
            fail("Tolstoy needs your permission to send pages to Anthropic. Tap Convert pages to give it.", bookID: bookID)
            waiting.removeAll()
            return
        }
        if errorBookID == bookID { clearError() }
        activeBookID = bookID
        let transcriber = ClaudeTranscriber(apiKey: apiKey, model: settings.model)
        task = Task { [weak self] in
            let keepGoing = await self?.run(bookID: bookID, transcriber: transcriber) ?? false
            self?.finish(keepGoing: keepGoing)
        }
    }

    private func finish(keepGoing: Bool) {
        let finished = activeBookID
        // A single page interrupted by iOS keeps its limit, so resuming never converts the rest of the book.
        if let finished, singlePage[finished] != nil, !pausedByBackground {
            singlePage[finished] = nil
            lastRunWasSinglePage = true
        }
        task = nil
        activeBookID = nil
        ListeningHooks.conversionChanged(finished: lastRunWasSinglePage ? nil : finished)
        lastRunWasSinglePage = false
        if pausedByBackground {
            // Put the interrupted book back at the front so it resumes first.
            if let finished { waiting.insert(finished, at: 0) }
            // If the app is already back in front, carry on now instead of waiting for the next open.
            guard UIApplication.shared.applicationState == .active else { return }
            pausedByBackground = false
            startNext()
            return
        }
        if keepGoing {
            startNext()
        } else {
            waiting.removeAll()
        }
    }

    /// Returns true when the line should move on to the next book.
    private func run(bookID: UUID, transcriber: ClaudeTranscriber) async -> Bool {
        guard let document = PDFDocument(url: library.pdfURL(for: bookID)) else {
            fail("The saved PDF for this book couldn't be opened.", bookID: bookID)
            return true
        }

        // The last non-transient error and the page it happened on.
        var lastPageError: (error: TranscribeError, page: Int)?

        while !Task.isCancelled {
            guard let book = library.book(id: bookID) else { return true }
            guard let index = library.nextPageToWork(on: book) else {
                pagesLeftInTrial[bookID] = nil
                if singlePage.removeValue(forKey: bookID) != nil { lastRunWasSinglePage = true }
                return true
            }
            // A single page asked for again: done once that page is saved or has failed; nothing else is converted.
            if let only = singlePage[bookID], !only.contains(index) {
                singlePage[bookID] = nil
                lastRunWasSinglePage = true
                return true
            }
            // A trial stops after its pages; the rest of the book waits until the reader asks for it.
            if let left = pagesLeftInTrial[bookID], left <= 0 { pagesLeftInTrial[bookID] = nil; return true }
            // Permission turned off while converting: stop before sending another page.
            guard settings.sendsToAnthropic else { return false }

            guard let page = document.page(at: index),
                  let pageImage = PDFPageRenderer.image(for: page),
                  let jpeg = pageImage.jpegData(compressionQuality: 0.8) else {
                library.markPageFailed(bookID: bookID, index: index)
                continue
            }

            // One background task per page. If iOS runs out of time, cancel the request, end the task,
            // and resume the line when the app is opened again. Pages already saved are kept.
            let background = BackgroundTime()
            background.id = UIApplication.shared.beginBackgroundTask(withName: "Convert page") { [weak self, background] in
                MainActor.assumeIsolated {
                    // While a book is playing, iOS keeps Tolstoy running for the audio, so converting can carry on.
                    if PlayerHub.player?.isPlaying == true {
                        background.end()
                        return
                    }
                    self?.pausedByBackground = true
                    self?.task?.cancel()
                    background.end()
                }
            }
            defer { background.end() }

            do {
                let raw = try await transcriber.transcribe(imageJPEG: jpeg, pageNumber: index + 1)
                // The book may have been removed, or the line paused, while the reply was on its way.
                if Task.isCancelled || library.book(id: bookID) == nil { return true }
                let segments = FigureMarkup.parse(raw)
                var ids: [String?] = []
                for case .figure(let spec) in segments {
                    let crop = PDFPageRenderer.cropFigure(from: pageImage, normalized: spec.rect)
                    ids.append(crop.flatMap { library.saveFigure($0, bookID: bookID) })
                }
                let text = FigureMarkup.assemble(segments, ids: ids)
                guard library.setPageText(bookID: bookID, index: index, text: text) else {
                    fail("Couldn't save to your iPhone. Free up some space, then tap Continue converting.", bookID: bookID)
                    return false
                }
                lastPageError = nil
                if let left = pagesLeftInTrial[bookID] { pagesLeftInTrial[bookID] = left - 1 }
                ListeningHooks.conversionChanged()
            } catch is CancellationError {
                // Removed book: carry on with the line. Pause: stop() already emptied it. Background: finish() keeps it.
                return true
            } catch let error as TranscribeError {
                switch error {
                case .badKey, .missingKey, .noCredit, .rateLimited, .overloaded, .network:
                    // Retries are already used up inside the transcriber. Stop and let the reader resume.
                    fail(error.errorDescription, bookID: bookID)
                    return false
                default:
                    // The same error on two different pages in a row is about the account or request, not the page:
                    // stop instead of burning through every page. One bad page just fails and, after 3 tries, is skipped.
                    if let last = lastPageError, last.error == error, last.page != index {
                        library.markPageFailed(bookID: bookID, index: index)
                        fail(error.errorDescription, bookID: bookID)
                        return false
                    }
                    lastPageError = (error, index)
                    library.markPageFailed(bookID: bookID, index: index)
                }
            } catch {
                library.markPageFailed(bookID: bookID, index: index)
                fail(error.localizedDescription, bookID: bookID)
            }
        }
        return true
    }
}

/// Holds one page's background-task id so both the expiry handler and the normal path can end it exactly once.
@MainActor
private final class BackgroundTime {
    var id: UIBackgroundTaskIdentifier = .invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
