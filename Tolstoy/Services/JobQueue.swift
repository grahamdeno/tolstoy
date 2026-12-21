import Foundation
import UIKit

/// Everything that takes a while, in one place (from 0.48.0). Free-book downloads live here and keep going in the
/// background; the other long jobs (converting, reading on the iPhone, making an audiobook) keep their own queues
/// and are shown beside these in the Jobs list.
@Observable @MainActor
final class JobQueue {
    static let shared = JobQueue()

    struct Download: Identifiable, Equatable {
        enum State: Equatable {
            case downloading
            case adding
            case done(String, UUID)
            case duplicate(new: UUID, existing: UUID)
            case failed(String)
        }
        let id: String
        var foundID: String?
        var title: String
        var isAudio: Bool
        var forBook: UUID?
        /// Set when this downloads a removed audiobook's sound again (0.56.0).
        var restoreFor: UUID? = nil
        var done: Int64 = 0
        var total: Int64 = 0
        var state: State = .downloading

        var isActive: Bool { state == .downloading || state == .adding }
        var fraction: Double? { total > 0 ? Double(done) / Double(total) : nil }
    }

    private(set) var downloads: [Download] = []
    /// The last thing that finished, for a one-line note on the Library.
    private(set) var lastFinished: (line: String, bookID: UUID)?

    /// Downloads iOS kept going have been listed, so a restore can't be started twice at launch.
    private var reconnected = false
    private weak var library: Library?
    private weak var settings: AppSettings?

    func bind(library: Library, settings: AppSettings) {
        self.library = library
        self.settings = settings
        BackgroundDownloads.shared.onEvent = { event in
            Task { @MainActor in JobQueue.shared.handle(event) }
        }
        BackgroundDownloads.shared.wake()
        Task {
            for ticket in await BackgroundDownloads.shared.reconnect() where !downloads.contains(where: { $0.id == ticket.jobID }) {
                downloads.append(Download(id: ticket.jobID, title: ticket.title, isAudio: ticket.isAudio, forBook: ticket.forBook,
                                          restoreFor: ticket.restoreFor))
            }
            reconnected = true
        }
    }

    var activeCount: Int { downloads.filter(\.isActive).count }

    /// A download in progress or finished for this search result, if any.
    func download(forFound foundID: String) -> Download? {
        downloads.last { $0.foundID == foundID }
    }

    /// Starts a download. It carries on in the background; the result is added (and linked to `bookID`) when done.
    @discardableResult
    func get(_ found: BookFinder.Found, for bookID: UUID?, replacing: UUID? = nil) -> Bool {
        if let current = download(forFound: found.id), current.isActive { return true }
        let isAudio = found.kind == .audiobook
        let ticket = DownloadTicket(jobID: UUID().uuidString, title: found.title, author: found.author,
                                    isAudio: isAudio, forBook: bookID, seconds: found.seconds,
                                    sourceID: isAudio ? found.id : nil, download: isAudio ? found.download : nil,
                                    replaces: replacing)
        let cellular = !(settings?.downloadsWiFiOnly ?? false)
        guard BackgroundDownloads.shared.start(found, ticket: ticket, cellular: cellular) else { return false }
        downloads.append(Download(id: ticket.jobID, foundID: found.id, title: found.title,
                                  isAudio: ticket.isAudio, forBook: bookID))
        return true
    }

    /// 0.56.0: downloads a removed audiobook's free recording again, into the same book.
    @discardableResult
    func restore(_ bookID: UUID, title: String, from source: AudioSource, wifiOnly: Bool = false) -> Bool {
        guard reconnected else { return false }
        if downloads.contains(where: { $0.restoreFor == bookID && $0.isActive }) { return true }
        let found = BookFinder.Found(id: source.id, kind: .audiobook, title: title, author: "", seconds: nil,
                                     download: source.download)
        let ticket = DownloadTicket(jobID: UUID().uuidString, title: title, author: "", isAudio: true, forBook: bookID,
                                    seconds: nil, restoreFor: bookID)
        let cellular = !(wifiOnly || (settings?.downloadsWiFiOnly ?? false))
        guard BackgroundDownloads.shared.start(found, ticket: ticket, cellular: cellular) else { return false }
        downloads.append(Download(id: ticket.jobID, foundID: nil, title: title, isAudio: true, forBook: bookID, restoreFor: bookID))
        return true
    }

    func cancel(_ id: String) {
        if let bookID = downloads.first(where: { $0.id == id })?.restoreFor { AudioStorage.shared.restoreFailed(bookID) }
        BackgroundDownloads.shared.cancel(jobID: id)
        downloads.removeAll { $0.id == id }
    }

    /// Clears a finished or failed row.
    func dismiss(_ id: String) {
        downloads.removeAll { $0.id == id && !$0.isActive }
    }

    func clearFinished() {
        downloads.removeAll { !$0.isActive && !isDecision($0) }
        lastFinished = nil
    }

    func clearNote() { lastFinished = nil }

