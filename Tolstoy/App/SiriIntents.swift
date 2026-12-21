import AppIntents
import Foundation

/// Siri and Shortcuts (0.71.0): "Play Anna Karenina in Tolstoy", "Resume my book in Tolstoy", "Skip back in Tolstoy".
/// Everything runs on the phone; only titles from the library are offered to Siri to match what was said.
struct BookEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Book")
    static let defaultQuery = BookQuery()

    var id: UUID
    var title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct BookQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [BookEntity] {
        guard let library = PlayerHub.library else { return [] }
        return identifiers.compactMap { id in library.book(id: id).map { BookEntity(id: $0.id, title: $0.title) } }
    }

    @MainActor
    func entities(matching string: String) async throws -> [BookEntity] {
        Self.matching(string, in: playable())
    }

    @MainActor
    func suggestedEntities() async throws -> [BookEntity] {
        Array(playable().prefix(30))
    }

    /// Books that can be heard (not paper-only, not documents), most recently opened first.
    @MainActor
    private func playable() -> [BookEntity] {
        guard let library = PlayerHub.library else { return [] }
        return library.books
            .filter { !library.isPaperOnly($0.id) }
            .sorted { (library.lastOpened[$0.id] ?? .distantPast) > (library.lastOpened[$1.id] ?? .distantPast) }
            .map { BookEntity(id: $0.id, title: $0.title) }
    }

    /// Titles containing every word said, ignoring case and accents.
    nonisolated static func matching(_ spoken: String, in books: [BookEntity]) -> [BookEntity] {
        let words = spoken.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return [] }
        return books.filter { book in
            let title = book.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return words.allSatisfy { title.contains($0) }
        }
    }
}

struct PlayBookIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play a book"
    static let description = IntentDescription("Plays a book in Tolstoy from where you left off.")

    @Parameter(title: "Book") var book: BookEntity

    init() {}
    init(book: BookEntity) { self.book = book }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let player = PlayerHub.player else { return .result() }
        ListeningLog.shared.add("Siri: play \(book.title)")
        PlayerHub.markAskedAway(book.id)
        if player.isListening(to: book.id), !player.isPlaying {
            player.remotePlay()
        } else if !player.isListening(to: book.id) {
            player.play(bookID: book.id)
        }
        return .result()
    }
}

struct SkipBackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Skip back 30 seconds"
    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        PlayerHub.player?.skip(seconds: -SpeechPlayer.remoteSkip)
        return .result()
    }
}

struct SkipForwardIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Skip forward 30 seconds"
    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        PlayerHub.player?.skip(seconds: SpeechPlayer.remoteSkip)
        return .result()
    }
}

struct TolstoyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayBookIntent(), phrases: [
            "Play \(\.$book) in \(.applicationName)",
            "Listen to \(\.$book) in \(.applicationName)",
            "Read \(\.$book) in \(.applicationName)",
        ], shortTitle: "Play a book", systemImageName: "book")
        AppShortcut(intent: ToggleListeningIntent(), phrases: [
            "Resume my book in \(.applicationName)",
            "Keep listening in \(.applicationName)",
            "Pause \(.applicationName)",
        ], shortTitle: "Keep listening", systemImageName: "headphones")
        AppShortcut(intent: SkipBackIntent(), phrases: [
            "Skip back in \(.applicationName)",
            "Go back in \(.applicationName)",
        ], shortTitle: "Skip back 30 seconds", systemImageName: "gobackward.30")
        AppShortcut(intent: SkipForwardIntent(), phrases: [
            "Skip forward in \(.applicationName)",
        ], shortTitle: "Skip forward 30 seconds", systemImageName: "goforward.30")
    }
}
