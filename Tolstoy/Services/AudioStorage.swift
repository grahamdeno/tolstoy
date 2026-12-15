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
    /// LibriVox's title and reader count line, shown before a matched copy is first removed.
    var title: String? = nil
    /// The reader confirmed a title match is their recording (needed before a `.title` copy can be removed).
    var confirmed: Bool? = nil

    /// Safe to remove without asking: downloaded here, or a title match the reader confirmed.
    var trusted: Bool { match == .download || confirmed == true }
}

/// Whether a LibriVox recording is the same as an imported audiobook.
enum AudioMatch {
    /// Close enough to be the same recording: the title fits, both authors are known with the same last name, and
    /// the length is within 1% for a book in several files (with the same number of files) or 0.5% for one file.
    static func fits(_ found: BookFinder.Found, title: String, author: String?, duration: Double, parts: Int?) -> Bool {
        guard found.kind == .audiobook, let seconds = found.seconds, seconds > 0, duration > 0 else { return false }
        let several = (parts ?? 1) > 1
        guard abs(Double(seconds) - duration) / duration <= (several ? 0.01 : 0.005) else { return false }
        if several {
            guard let sections = found.sections, sections == parts else { return false }
        }
        guard titleFits(found.title, title) else { return false }
        guard let author, !author.isEmpty, !found.author.isEmpty, authorFits(found.author, author) else { return false }
        return true
    }

