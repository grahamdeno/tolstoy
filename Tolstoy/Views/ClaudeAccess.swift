import SwiftUI

/// What the reader is about to ask Claude for. Every request goes through `claudeAccess`, which asks for a key,
/// then permission to send to Anthropic, then (for converting) shows the price, before anything is sent.
enum ClaudePurpose {
    case talk, shadowStudy, storySoFar, findChapters, sortShelves, readerProfile, convertPage, suggestNext, findCopies, libraryChat, notesChat
    /// Just set up the key and permission (the home screen's key banner).
    case setup
}

enum ClaudeRequest {
    /// Convert these books' pages. `now` starts the first one (after any book converting already) with fresh tries
    /// for failed pages; `again` redoes every page.
    case convert([UUID], now: Bool, again: Bool = false)
    /// Anything else: runs `action` once a key and permission are in place.
    case use(ClaudePurpose, @MainActor () -> Void)
}

struct ClaudeAccessAction {
    var handler: @MainActor (ClaudeRequest) -> Void

    @MainActor
    func callAsFunction(_ request: ClaudeRequest) { handler(request) }
}

extension EnvironmentValues {
    @Entry var claudeAccess: ClaudeAccessAction = ClaudeAccessAction { _ in }
}

/// What the setup sheet opens on.
enum ClaudeSetupStep: String, Identifiable {
    case key, permission
    var id: String { rawValue }
}

/// A confirmation before converting: how many pages and roughly what it costs.
struct ConvertAsk: Identifiable {
    let id = UUID()
    let bookIDs: [UUID]
    let now: Bool
    let again: Bool
    let pages: Int
    let title: String
    let message: String

    @MainActor
    static func make(bookIDs: [UUID], now: Bool, again: Bool, library: Library, model: TranscriptionModel) -> ConvertAsk? {
        let books = bookIDs.compactMap { library.book(id: $0) }
        let pages = books.reduce(0) { total, book in
            total + (again ? book.pageCount : ConvertAsk.pagesLeft(book, library: library))
        }
        guard pages > 0 else { return nil }
        return ConvertAsk(bookIDs: books.map(\.id), now: now, again: again, pages: pages,
                          title: title(books: books.count, pages: pages, again: again),
                          message: message(pages: pages, model: model, again: again))
    }

    @MainActor
    static func pagesLeft(_ book: Book, library: Library) -> Int {
        if library.isReconverting(book.id), let next = library.nextPageToWork(on: book) { return book.pageCount - next }
        return book.pages.filter { $0.text == nil }.count
    }

    nonisolated static func title(books: Int, pages: Int, again: Bool) -> String {
        let pageWord = pages == 1 ? "page" : "pages"
        if again { return "Convert all \(pages) \(pageWord) again?" }
        if books > 1 { return "Convert \(books) books, \(pages) \(pageWord)?" }
        return "Convert \(pages) \(pageWord)?"
    }

    nonisolated static func message(pages: Int, model: TranscriptionModel, again: Bool) -> String {
        let cost = ConvertCost.label(ConvertCost.estimate(pages: pages, model: model))
        let modelName = model == .accurate ? "the more careful reading" : "the quicker reading"
        var text = "Costs \(cost) on your Claude account with \(modelName). You pay Claude's maker, and Tolstoy adds nothing."
        if again {
            text += " Each page keeps its current text until its new version is ready, and your place is kept."
        }
        text += " Keep Tolstoy open, or keep listening, while it works. Pages already converted are kept if it stops."
        return text
    }
}

/// Puts `claudeAccess` in the environment and presents the key setup, the permission screen and the price check.
/// Apply it on each screen or sheet that can ask Claude for something; the nearest one presents.
struct ClaudeAccessGate: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player

    @State private var pending: ClaudeRequest?
    @State private var setup: ClaudeSetupStep?
    @State private var ask: ConvertAsk?
    @State private var keyRejected = false

    func body(content: Content) -> some View {
        content
            .environment(\.claudeAccess, ClaudeAccessAction { request in
                pending = request
                proceed()
            })
            .sheet(item: $setup, onDismiss: afterSetup) { step in
                ClaudeSetupView(start: step, keyRejected: $keyRejected)
            }
            .sheet(item: $ask) { ask in
                ConvertSheet(ask: ask) { trial in convert(ask, trialPages: trial) }
            }
    }

    private func proceed() {
        guard let request = pending else { return }
        settings.refreshKeyState()
        if !settings.hasAPIKey { setup = .key; return }
        if !settings.sendsToAnthropic { setup = .permission; return }
        pending = nil
        switch request {
        case .convert(let ids, let now, let again):
            ask = ConvertAsk.make(bookIDs: ids, now: now, again: again, library: library, model: settings.model)
        case .use(_, let action):
            action()
        }
    }

    private func afterSetup() {
        settings.refreshKeyState()
        // A key Claude just rejected doesn't go on to the price or the feature.
        if keyRejected { keyRejected = false; pending = nil; return }
        if settings.canUseClaude { proceed() } else { pending = nil }
    }

    private func convert(_ ask: ConvertAsk, trialPages: Int? = nil) {
        guard let first = ask.bookIDs.first else { return }
        if ask.again {
            if player.isActive(for: first) { player.stop() }
            library.startReconvert(bookID: first)
        }
        if let trialPages, ask.bookIDs.count == 1 {
            conversion.startTrial(bookID: first, pages: trialPages)
        } else if ask.now {
            conversion.start(bookID: first)
            conversion.enqueue(Array(ask.bookIDs.dropFirst()))
        } else {
            for id in ask.bookIDs { library.resetFailures(bookID: id) }
            conversion.enqueue(ask.bookIDs)
        }
    }
}

extension View {
    func claudeAccessGate() -> some View { modifier(ClaudeAccessGate()) }
}
