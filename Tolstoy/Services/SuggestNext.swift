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
        if let audible = library.audible, !audible.titles.isEmpty {
            // Imported Audible history: what they own there and listened to most, so picks don't repeat it.
            // Only real titles: with an ASIN or listening, and never one known only by its ASIN.
            let real = audible.titles.filter { ($0.asin != nil || $0.listened > 0) && $0.title != $0.asin }
            let most = real.sorted { $0.listened > $1.listened }.prefix(30)
                .map { "\"\(ReaderProfile.clean($0.title))\"\($0.author.map { " by " + ReaderProfile.clean($0) } ?? "") (\(Int($0.listened / 3600)) h)" }
            summary += "\nAudible library (\(real.count) titles; they own these, don't suggest them), most listened: \(most.joined(separator: "; "))."
        }
        let words = ReaderProfile.conversations(library: library)
        let text = try await ClaudeChat(apiKey: key, model: .economical).suggestNext(summary: summary, conversations: words)
        let value = ReaderProfile(text: text, written: Date())
        try? library.store.saveSuggestions(value)
        return value
    }
}
