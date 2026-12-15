import Foundation
import UIKit

// Audiobooks that don't need to live on the phone (0.56.0).
//
// A free recording's audio can be removed to save space and downloaded again when the reader wants it: its LibriVox
// link is kept in Books/audio-sources.json. Only the sound files are ever removed (BookStore.removeAudioFiles); the
// book, audio.json (chapters and place), cover, notes, narration and finish date stay. Audiobooks made with a Google
// voice and audiobooks with no known source are never removed. Nothing here touches the network: looking up and
// downloading go through BookFinder.swift and the background download session.

/// Where a free recording can be downloaded again.
struct AudioSource: Codable, Hashable {
    enum Match: String, Codable {
        /// Downloaded with Find a free recording.
        case download
        /// An imported copy matched to LibriVox by title, author, length and sections.
        case title
    }

    /// LibriVox's id, such as "lv1234".
    var id: String
    var download: URL
    var match: Match
    var date: Date
}

/// Whether a LibriVox recording is the same as an imported audiobook.
enum AudioMatch {
    /// Within 2% of the length, the same number of files when the book came in several, and a matching title.
    static func fits(_ found: BookFinder.Found, title: String, author: String?, duration: Double, parts: Int?) -> Bool {
        guard found.kind == .audiobook, let seconds = found.seconds, seconds > 0, duration > 0 else { return false }
        guard abs(Double(seconds) - duration) / duration <= 0.02 else { return false }
        if let parts, parts > 1 {
            guard let sections = found.sections, sections == parts else { return false }
        }
        guard titleFits(found.title, title) else { return false }
        if let author, !author.isEmpty, !found.author.isEmpty, !authorFits(found.author, author) { return false }
        return true
    }

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !["the", "a", "an", "of", "and"].contains($0) }
    }

    /// The shorter title's words all appear in the longer one ("Confession" fits "A Confession").
    static func titleFits(_ a: String, _ b: String) -> Bool {
        let wa = words(a), wb = words(b)
        guard !wa.isEmpty, !wb.isEmpty else { return false }
        let (short, long) = wa.count <= wb.count ? (wa, Set(wb)) : (wb, Set(wa))
        return short.allSatisfy(long.contains)
    }

    /// Some name word in common (a last name is enough).
    static func authorFits(_ a: String, _ b: String) -> Bool {
        !Set(words(a).filter { $0.count > 2 }).isDisjoint(with: words(b).filter { $0.count > 2 })
    }

    /// What's searched for: the title without a subtitle or a bracketed note.
    static func query(for title: String) -> String {
        var t = title
        if let cut = t.firstIndex(where: { ":([".contains($0) }) { t = String(t[..<cut]) }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Putting the place and chapters back after downloading again.
enum AudioRestore {
    /// The new files' parts and length, the reader's place by time, and chapters that keep the book's pages:
    /// the old titles at the new times when the count matches, otherwise the old chapters as they were.
    static func merged(old: AudioInfo, new: AudioInfo) -> AudioInfo {
        var result = new
        if new.chapters.count == old.chapters.count {
            result.chapters = zip(old.chapters, new.chapters).map { AudioChapter(title: $0.title, start: $1.start) }
        } else {
            result.chapters = old.chapters
        }
        result.seconds = max(0, min(old.seconds, new.duration))
        result.syncedTextPosition = old.syncedTextPosition
        return result
    }
}

/// Which audiobooks to suggest removing, safest first.
enum StorageSuggestions {
    enum Reason: Int, Comparable {
        case finished, notStarted, untouched
        static func < (a: Reason, b: Reason) -> Bool { a.rawValue < b.rawValue }

        var label: String {
            switch self {
            case .finished: return "Finished"
            case .notStarted: return "Not started"
            case .untouched: return "Not opened in 3 months"
            }
        }
    }

    struct Candidate: Equatable {
        var id: UUID
        var canDownloadAgain: Bool
        var downloaded: Bool
        var finished: Bool
        var readingNow: Bool
        var seconds: Double
        var lastOpened: Date?
        var bytes: Int64
    }

    struct Suggestion: Equatable, Identifiable {
        var id: UUID
        var reason: Reason
        var bytes: Int64
    }

    static let untouchedDays = 90

    static func suggestions(_ candidates: [Candidate], now: Date = Date()) -> [Suggestion] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -untouchedDays, to: now) ?? now
        return candidates.compactMap { c -> Suggestion? in
            guard c.canDownloadAgain, c.downloaded, !c.readingNow else { return nil }
            let reason: Reason
            if c.finished {
                reason = .finished
            } else if c.seconds < 30, c.lastOpened == nil {
                reason = .notStarted
            } else if (c.lastOpened ?? .distantPast) < cutoff {
                reason = .untouched
            } else {
                return nil
            }
            return Suggestion(id: c.id, reason: reason, bytes: c.bytes)
        }
        .sorted { $0.reason != $1.reason ? $0.reason < $1.reason : $0.bytes > $1.bytes }
    }
}

@Observable @MainActor
final class AudioStorage {
    static let shared = AudioStorage()

    private(set) var sources: [UUID: AudioSource] = [:]
    /// Audiobooks whose sound files aren't on the phone.
    private(set) var removed: Set<UUID> = []
    private(set) var finding = false

    private weak var library: Library?
    private weak var settings: AppSettings?
    private weak var player: SpeechPlayer?
    /// Books to play as soon as their audio is back.
    @ObservationIgnored private var playWhenReady: Set<UUID> = []

