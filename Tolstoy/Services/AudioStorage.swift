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
    /// The reader's folder and the audiobooks kept in it (0.57.0).
    private(set) var folder = AudioFolderStore()
    /// Audiobooks being moved to, or copied back from, the folder.
    private(set) var busy: Set<UUID> = []
    /// Audiobooks added from the folder without downloading, until their first play (0.61.9).
    var folderBooks: [UUID: FolderBook] = [:]
    /// Links made by the last add from the folder, for Undo (0.61.10).
    var lastAutoLinks: [(audio: UUID, text: UUID)] = []
    /// The last thing to tell the reader about storage (shown in Settings → Storage).
    var message: String?

    private weak var library: Library?
    private weak var settings: AppSettings?
    private weak var player: SpeechPlayer?
    /// Books to play as soon as their audio is back, and when that was asked.
    @ObservationIgnored private var playWhenReady: [UUID: Date] = [:]
    /// Asked for from the car or Keep listening (0.61.0): these may start when ready with the app in the background,
    /// still only within 10 minutes and only when nothing else is playing.
    @ObservationIgnored private var askedAway: Set<UUID> = []

    /// Marks the next download of this book as asked for from CarPlay or Keep listening.
    func askFromAway(_ bookID: UUID) { askedAway.insert(bookID) }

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
        folder = library.store.loadAudioFolder()
        folderBooks = library.store.loadFolderBooks()
        clearStaleStaging()
        refreshRemoved()
        removeFinishedIfAsked()
    }

    /// A restore cut off when the app was closed leaves a hidden staging folder: clear it when none is running.
    private func clearStaleStaging() {
        guard let library, busy.isEmpty,
              !JobQueue.shared.downloads.contains(where: { $0.restoreFor != nil && $0.isActive }) else { return }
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

    /// Removable without asking first: downloaded here, or a title match the reader confirmed. A copy in the reader's
    /// folder never counts: removing that one checks the folder first and asks (`removeKeepingFolderCopy`), and it
    /// is never suggested or removed automatically.
    func isTrusted(_ bookID: UUID) -> Bool {
        canDownloadAgain(bookID) && sources[bookID]?.trusted == true
    }

    func inFolder(_ bookID: UUID) -> Bool { folder.copies[bookID.uuidString] != nil || folderBooks[bookID] != nil }

    var hasFolder: Bool { folder.bookmark != nil }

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

    /// Forgets a deleted book's source and folder record (the files in the reader's folder stay).
    func forget(_ bookID: UUID) {
        if sources.removeValue(forKey: bookID) != nil { save() }
        if folder.copies.removeValue(forKey: bookID.uuidString) != nil { try? library?.store.saveAudioFolder(folder) }
        if folderBooks.removeValue(forKey: bookID) != nil { try? library?.store.saveFolderBooks(folderBooks) }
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
    /// One line for CarPlay rows (0.61.0): nil when the audiobook is on the phone.
    func carStatus(_ bookID: UUID) -> String? {
        if let job = JobQueue.shared.downloads.last(where: { $0.restoreFor == bookID && $0.isActive }) {
            let percent = job.fraction.map { " \(Int(($0 * 100).rounded(.down)))%" } ?? ""
            return "Downloading\(percent) · plays when ready"
        }
        guard isRemoved(bookID) else { return nil }
        if inFolder(bookID) { return "In your folder" }
        guard sources[bookID] != nil else { return "Not on the phone" }
        if settings?.downloadsWiFiOnly == true && Connection.isExpensive { return "Downloads on Wi-Fi" }
        return "Not downloaded"
    }

    func downloadAgain(_ bookID: UUID, play: Bool, wifiOnly: Bool = false) -> String {
        if folderBooks[bookID] != nil { return fetchFolderBook(bookID, play: play) }
        if inFolder(bookID) { return fetchFromFolder(bookID, play: play) }
        guard let library, let source = sources[bookID], let book = library.book(id: bookID),
              isTrusted(bookID) || nothingLeft(bookID) else {
            return "This audiobook isn't on the phone, and there's no free copy to download it from."
        }
        guard Connection.isOnline else { return "Not downloaded. Connect to download it." }
        let waitsForWiFi = settings?.downloadsWiFiOnly == true && Connection.isExpensive
        guard JobQueue.shared.restore(bookID, title: book.title, from: source, wifiOnly: wifiOnly) else {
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
        let away = askedAway.remove(bookID) != nil
        guard let asked = playWhenReady.removeValue(forKey: bookID), Date().timeIntervalSince(asked) < 600,
              UIApplication.shared.applicationState == .active || (away && (PlayerHub.carPlayConnected || PlayerHub.lastAskedAway(within: 600))),
              player?.isPlaying != true,
              let seconds = library?.audioInfo(for: bookID)?.seconds else { return }
        player?.playNarrator(bookID: bookID, atSeconds: seconds)
    }

    func restoreFailed(_ bookID: UUID) {
        playWhenReady.removeValue(forKey: bookID)
        askedAway.remove(bookID)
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
        let books = library.books.filter { library.isAudio($0.id) && sources[$0.id] == nil && !library.madeAudio.contains($0.id) && folderBooks[$0.id] == nil }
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

// MARK: - Your folder (0.57.0)

extension AudioStorage {
    /// Remembers the folder the reader chose in Files (a security-scoped bookmark, as Backup does).
    @discardableResult
    func chooseFolder(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return "Tolstoy couldn't keep access to that folder. Choose it again, or pick another."
        }
        let previous = folder
        folder.bookmark = data
        folder.name = url.lastPathComponent
        // Records are checked against the new folder: one whose files aren't there is dropped while the audiobook is
        // still on the phone; a removed one keeps its record (Copy back then says what's missing).
        for (key, copy) in folder.copies {
            guard let id = UUID(uuidString: key), !isRemoved(id) else { continue }
            if (try? FolderIO.stillThere(copy, under: url)) == nil { folder.copies.removeValue(forKey: key) }
        }
        do {
            try library?.store.saveAudioFolder(folder)
        } catch {
            folder = previous
            return "Couldn't save the folder choice. Try again."
        }
        return nil
    }

    func saveFolderFile() { try? library?.store.saveAudioFolder(folder) }

    func resolvedFolder() -> URL? {
        guard let data = folder.bookmark else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            folder.bookmark = fresh
            saveFolderFile()
        }
        return url
    }

    /// Copies an audiobook's sound files to the folder, reads each back and checks it against the original, and
    /// records it. Nothing on the phone is removed here: that's a separate step (`removeKeepingFolderCopy`), once the
    /// folder's app has uploaded it. Returns a line for the reader.
    func moveToFolder(_ bookID: UUID) async -> String {
        guard let library, let book = library.book(id: bookID), library.isAudio(bookID) else { return "This isn't an audiobook." }
        guard let base = resolvedFolder() else { return (hasFolder ? FolderIO.Failure.noAccess : .noFolder).errorDescription ?? "" }
        guard !isRemoved(bookID), !busy.contains(bookID), player?.isActive(for: bookID) != true else {
            return "This audiobook is playing or busy. Try again when it isn't."
        }
        let local = library.store.audioFiles(for: bookID)
        guard !local.isEmpty else { return "There's no sound on the phone to move." }
        busy.insert(bookID)
        defer { busy.remove(bookID) }
        let sub = FolderIO.subfolderName(title: book.title, id: bookID)
        do {
            let files = try await Task.detached(priority: .userInitiated) { () throws -> [FolderFile] in
                let scoped = base.startAccessingSecurityScopedResource()
                defer { if scoped { base.stopAccessingSecurityScopedResource() } }
                guard FileManager.default.fileExists(atPath: base.path) else { throw FolderIO.Failure.noAccess }
                let target = base.appendingPathComponent(sub, isDirectory: true)
                try FolderIO.coordinatedCreateFolder(target)
                var files: [FolderFile] = []
                for url in local {
                    guard let sha = FileFingerprint.of(url) else { throw FolderIO.Failure.mismatch(url.lastPathComponent) }
                    let dest = target.appendingPathComponent(url.lastPathComponent)
                    try FolderIO.coordinatedCopy(from: url, to: dest)
                    guard FolderIO.coordinatedHash(dest) == sha else { throw FolderIO.Failure.mismatch(url.lastPathComponent) }
                    let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    files.append(FolderFile(path: "\(sub)/\(url.lastPathComponent)", local: url.lastPathComponent, sha: sha, size: size))
                }
                return files
            }.value
            folder.copies[bookID.uuidString] = FolderCopy(files: files, date: Date())
            do {
                try library.store.saveAudioFolder(folder)
            } catch {
                folder.copies.removeValue(forKey: bookID.uuidString)
                return "Copied, but Tolstoy couldn't record it. It stays on the phone."
            }
            return "Copied \(book.title) to \(folder.name ?? "your folder"). Once it shows there, Remove frees the space."
        } catch {
            refreshRemoved()
            return (error as? LocalizedError)?.errorDescription ?? "Couldn't move it to your folder. Nothing was removed."
        }
    }

    /// Removes the phone's copy of an audiobook kept in the folder, after checking every recorded file is listed there
    /// at its size and not still uploading. Deletes only the recorded files, and only if each is unchanged on the phone.
    func removeKeepingFolderCopy(_ bookID: UUID) async -> String {
        guard let library, let book = library.book(id: bookID), let copy = folder.copies[bookID.uuidString] else {
            return "This audiobook isn't in your folder."
        }
        guard !isRemoved(bookID), !busy.contains(bookID), player?.isActive(for: bookID) != true else {
            return "This audiobook is playing or busy. Try again when it isn't."
        }
        guard let base = resolvedFolder() else { return FolderIO.Failure.noAccess.errorDescription ?? "" }
        busy.insert(bookID)
        defer { busy.remove(bookID) }
        let bookFolder = library.store.folder(for: bookID)
        do {
            try await Task.detached(priority: .userInitiated) {
                let scoped = base.startAccessingSecurityScopedResource()
                defer { if scoped { base.stopAccessingSecurityScopedResource() } }
                guard scoped || FileManager.default.isReadableFile(atPath: base.path) else { throw FolderIO.Failure.noAccess }
                try FolderIO.stillThere(copy, under: base)
            }.value
            guard player?.isActive(for: bookID) != true else { return "It's playing now, so it stays on the phone." }
            // Only the files that were copied, and only if each is the size it was.
            for file in copy.files {
                let url = bookFolder.appendingPathComponent(file.local)
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
                guard file.size == nil || file.size == size else {
                    return "\(file.local) changed on the phone since it was copied. Move it to your folder again first."
                }
            }
            for file in copy.files {
                try? FileManager.default.removeItem(at: bookFolder.appendingPathComponent(file.local))
            }
            refreshRemoved()
            return "Removed \(book.title) from the phone. Play copies it back from \(folder.name ?? "your folder")."
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "Couldn't check your folder. Nothing was removed."
        }
    }

    /// Copies an audiobook back from the folder, checks every file, then puts it in place. The file names are the
    /// ones it had, so its chapters and place are unchanged.
    fileprivate func fetchFromFolder(_ bookID: UUID, play: Bool) -> String {
        guard let library, let book = library.book(id: bookID), let copy = folder.copies[bookID.uuidString] else {
            return "This audiobook isn't in your folder."
        }
        guard let base = resolvedFolder() else { return FolderIO.Failure.noAccess.errorDescription ?? "" }
        if busy.contains(bookID) { return "Copying \(book.title) from your folder." }
        busy.insert(bookID)
        if play { playWhenReady[bookID] = Date() }
        let bookFolder = library.store.folder(for: bookID)
        let store = library.store
        Task { @MainActor in
            defer { busy.remove(bookID) }
            let staging = bookFolder.appendingPathComponent(".restoring-\(UUID().uuidString)", isDirectory: true)
            do {
                try await Task.detached(priority: .userInitiated) {
                    let scoped = base.startAccessingSecurityScopedResource()
                    defer { if scoped { base.stopAccessingSecurityScopedResource() } }
                    // Not intermediate: a book deleted meanwhile isn't recreated as an empty folder.
                    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
                    for file in copy.files {
                        let source = base.appendingPathComponent(file.path)
                        let dest = staging.appendingPathComponent(file.local)
                        try FolderIO.coordinatedCopy(from: source, to: dest)
                        guard FileFingerprint.of(dest) == file.sha else { throw FolderIO.Failure.mismatch(file.path) }
                    }
                }.value
                // Still wanted, still removed, not playing: then swap in.
                guard self.library?.book(id: bookID) != nil, self.isRemoved(bookID), self.player?.isActive(for: bookID) != true else {
                    try? FileManager.default.removeItem(at: staging)
                    self.restoreFailed(bookID)
                    return
                }
                try await Task.detached(priority: .userInitiated) {
                    try store.removeAudioFiles(for: bookID)
                    for file in copy.files {
                        try FileManager.default.moveItem(at: staging.appendingPathComponent(file.local),
                                                         to: bookFolder.appendingPathComponent(file.local))
                    }
                    try? FileManager.default.removeItem(at: staging)
                }.value
                self.restored(bookID)
            } catch {
                try? FileManager.default.removeItem(at: staging)
                self.restoreFailed(bookID)
                let line = (error as? LocalizedError)?.errorDescription ?? "Couldn't copy it back from your folder."
                self.message = line
                self.player?.say(line)
            }
        }
        return play ? "Copying \(book.title) from your folder. It plays when it's ready." : "Copying \(book.title) from your folder."
    }

    /// Finds audiobooks already in the folder: each of a book's files must have a folder file of the same size and
    /// the same SHA-256. Only files of a matching size are downloaded and read. Nothing is removed.
    func findInFolder() async -> String {
        guard let library else { return "" }
        guard let base = resolvedFolder() else { return (hasFolder ? FolderIO.Failure.noAccess : .noFolder).errorDescription ?? "" }
        let candidates = library.books.filter {
            library.isAudio($0.id) && !inFolder($0.id) && !isRemoved($0.id) && !busy.contains($0.id)
        }.map { (id: $0.id, files: library.store.audioFiles(for: $0.id)) }
        guard !candidates.isEmpty else { return "Every audiobook on the phone is already in your folder." }
        guard !finding else { return "Already looking." }
        finding = true
        defer { finding = false }
        let found: [(UUID, [FolderFile])] = await Task.detached(priority: .userInitiated) {
            let scoped = base.startAccessingSecurityScopedResource()
            defer { if scoped { base.stopAccessingSecurityScopedResource() } }
            let inFolder = FolderIO.audioFiles(under: base)
            var hashes: [String: String] = [:]
            var matched: [(UUID, [FolderFile])] = []
            for book in candidates {
                let local = book.files.map { url in
                    (name: url.lastPathComponent,
                     size: Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1),
                     sha: { FileFingerprint.of(url) })
                }
                let there = inFolder.map { file in
                    (path: file.path, size: file.size, sha: { () -> String? in
                        if let known = hashes[file.path] { return known }
                        let value = FolderIO.coordinatedHash(file.url)
                        if let value { hashes[file.path] = value }
                        return value
                    })
                }
                if let files = FolderIO.match(local: local, folder: there) { matched.append((book.id, files)) }
            }
            return matched
        }.value
        let before = folder
        for (id, files) in found { folder.copies[id.uuidString] = FolderCopy(files: files, date: Date()) }
        if !found.isEmpty {
            do { try library.store.saveAudioFolder(folder) } catch {
                folder = before
                return "Found some, but Tolstoy couldn't record them. Try again."
            }
        }
        return found.isEmpty ? "None of your audiobooks are in \(folder.name ?? "your folder") yet."
            : "Found \(Plural.count(found.count, "audiobook", "audiobooks")) in \(folder.name ?? "your folder"). Each can be removed from the phone once it shows there."
    }
}

// MARK: Books added from the folder without downloading (0.61.9)

extension AudioStorage {
    struct FolderCandidate: Identifiable {
        var book: SplitBook
        var paths: [String]
        var title: String
        var id: String { book.id }
        var size: Int64 { book.listedSizes.reduce(0, +) }
    }

    /// Audiobooks in the folder that aren't in the library: listing only, nothing is downloaded. Leaves out Tolstoy's
    /// own copies, books already added (from the folder or from backup folders) and titles already in the library as
    /// audiobooks.
    /// Folders of numbered tracks found by the last folder listing (0.74.1).
    @ObservationIgnored private(set) var trackFolders: [TrackFolder] = []

    func folderCandidates() async -> (found: [FolderCandidate], problems: [(name: String, reason: String)], note: String?) {
        guard let library else { return ([], [], nil) }
        guard let base = resolvedFolder() else { return ([], [], (hasFolder ? FolderIO.Failure.noAccess : .noFolder).errorDescription) }
        let ownPaths = Set(folder.copies.values.flatMap { $0.files.map(\.path) })
        let added = Set(library.store.loadSplitImports().keys).union(folderBooks.values.map(\.key))
        let audiobookTitles = library.books.filter { library.isAudio($0.id) }.map(\.title)
        let listed = await Task.detached(priority: .userInitiated) { () -> (books: [SplitBook], problems: [(name: String, reason: String)], root: String) in
            let scoped = base.startAccessingSecurityScopedResource()
            defer { if scoped { base.stopAccessingSecurityScopedResource() } }
            let found = SplitImport.find(in: [base])
            return (found.books, found.problems, base.resolvingSymlinksInPath().standardizedFileURL.path)
        }.value
        var out: [FolderCandidate] = []
        // 0.73.0: Tolstoy's own folder copies ("Tolstoy - Title - 1a2b3c4d/part-001.mp3") are never new books, even
        // when their record was lost; and a folder of numbered pieces is one audiobook, never 200, so it's left to
        // Add a book › From Files (pick all its files) and named in the note.
        func relative(_ url: URL) -> String {
            let full = url.resolvingSymlinksInPath().standardizedFileURL.path
            return full.hasPrefix(listed.root + "/") ? String(full.dropFirst(listed.root.count + 1)) : url.lastPathComponent
        }
        func bookTitle(of book: SplitBook) -> String { (SplitImport.outputName(for: book.name) as NSString).deletingPathExtension }
        var partsPerFolder: [String: Int] = [:]
        for book in listed.books where LooseParts.isPartTitle(bookTitle(of: book)) {
            partsPerFolder[((book.pieces.first.map(relative) ?? "") as NSString).deletingLastPathComponent, default: 0] += 1
        }
        var leftOut = Set<String>()
        var trackGroups: [String: [URL]] = [:]
        for book in listed.books where !added.contains(book.id) {
            let paths = book.pieces.map(relative)
            guard !paths.contains(where: ownPaths.contains) else { continue }
            let folderPath = ((paths.first ?? "") as NSString).deletingLastPathComponent
            if folderPath.split(separator: "/").contains(where: { LooseParts.tolstoyCopy(String($0)) != nil }) { continue }
            let title = bookTitle(of: book)
            if LooseParts.isPartTitle(title), partsPerFolder[folderPath, default: 0] >= 2 {
                if folderPath.isEmpty {
                    leftOut.insert(folder.name ?? "your folder")
                } else {
                    trackGroups[folderPath, default: []].append(contentsOf: book.pieces)
                }
                continue
            }
            guard !audiobookTitles.contains(where: { TitleMatch.same($0, title) }) else { continue }
            out.append(FolderCandidate(book: book, paths: paths, title: title))
        }
        // 0.74.1: a folder of numbered tracks is offered as one audiobook (copied in and joined when added).
        trackFolders = trackGroups.compactMap { path, urls -> TrackFolder? in
            let title = FolderScanner.clean((path as NSString).lastPathComponent)
            guard !audiobookTitles.contains(where: { FolderScanner.sameBook($0, title) }) else { return nil }
            let ordered = urls.sorted { LooseParts.number(in: ($0.lastPathComponent as NSString).deletingPathExtension)
                < LooseParts.number(in: ($1.lastPathComponent as NSString).deletingPathExtension) }
            return TrackFolder(id: path, title: title, files: ordered)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        var note: String? = out.isEmpty && listed.problems.isEmpty && trackFolders.isEmpty ? "Every audiobook in \(folder.name ?? "your folder") is already in your library." : nil
        if !leftOut.isEmpty {
            let names = leftOut.sorted().prefix(3).map { "“\($0)”" }.joined(separator: ", ")
            note = "Left out numbered pieces in \(names)\(leftOut.count > 3 ? " and \(leftOut.count - 3) more" : ""): each folder is probably one audiobook. To add one as a single book, use Add a book › From Files, open the folder and pick all its files."
        }
        return (out, listed.problems, note)
    }

    /// Adds the chosen books to the library as audiobooks that stay in the folder until played. Returns a line.
    func addFromFolder(_ chosen: [FolderCandidate]) -> String {
        guard let library, !chosen.isEmpty else { return "" }
        guard let base = resolvedFolder() else { return FolderIO.Failure.noAccess.errorDescription ?? "" }
        let scoped = base.startAccessingSecurityScopedResource()
        defer { if scoped { base.stopAccessingSecurityScopedResource() } }
        var done = library.store.loadSplitImports()
        var added = 0
        var addedIDs: [UUID] = []
        for item in chosen {
            let ext = (item.book.name as NSString).pathExtension.lowercased()
            let fileName = "source.\(AudiobookReader.extensions.contains(ext) ? ext : "m4b")"
            guard let book = try? library.addFolderAudiobook(title: item.title, fileName: fileName, cover: item.book.cover) else { continue }
            folderBooks[book.id] = FolderBook(name: item.book.name, paths: item.paths, sizes: item.book.listedSizes, key: item.book.id)
            done[item.book.id] = book.id
            do {
                try library.store.saveFolderBooks(folderBooks)
            } catch {
                // Not recorded: take the entry back out rather than leave a book that can't be fetched.
                folderBooks.removeValue(forKey: book.id)
                done.removeValue(forKey: item.book.id)
                library.delete(bookID: book.id)
                continue
            }
            added += 1
            addedIDs.append(book.id)
        }
        try? library.store.saveSplitImports(done)
        refreshRemoved()
        guard added > 0 else { return "Nothing was added. Try again." }
        // 0.61.10: authors from the Audible export, then links with the only matching ebook or paper book.
        library.fillAudiobookAuthorsFromAudible()
        let linked = library.autoLinkAudiobooks(among: Set(addedIDs))
        lastAutoLinks = linked
        return "Added \(Plural.count(added, "audiobook", "audiobooks"))"
            + (linked.isEmpty ? "" : ", \(linked.count) linked with your other copies")
            + ". They stay in \(folder.name ?? "your folder") until you play them."
    }

    /// Ready before you leave (0.71.0, Graham approved 2026-12-20): when the app opens (any network, Graham: "WiFi
    /// doesn't matter"; the Wi-Fi only setting still applies), the recordings of the
    /// unfinished book last listened to and of the first unfinished book in the reading order come back to the phone
    /// if they were removed to save space or kept only in the reader's folder, so starting one in the car never waits
    /// on a download. Finished books are left alone.
    func prepareAhead() {
        guard let library, Connection.isOnline else { return }
        let firstUnfinished = library.visibleWantOrder.first { !library.isFinished($0) }
        let last = SpeechPlayer.lastBook(library: library).flatMap { library.isFinished($0) ? nil : $0 }
        for id in Self.aheadCandidates(last: last, firstWanted: firstUnfinished,
                                       audioFor: { library.isAudio($0) ? $0 : library.pairedAudio(forText: $0) })
        where isRemoved(id) && !busy.contains(id) && !library.isFinished(id) {
            ListeningLog.shared.add("Getting \(library.book(id: id)?.title ?? "a book") ready")
            _ = downloadAgain(id, play: false)
        }
    }

    /// The recordings to have on the phone: the last book's and the first wanted book's, each once.
    nonisolated static func aheadCandidates(last: UUID?, firstWanted: UUID?, audioFor: (UUID) -> UUID?) -> [UUID] {
        var result: [UUID] = []
        for id in [last, firstWanted].compactMap({ $0 }) {
            if let audio = audioFor(id), !result.contains(audio) { result.append(audio) }
        }
        return result
    }

    /// First play of a folder audiobook: copies (or joins) it from the folder, checks the size against the folder's
    /// listing and that it opens with a length, puts it in place, fills in length and chapters. The folder is only read.
    func fetchFolderBook(_ bookID: UUID, play: Bool) -> String {
        guard let library, let book = library.book(id: bookID), let entry = folderBooks[bookID],
              let info = library.audioInfo(for: bookID) else { return "This audiobook isn't in your folder." }
        guard let base = resolvedFolder() else { return FolderIO.Failure.noAccess.errorDescription ?? "" }
        if busy.contains(bookID) { return "Copying \(book.title) from your folder." }
        busy.insert(bookID)
        if play { playWhenReady[bookID] = Date() }
        let bookFolder = library.store.folder(for: bookID)
        let fileName = info.fileName
        Task { @MainActor in
            defer { busy.remove(bookID) }
            let staging = bookFolder.appendingPathComponent(".restoring-\(UUID().uuidString)", isDirectory: true)
            do {
                let content = try await Task.detached(priority: .userInitiated) { () throws -> AudiobookReader.Content in
                    let scoped = base.startAccessingSecurityScopedResource()
                    defer { if scoped { base.stopAccessingSecurityScopedResource() } }
                    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
                    let output = staging.appendingPathComponent(fileName)
                    let sources = entry.paths.map { base.appendingPathComponent($0) }
                    let listed = entry.sizes.allSatisfy { $0 > 0 } ? entry.sizes.reduce(0, +) : 0
                    if sources.count == 1 && SplitImport.pieceNumber(entry.paths[0]) == nil {
                        try FolderIO.coordinatedCopy(from: sources[0], to: output)
                    } else {
                        _ = try SplitImport.join(sources, into: output, expected: listed) { _ in }
                    }
                    let size = Int64((try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    guard size > 0, listed == 0 || size == listed else { throw FolderIO.Failure.mismatch(entry.name) }
                    return try await AudiobookReader.read(output, precise: true)
                }.value
                guard content.duration > 0 else { throw FolderIO.Failure.mismatch(entry.name) }
                // Still in the library and still waiting for its sound: then put it in place.
                guard library.book(id: bookID) != nil, folderBooks[bookID] != nil else {
                    try? FileManager.default.removeItem(at: staging)
                    restoreFailed(bookID)
                    return
                }
                try FileManager.default.moveItem(at: staging.appendingPathComponent(fileName), to: bookFolder.appendingPathComponent(fileName))
                try? FileManager.default.removeItem(at: staging)
                var filled = AudioInfo(fileName: fileName, duration: content.duration, chapters: content.chapters)
                filled.seconds = info.seconds
                try library.finishFolderAudiobook(bookID, info: filled)
                if let cover = content.cover, !FileManager.default.fileExists(atPath: library.store.coverURL(for: bookID).path) {
                    try? cover.write(to: library.store.coverURL(for: bookID), options: [.atomic])
                }
                folderBooks.removeValue(forKey: bookID)
                try? library.store.saveFolderBooks(folderBooks)
                restored(bookID)
            } catch {
                try? FileManager.default.removeItem(at: staging)
                restoreFailed(bookID)
                let line = (error as? LocalizedError)?.errorDescription ?? "Couldn't copy it from your folder."
                message = line
                player?.say(line)
            }
        }
        return play ? "Copying \(book.title) from your folder. It plays when it's ready." : "Copying \(book.title) from your folder."
    }
}

// MARK: Books in the folder that aren't in Tolstoy (0.68.0)

extension AudioStorage {
    /// What a look in the reader's folder found: audiobooks (added without downloading) and ebooks and PDFs (copied
    /// in when added). Listing only; nothing is opened, downloaded or changed.
    struct FolderScan: Identifiable {
        let id = UUID()
        var audiobooks: [FolderCandidate] = []
        var documents: [URL] = []
        var tracks: [TrackFolder] = []
        var count: Int { audiobooks.count + documents.count + tracks.count }
        /// Names in the scan, so a "Not now" holds until something new appears.
        var signature: String {
            (audiobooks.map(\.id) + documents.map(\.lastPathComponent) + tracks.map(\.id)).sorted().joined(separator: "|")
        }
    }

    /// A folder of numbered tracks ("Track 01.mp3" …): one audiobook (0.74.1).
    struct TrackFolder: Identifiable, Equatable {
        var id: String
        var title: String
        var files: [URL]
    }

    /// EPUBs and PDFs in the folder (two levels down at most) whose names don't match a book already in the library.
    /// 0.69.1: matched against every book in any format, so an audiobook's companion PDF ("Title [ASIN] (4).pdf",
    /// as Audible backups name them) counts as that book; one file per title is listed.
    func folderDocuments() async -> [URL] {
        guard let library, let base = resolvedFolder() else { return [] }
        let known = library.books.map(\.title)
        let authors = library.books.map { library.author(of: $0.id) ?? "" }
        let found = await Task.detached(priority: .utility) { () -> [URL] in
            let scoped = base.startAccessingSecurityScopedResource()
            defer { if scoped { base.stopAccessingSecurityScopedResource() } }
            return FolderScanner.documents(under: base)
        }.value
        var seen: Set<String> = []
        let byTitle = found.filter { url in
            let title = FolderScanner.title(of: url)
            guard !known.indices.contains(where: { FolderScanner.sameBook(known[$0], title)
                || FolderScanner.sameBookWithAuthor(title: known[$0], author: authors[$0], fileTitle: title) }) else { return false }
            return seen.insert(title.lowercased()).inserted
        }
        // 0.73.0 (Graham, 2026-12-21: books he'd already added kept coming back as new): a file whose name doesn't
        // look like its title ("2015.234444.What-Life.epub") is matched by its contents, the same fingerprint the
        // library keeps of every file it took in. Downloaded files only; read on the phone, remembered by path,
        // size and date so each file is read once.
        let prints = Set(library.fingerprints.values)
        guard !prints.isEmpty, !byTitle.isEmpty else { return byTitle }
        let cache = FolderPrintCache.shared
        return await Task.detached(priority: .utility) { () -> [URL] in
            let scoped = base.startAccessingSecurityScopedResource()
            defer { if scoped { base.stopAccessingSecurityScopedResource() } }
            return byTitle.filter { url in
                guard FolderScanner.realURL(url) == url, let print = cache.print(of: url) else { return true }
                return !prints.contains(print)
            }
        }.value
    }

    func scanFolder() async -> FolderScan? {
        guard hasFolder else { return nil }
        let audio = await folderCandidates().found
        let docs = await folderDocuments()
        return FolderScan(audiobooks: audio, documents: docs, tracks: trackFolders)
    }
}

/// Fingerprints of folder files, kept for the session by path, size and modification date (0.73.0).
final class FolderPrintCache: @unchecked Sendable {
    static let shared = FolderPrintCache()
    private let lock = NSLock()
    private var prints: [String: (size: Int, date: Date, print: String)] = [:]

    func print(of url: URL) -> String? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard let size = values?.fileSize, let date = values?.contentModificationDate else { return nil }
        lock.lock()
        if let hit = prints[url.path], hit.size == size, hit.date == date { lock.unlock(); return hit.print }
        lock.unlock()
        guard let print = FileFingerprint.of(url) else { return nil }
        lock.lock(); prints[url.path] = (size, date, print); lock.unlock()
        return print
    }
}

/// Listing the reader's folder for ebooks and PDFs (0.68.0). Reads names only; iCloud placeholders
/// (`.name.pdf.icloud`) count under their real name.
enum FolderScanner {
    static let documentExtensions: Set<String> = ["epub", "pdf"]

    /// 0.74.1: four levels down (was two), for folders like Books/Author/Title/book.epub.
    static func documents(under base: URL, maxDepth: Int = 4) -> [URL] {
        var out: [URL] = []
        func walk(_ dir: URL, depth: Int) {
            guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                                          options: []) else { return }
            for url in items {
                let name = url.lastPathComponent
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    if depth < maxDepth, !name.hasPrefix(".") { walk(url, depth: depth + 1) }
                    continue
                }
                if documentExtensions.contains(realURL(url).pathExtension.lowercased()) { out.append(url) }
            }
        }
        walk(base, depth: 0)
        return out.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// `.Book.pdf.icloud` (not downloaded yet) stands for `Book.pdf` beside it.
    static func realURL(_ url: URL) -> URL {
        let name = url.lastPathComponent
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return url }
        return url.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
    }

    /// The book's title from a file name, without what backups add: "[B005TKKCWC]" (an Audible ASIN or other
    /// bracketed tag), a copy number "(4)", "(Unabridged)", and underscores.
    static func title(of url: URL) -> String {
        clean((realURL(url).lastPathComponent as NSString).deletingPathExtension)
    }

    /// The same book for the folder check (0.69.4): titles compared without punctuation, case or a leading "The",
    /// whole; or one is the other's main title followed by more words, as when a library title lost its colon
    /// ("The Yes Brain How to Cultivate…" and "The Yes Brain: How to Cultivate…"). The main title must be two words
    /// or more, so "Dune" doesn't swallow "Dune Messiah".
    static func sameBook(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> [String] {
            let w = clean(s).lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            return w.first == "the" && w.count > 1 ? Array(w.dropFirst()) : w
        }
        func mainWords(_ s: String) -> [String] { words(TitleText.main(clean(s))) }
        let wa = words(a), wb = words(b)
        guard !wa.isEmpty, !wb.isEmpty else { return false }
        if wa == wb || TitleMatch.same(a, b) { return true }
        for (main, whole) in [(mainWords(a), wb), (mainWords(b), wa)] where main.count >= 2 && main.count < whole.count {
            if Array(whole.prefix(main.count)) == main, whole.count > main.count, mainWords(a) != words(a) || mainWords(b) != words(b) {
                return true
            }
        }
        return false
    }

    /// A file named with the author before or after the title (0.74.0, "Eighteen-Upbuilding-Discourses-Kierkegaard"):
    /// the title's words, with every other word part of the author's name. Without an author on file, a single
    /// extra last word is allowed only when the title is three words or more.
    static func sameBookWithAuthor(title: String, author: String, fileTitle: String) -> Bool {
        func words(_ s: String) -> [String] {
            clean(s).lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        }
        let t = words(title), f = words(fileTitle), a = Set(words(author))
        guard t.count >= 2, f.count > t.count else { return false }
        let extra: [String]
        if Array(f.prefix(t.count)) == t { extra = Array(f.dropFirst(t.count)) }
        else if Array(f.suffix(t.count)) == t { extra = Array(f.dropLast(t.count)) }
        else { return false }
        if !a.isEmpty { return extra.allSatisfy { a.contains($0) || $0 == "by" } }
        return t.count >= 3 && extra.count == 1
    }

    /// A title without bracketed tags, copy numbers, "(Unabridged)" and underscores.
    static func clean(_ title: String) -> String {
        var name = title.replacingOccurrences(of: "_", with: " ")
        for pattern in [#"\[[^\]]*\]"#, #"\((?:\d{1,3}|unabridged|abridged)\)"#] {
            name = name.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        name = name.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return name.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–")))
    }
}

// MARK: Switch: the old recording's copy in the folder (0.69.0)

extension AudioStorage {
    /// After Switch's ten seconds, the old recording's files in the reader's folder go to Recently Deleted (iCloud
    /// Drive keeps them 30 days). Where the provider has no trash, they're moved into a "Removed by Tolstoy" folder
    /// beside them for the reader to empty. Only the files Tolstoy recorded for that book, never anything else.
    /// Graham allowed this on 2026-12-16; it is the only change Tolstoy makes in the folder.
    func trashFolderCopy(of bookID: UUID) {
        let paths = (folder.copies[bookID.uuidString]?.files.map(\.path) ?? []) + (folderBooks[bookID]?.paths ?? [])
        guard !paths.isEmpty, let base = resolvedFolder() else { return }
        Task.detached(priority: .utility) {
            let scoped = base.startAccessingSecurityScopedResource()
            defer { if scoped { base.stopAccessingSecurityScopedResource() } }
            for path in Set(paths) { FolderTrash.remove(base.appendingPathComponent(path), under: base) }
        }
    }
}

enum FolderTrash {
    static let asideFolder = "Removed by Tolstoy"

    /// Trashes one file through Files (coordinated); if the provider can't, moves it aside. Never deletes outright,
    /// and never touches a path outside the folder.
    static func remove(_ url: URL, under base: URL) {
        let root = base.standardizedFileURL.path
        guard url.standardizedFileURL.path.hasPrefix(root + "/"),
              FileManager.default.fileExists(atPath: url.path) else { return }
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [.forDeleting], error: &error) { target in
            if (try? FileManager.default.trashItem(at: target, resultingItemURL: nil)) != nil { return }
            let aside = base.appendingPathComponent(asideFolder, isDirectory: true)
            try? FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
            var dest = aside.appendingPathComponent(target.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) {
                dest = aside.appendingPathComponent("\(UUID().uuidString.prefix(6)) \(target.lastPathComponent)")
            }
            try? FileManager.default.moveItem(at: target, to: dest)
        }
    }
}