    private func isDecision(_ d: Download) -> Bool {
        if case .duplicate = d.state { return true } else { return false }
    }

    /// The reader's answer to "You already have this": keep the copy they had, or both.
    func resolveDuplicate(_ id: String, keepNew: Bool) {
        guard let i = downloads.firstIndex(where: { $0.id == id }),
              case .duplicate(let new, let existing) = downloads[i].state else { return }
        if keepNew {
            downloads[i].state = .done("Kept both copies.", new)
        } else {
            library?.delete(bookID: new)
            downloads[i].state = .done("Kept the copy you already had.", existing)
        }
    }

    // MARK: Events

    private func index(_ jobID: String, ticket: DownloadTicket? = nil) -> Int? {
        if let i = downloads.firstIndex(where: { $0.id == jobID }) { return i }
        guard let ticket else { return nil }
        downloads.append(Download(id: ticket.jobID, title: ticket.title, isAudio: ticket.isAudio, forBook: ticket.forBook,
                                  restoreFor: ticket.restoreFor))
        return downloads.count - 1
    }

    private func handle(_ event: BackgroundDownloads.Event) {
        switch event {
        case .progress(let id, let done, let total):
            guard let i = index(id) else { return }
            downloads[i].done = done
            downloads[i].total = total
        case .failed(let ticket, let why):
            if let bookID = ticket.restoreFor { AudioStorage.shared.restoreFailed(bookID) }
            guard let i = index(ticket.jobID, ticket: ticket) else { return }
            downloads[i].state = .failed(why)
        case .finished(let ticket, let file):
            guard let i = index(ticket.jobID, ticket: ticket) else { BookFinder.removeDownload(file); return }
            downloads[i].state = .adding
            Task { await add(file, ticket: ticket) }
        }
    }

    private func add(_ file: URL, ticket: DownloadTicket) async {
        guard let library else { BookFinder.removeDownload(file); return }
        if let bookID = ticket.restoreFor {
            await restore(file, bookID: bookID, ticket: ticket, library: library)
            return
        }
        let state: Download.State
        do {
            let result = try await library.addFoundEdition(at: file, for: ticket.forBook)
            if let existing = result.duplicateOf {
                state = .duplicate(new: result.book.id, existing: existing)
            } else {
                if let sourceID = ticket.sourceID, let link = ticket.download, library.isAudio(result.book.id) {
                    AudioStorage.shared.record(AudioSource(id: sourceID, download: link, match: .download, date: Date()),
                                               for: result.book.id)
                }
                let linked = ticket.forBook.map { library.partner(of: $0) == result.book.id } == true
                let line = (linked ? "Added and linked: " : "Added: ") + result.book.title
                state = .done(line, result.book.id)
                lastFinished = (line, result.book.id)
                if settings?.lockScreenProgress == true, UIApplication.shared.applicationState != .active {
                    LockScreen.notifyAdded(line, bookID: result.book.id)
                }
                UIAccessibility.post(notification: .announcement, argument: line)
                // 0.69.0: another narrator's recording asks Switch, not where it goes. 0.67.0: a new book (not a
                // copy for one already here) asks where it goes in the reading order.
                if let old = ticket.replaces, library.book(id: old) != nil {
                    SwitchAsk.shared.offer(old: old, new: result.book.id)
                } else if ticket.forBook == nil, let settings {
                    PlacementAsk.shared.ask([result.book.id], library: library, settings: settings)
                }
            }
        } catch {
            state = .failed((error as? LocalizedError)?.errorDescription ?? "Couldn't add it. Try again.")
        }
        if let i = downloads.firstIndex(where: { $0.id == ticket.jobID }) { downloads[i].state = state }
    }

    private func restore(_ file: URL, bookID: UUID, ticket: DownloadTicket, library: Library) async {
        let state: Download.State
        guard AudioStorage.shared.mayRestore(bookID) else {
            // Already back, playing, or no longer downloadable: the fresh copy is simply dropped.
            BookFinder.removeDownload(file)
            AudioStorage.shared.restoreFailed(bookID)
            if let i = downloads.firstIndex(where: { $0.id == ticket.jobID }) {
                downloads[i].state = library.book(id: bookID) == nil ? .failed("The book is gone.")
                    : AudioStorage.shared.isRemoved(bookID) ? .failed("Couldn't put this audiobook back. Check its source in Settings → Storage.")
                    : .done("Already on the phone.", bookID)
            }
            return
        }
        do {
            try await library.restoreAudio(from: file, for: bookID)
            state = .done("Downloaded again: \(ticket.title)", bookID)
            AudioStorage.shared.restored(bookID)
        } catch {
            AudioStorage.shared.restoreFailed(bookID)
            state = .failed((error as? LocalizedError)?.errorDescription ?? "Couldn't put it back. Try again.")
        }
        if let i = downloads.firstIndex(where: { $0.id == ticket.jobID }) { downloads[i].state = state }
    }
}