    func bind(library: Library, settings: AppSettings, player: SpeechPlayer) {
        self.library = library
        self.settings = settings
        self.player = player
        sources = library.store.loadAudioSources()
        refreshRemoved()
        removeFinishedIfAsked()
    }

    func refreshRemoved() {
        guard let library else { return }
        removed = Set(library.books.compactMap { book -> UUID? in
            guard let url = library.audioFileURL(for: book.id) else { return nil }
            return FileManager.default.fileExists(atPath: url.path) ? nil : book.id
        })
    }

    func isRemoved(_ bookID: UUID) -> Bool { removed.contains(bookID) }

    /// A known free source, and not one made here with a Google voice (that would cost money to make again).
    func canDownloadAgain(_ bookID: UUID) -> Bool {
        sources[bookID] != nil && library?.madeAudio.contains(bookID) != true
    }

    func record(_ source: AudioSource, for bookID: UUID) {
        guard library?.madeAudio.contains(bookID) != true else { return }
        sources[bookID] = source
        save()
    }

    /// Forgets a deleted book's source.
    func forget(_ bookID: UUID) {
        guard sources.removeValue(forKey: bookID) != nil else { return }
        save()
    }

    private func save() { try? library?.store.saveAudioSources(sources) }

    func bytes(_ bookID: UUID) -> Int64 { library?.store.audioBytes(for: bookID) ?? 0 }

    // MARK: Removing

    /// Deletes only the sound files of an audiobook that can be downloaded again and isn't playing.
    @discardableResult
    func removeDownload(_ bookID: UUID) -> Bool {
        guard let library, canDownloadAgain(bookID), !isRemoved(bookID), player?.isActive(for: bookID) != true,
              library.audioInfo(for: bookID) != nil else { return false }
        do {
            try library.store.removeAudioFiles(for: bookID)
        } catch {
            refreshRemoved()
            return false
        }
        removed.insert(bookID)
        return true
    }

    /// With "Remove finished audiobooks" on: finished a day ago or more, and can be downloaded again.
    func removeFinishedIfAsked(now: Date = Date()) {
        guard let library, settings?.removeFinishedAudio == true else { return }
        for book in library.books where library.isAudio(book.id) && !isRemoved(book.id) && canDownloadAgain(book.id) {
            guard let finished = library.finishedDate(book.id), now.timeIntervalSince(finished) >= 24 * 3600 else { continue }
            removeDownload(book.id)
        }
    }

    func suggestions(now: Date = Date()) -> [StorageSuggestions.Suggestion] {
        guard let library else { return [] }
        let candidates = library.books.filter { library.isAudio($0.id) }.map { book in
            StorageSuggestions.Candidate(
                id: book.id, canDownloadAgain: canDownloadAgain(book.id), downloaded: !isRemoved(book.id),
                finished: library.isFinished(book.id), readingNow: library.isReadingNow(book.id),
                seconds: library.audioInfo(for: book.id)?.seconds ?? 0, lastOpened: library.lastOpened[book.id],
                bytes: bytes(book.id))
        }
        return StorageSuggestions.suggestions(candidates, now: now)
    }

    // MARK: Downloading again

    /// Starts downloading a removed audiobook again; `play` starts it at the saved place when it's back.
    /// Returns a line for the reader.
    @discardableResult
    func downloadAgain(_ bookID: UUID, play: Bool) -> String {
        guard let library, let source = sources[bookID], let book = library.book(id: bookID) else {
            return "This audiobook isn't on the phone, and there's no free copy to download it from."
        }
        guard Connection.isOnline else { return "Not downloaded. Connect to download it." }
        if play { playWhenReady.insert(bookID) }
        let started = JobQueue.shared.restore(bookID, title: book.title, from: source)
        return started ? "Downloading \(book.title). It plays when it's ready." : "This download couldn't start. Try again."
    }

    /// Called when the audio is back on the phone.
    func restored(_ bookID: UUID) {
        removed.remove(bookID)
        if playWhenReady.remove(bookID) != nil, let seconds = library?.audioInfo(for: bookID)?.seconds {
            player?.playNarrator(bookID: bookID, atSeconds: seconds)
        }
    }

    func restoreFailed(_ bookID: UUID) {
        playWhenReady.remove(bookID)
        refreshRemoved()
    }

    // MARK: Finding sources for imported copies

    /// Looks up each imported audiobook with no source on LibriVox (titles only are sent), and keeps a link only
    /// for a close match. Returns how many were matched and how many were looked up.
    func findSources() async -> (matched: Int, checked: Int) {
        guard let library, !finding else { return (0, 0) }
        finding = true
        defer { finding = false }
        var matched = 0, checked = 0
        let books = library.books.filter { library.isAudio($0.id) && sources[$0.id] == nil && !library.madeAudio.contains($0.id) }
        for book in books {
            guard let info = library.audioInfo(for: book.id) else { continue }
            let query = AudioMatch.query(for: book.title)
            guard !query.isEmpty else { continue }
            checked += 1
            let results = (try? await BookFinder.librivox(query)) ?? []
            let author = library.author(of: book.id)
            if let hit = results.first(where: {
                AudioMatch.fits($0, title: book.title, author: author, duration: info.duration, parts: info.parts?.count)
            }) {
                record(AudioSource(id: hit.id, download: hit.download, match: .title, date: Date()), for: book.id)
                matched += 1
            }
        }
        return (matched, checked)
    }
}