    /// The one recording that fits, or none when none or several do (several versions of a title are common).
    static func only(_ results: [BookFinder.Found], title: String, author: String?, duration: Double, parts: Int?) -> BookFinder.Found? {
        let fitting = results.filter { fits($0, title: title, author: author, duration: duration, parts: parts) }
        return fitting.count == 1 ? fitting[0] : nil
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

    /// The same last name (the last word of the first author named).
    static func authorFits(_ a: String, _ b: String) -> Bool {
        func last(_ s: String) -> String? { words(s.components(separatedBy: CharacterSet(charactersIn: ",;&")).first ?? s).last }
        guard let la = last(a), let lb = last(b) else { return false }
        return la == lb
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
            // Kept so the book's pages still match; moved in proportion to the new length.
            let scale = old.duration > 0 ? new.duration / old.duration : 1
            result.chapters = old.chapters.map { AudioChapter(title: $0.title, start: min($0.start * scale, max(new.duration - 1, 0))) }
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
    /// Books to play as soon as their audio is back, and when that was asked.
    @ObservationIgnored private var playWhenReady: [UUID: Date] = [:]

    func bind(library: Library, settings: AppSettings, player: SpeechPlayer) {
        self.library = library
        self.settings = settings
        self.player = player
        reload()
    }

    /// Reads sources and what's on the phone again, as after restoring a backup.
    func reload() {
        guard let library else { return }
        sources = library.store.loadAudioSources()
        clearStaleStaging()
        refreshRemoved()
        removeFinishedIfAsked()
    }

    /// A restore cut off when the app was closed leaves a hidden staging folder: clear it when none is running.
    private func clearStaleStaging() {
        guard let library, !JobQueue.shared.downloads.contains(where: { $0.restoreFor != nil && $0.isActive }) else { return }
        for book in library.books where library.isAudio(book.id) {
            let folder = library.store.folder(for: book.id)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasPrefix(".restoring-") {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    /// No sound file of the book is left at all (as opposed to one part missing from the reader's own copy).
    private func nothingLeft(_ bookID: UUID) -> Bool {
        library?.store.audioFiles(for: bookID).isEmpty ?? false
    }

    /// Removed when any of the book's sound files is missing (a half-finished restore counts as removed).
    func refreshRemoved() {
        guard let library else { return }
        removed = Set(library.books.compactMap { book -> UUID? in
            guard let info = library.audioInfo(for: book.id) else { return nil }
            let folder = library.store.folder(for: book.id)
            let names = info.parts?.map(\.fileName) ?? [info.fileName]
            let missing = names.contains { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
            return missing ? book.id : nil
        })
    }

    func isRemoved(_ bookID: UUID) -> Bool { removed.contains(bookID) }

    /// A known free source, and not one made here with a Google voice (that would cost money to make again).
    func canDownloadAgain(_ bookID: UUID) -> Bool {
        guard let source = sources[bookID] else { return false }
        return BookFinder.isAllowedDownload(source.download) && library?.madeAudio.contains(bookID) != true
    }

    /// Removable without asking first: downloaded here, or a title match the reader confirmed.
    func isTrusted(_ bookID: UUID) -> Bool { canDownloadAgain(bookID) && sources[bookID]?.trusted == true }

    func record(_ source: AudioSource, for bookID: UUID) {
        guard library?.madeAudio.contains(bookID) != true, BookFinder.isAllowedDownload(source.download) else { return }
        sources[bookID] = source
        save()
    }

    /// The reader said a title match is their recording.
    func confirm(_ bookID: UUID) {
        guard sources[bookID] != nil else { return }
        sources[bookID]?.confirmed = true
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

    /// Deletes only the sound files of an audiobook that can be downloaded again, is trusted, and isn't playing.
    @discardableResult
    func removeDownload(_ bookID: UUID) -> Bool {
        guard let library, isTrusted(bookID), !isRemoved(bookID), player?.isActive(for: bookID) != true,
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
        for book in library.books where library.isAudio(book.id) && !isRemoved(book.id) && isTrusted(book.id) {
            guard let finished = library.finishedDate(book.id), now.timeIntervalSince(finished) >= 24 * 3600 else { continue }
            removeDownload(book.id)
        }
    }

    func suggestions(now: Date = Date()) -> [StorageSuggestions.Suggestion] {
        guard let library else { return [] }
        let candidates = library.books.filter { library.isAudio($0.id) }.map { book in
            let seconds = library.audioInfo(for: book.id)?.seconds ?? 0
            let opened = library.lastOpened[book.id]
            // An audiobook's chapter pages count as text, so "reading now" means actually started here.
            let recent = opened.map { now.timeIntervalSince($0) < Double(StorageSuggestions.untouchedDays) * 86_400 } ?? false
            let readingNow = library.isReadingNow(book.id) && recent && seconds >= 30
            return StorageSuggestions.Candidate(
                id: book.id, canDownloadAgain: isTrusted(book.id), downloaded: !isRemoved(book.id),
                finished: library.isFinished(book.id), readingNow: readingNow,
                seconds: seconds, lastOpened: opened, bytes: bytes(book.id))
        }
        return StorageSuggestions.suggestions(candidates, now: now)
    }

    // MARK: Downloading again

    /// Starts downloading a removed audiobook again; `play` starts it at the saved place when it's back.
    /// Returns a line for the reader.
    @discardableResult
    func downloadAgain(_ bookID: UUID, play: Bool) -> String {
        guard let library, let source = sources[bookID], let book = library.book(id: bookID),
              isTrusted(bookID) || nothingLeft(bookID) else {
            return "This audiobook isn't on the phone, and there's no free copy to download it from."
        }
        guard Connection.isOnline else { return "Not downloaded. Connect to download it." }
        let waitsForWiFi = settings?.downloadsWiFiOnly == true && Connection.isExpensive
        guard JobQueue.shared.restore(bookID, title: book.title, from: source) else {
            return "This download couldn't start. Try again."
        }
        if waitsForWiFi { return "Not downloaded. It downloads when you're on Wi-Fi." }
        if play { playWhenReady[bookID] = Date() }
        return play ? "Downloading \(book.title). It plays when it's ready." : "Downloading \(book.title)."
    }

    /// Called when the audio is back on the phone. Plays only if asked in the last 10 minutes, the app is open
    /// and nothing else is playing, so audio never starts on its own long after the tap.
    func restored(_ bookID: UUID) {
        refreshRemoved()
        guard let asked = playWhenReady.removeValue(forKey: bookID), Date().timeIntervalSince(asked) < 600,
              UIApplication.shared.applicationState == .active, player?.isPlaying != true,
              let seconds = library?.audioInfo(for: bookID)?.seconds else { return }
        player?.playNarrator(bookID: bookID, atSeconds: seconds)
    }

    func restoreFailed(_ bookID: UUID) {
        playWhenReady.removeValue(forKey: bookID)
        refreshRemoved()
    }

    /// Whether a fresh download may replace this book's sound: removed, downloadable again, not playing.
    func mayRestore(_ bookID: UUID) -> Bool {
        isRemoved(bookID) && canDownloadAgain(bookID) && (isTrusted(bookID) || nothingLeft(bookID))
            && player?.isActive(for: bookID) != true
    }

    // MARK: Finding sources for imported copies

    /// Looks up each imported audiobook with no source on LibriVox (titles only are sent), and keeps a link only
    /// for a close match. Returns how many were matched and how many were looked up.
    func findSources() async -> (matched: Int, checked: Int, failed: Int) {
        guard let library, !finding else { return (0, 0, 0) }
        finding = true
        defer { finding = false }
        var matched = 0, checked = 0, failed = 0
        let books = library.books.filter { library.isAudio($0.id) && sources[$0.id] == nil && !library.madeAudio.contains($0.id) }
        for book in books {
            guard let info = library.audioInfo(for: book.id) else { continue }
            let query = AudioMatch.query(for: book.title)
            guard !query.isEmpty else { continue }
            checked += 1
            guard let results = try? await BookFinder.librivox(query) else { failed += 1; continue }
            if let hit = AudioMatch.only(results, title: book.title, author: library.author(of: book.id),
                                         duration: info.duration, parts: info.parts?.count) {
                record(AudioSource(id: hit.id, download: hit.download, match: .title, date: Date(),
                                   title: "\(hit.title), \(hit.author)"), for: book.id)
                matched += 1
            }
        }
        return (matched, checked, failed)
    }
}
