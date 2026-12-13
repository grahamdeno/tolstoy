import Foundation

/// Asks Claude what to read next (Your reading, the finished-book screen, or by itself on finishing when the reader
/// turned that on). Nothing is sent unless the reader has allowed Claude and saved a key.
@MainActor
enum SuggestNext {
    static func run(library: Library, settings: AppSettings, justFinished: UUID? = nil) async throws -> ReaderProfile? {
        guard settings.sendsToAnthropic, let key = Keychain.readAPIKey() else { return nil }
        var summary = ReaderProfile.summary(library: library)
        if let id = justFinished, let book = library.book(id: id) {
            summary += "\nJust finished: \"\(ReaderProfile.clean(book.title))\". Weigh it, and the conversations about it, most."
        }
        let words = ReaderProfile.conversations(library: library)
        let text = try await ClaudeChat(apiKey: key, model: .economical).suggestNext(summary: summary, conversations: words)
        let value = ReaderProfile(text: text, written: Date())
        try? library.store.saveSuggestions(value)
        return value
    }
}
