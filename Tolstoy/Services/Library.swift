import Foundation
import UIKit
import Observation
import PDFKit

enum LibraryError: LocalizedError {
    case unreadablePDF
    case emptyPDF

    var errorDescription: String? {
        switch self {
        case .unreadablePDF: return "That file couldn't be opened as a PDF."
        case .emptyPDF: return "That PDF has no pages."
        }
    }
}

@MainActor
@Observable
final class Library {
    private(set) var books: [Book] = [] { didSet { bookIndexStale = true; orderStale = true } }
    let store: BookStore

    // 0.73.1 (Graham, 2026-12-20: tabs became slow with ~200 more books): lookups that every screen makes many times
    // a render, done once per change instead of by scanning every book each time. `book(id:)`, the ebook-to-audiobook
    // lookup and the reading order were each a full scan, and the reading order called both for every book.
    @ObservationIgnored private var bookIndexStale = true
    @ObservationIgnored private var bookIndexCache: [UUID: Int] = [:]
    @ObservationIgnored private var orderStale = true
    @ObservationIgnored private var orderCache: [UUID] = []
    @ObservationIgnored private var rankCache: [UUID: Int] = [:]
    @ObservationIgnored private var audioForTextStale = true
    @ObservationIgnored private var audioForTextCache: [UUID: UUID] = [:]

    private var bookIndex: [UUID: Int] {
        if bookIndexStale {
            var index: [UUID: Int] = [:]
            index.reserveCapacity(books.count)
            for (i, b) in books.enumerated() where index[b.id] == nil { index[b.id] = i }
            bookIndexCache = index
            bookIndexStale = false
        }
        return bookIndexCache
    }

    private(set) var shelves: [Shelf] = []
    private(set) var kindOverrides: [UUID: LibraryKind] = [:]
    /// Books being converted again with pictures, and the next page to redo.
    private(set) var reconvertProgress: [UUID: Int] = [:]
    /// The want-to-read list in the reader's order: first is the book they want to read most.
    private(set) var wantOrder: [UUID] = [] { didSet { orderStale = true } }
    private var authors: [UUID: String] = [:]
    @ObservationIgnored private var authorsLoaded = false
    @ObservationIgnored private var findingAuthors = false
    /// A score per wanted book for sorting (higher is wanted more), from `wantOrder`.
    var wants: [UUID: Int] { WantList.scores(visibleWantOrder) }
    /// The reading order: every unfinished book. From 0.61.8 books not placed yet come first, newest added first,
    /// so a book just added is in view; the reader's saved order follows. Finished books leave it; a damaged book.json keeps its place in the saved order.
    var visibleWantOrder: [UUID] {
        // Reading `books`, `wantOrder` and `activity` here keeps views observing them, so they still redraw on change.
        _ = books.count; _ = wantOrder.count; _ = activity.finished.count
        if orderStale {
            orderCache = computeWantOrder()
            rankCache = Dictionary(orderCache.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            orderStale = false
        }
        return orderCache
    }

    private func computeWantOrder() -> [UUID] {
        let unfinished = books.filter { !isFinished($0.id) }
        let known = Set(unfinished.map(\.id))
        let placed = wantOrder.filter { known.contains($0) }
        let placedSet = Set(placed)
        let rest = unfinished.filter { !placedSet.contains($0.id) }.sorted { $0.createdAt > $1.createdAt }.map(\.id)
        return rest + placed
    }

    /// Writes the whole reading order down before a move, so unplaced books keep the places they were shown in.
    private func placeAll() {
        // Books not placed yet are shown first, so they're written down first; everything saved keeps its place,
        // including books that didn't load.
        let saved = Set(wantOrder)
        wantOrder = visibleWantOrder.filter { !saved.contains($0) } + wantOrder
    }
    /// Books whose shelf suggestion the reader declined; automatic suggestions skip them.
    private(set) var declinedShelfSuggestions: Set<UUID> = []
    /// Order for book lists. Most wanted unless the reader picks another.
    var sort: LibrarySort = .mostWanted
    /// When each item was last opened or listened to.
    private(set) var lastOpened: [UUID: Date] = [:]
    /// Taken off Now reading by the reader; still on its shelves and in the reading order. Opening it puts it back.
    private(set) var notNow: Set<UUID> = []
    /// Audiobooks made here with a Google voice (not a narrator's recording).
    private(set) var madeAudio: Set<UUID> = []
    /// Linked books whose different editions the reader marked as fine (edition check, from 0.49.0).
    var editionOK: Set<UUID> = []
    /// Listening and reading time per day, and finished books. Only on the phone; no streaks.
    private(set) var activity = ReadingActivity() { didSet { orderStale = true } }
    /// Highlights and saved moments, loaded per book when first asked for. Loading doesn't count as a change;
    /// `notesVersion` changes when a note is added or removed, so views redraw then.
    @ObservationIgnored private var notesByBook: [UUID: [ReadingNote]] = [:]
    private(set) var notesVersion = 0
    /// Called after a page's text is saved (the player uses it to carry on when it was waiting for that page).
    @ObservationIgnored var onPageConverted: ((UUID, Int) -> Void)?
    /// Books whose reading position changed but hasn't been written yet (saved in batches).
    private var unsavedPositions: Set<UUID> = []
    private var positionSaveTask: Task<Void, Never>?

    init(store: BookStore = BookStore(root: BookStore.defaultRoot())) {
        self.store = store
        loadEverything()
    }

    /// Reads the whole library from disk again, as after restoring a backup. Every cache is dropped.
    func reloadFromDisk() {
        defer { AudioStorage.shared.reload() }
        // A restore brings its own authors file: forget the old names so they aren't saved over it.
        authors = [:]
        authorsLoaded = false
        audibleStore = nil
        audibleLoaded = false
        printStore = [:]
        printsLoaded = false
        notesByBook = [:]
        coverless = [:]
        logs = [:]
        chapterMaps = [:]
        headingCache = [:]
        sectionCache = [:]
        epubCache = [:]
        audioCache = [:]
        unsavedPositions = []
        loadEverything()
        notesVersion += 1
        logVersion += 1
        chaptersVersion += 1
    }

    private func loadEverything() {
        books = store.loadAll()
        shelves = store.loadShelves()
        kindOverrides = store.loadKinds()
        reconvertProgress = store.loadReconvert()
        lastOpened = store.loadRecents()
        notNow = store.loadNotNow()
        madeAudio = store.loadMadeAudio()
        editionOK = store.loadEditionOK()
        wantOrder = store.loadWantOrder() ?? WantList.seed(fromCounts: store.loadWants(), books: books)
        declinedShelfSuggestions = store.loadDeclinedSuggestions()
        activity = store.loadActivity()
        pairs = store.loadPairs()
        fingerprints = store.loadFingerprints()
        profile = store.loadProfile()
    }

    // MARK: Reader profile

    /// The reader profile Claude wrote, if the reader asked for one.
    private(set) var profile: ReaderProfile?

    func saveProfile(_ new: ReaderProfile) {
        profile = new
        try? store.saveProfile(new)
    }

    // MARK: Audiobooks, pairs and fingerprints

    /// Audiobook id to the ebook or PDF it's paired with. A paired audiobook is shown through its text book.
    private(set) var pairs: [UUID: UUID] = [:] { didSet { audioForTextStale = true; orderStale = true } }
    /// Each book's source file fingerprint, for spotting duplicates.
    @ObservationIgnored private(set) var fingerprints: [UUID: String] = [:]
    @ObservationIgnored private var audioCache: [UUID: AudioInfo?] = [:]

    /// Books as they appear on shelves and rows: a paired audiobook is reached through its ebook or PDF.
    var shelfBooks: [Book] {
        let hidden = Set(pairs.keys.filter { audio in pairs[audio].map { book(id: $0) != nil } ?? false })
        return hidden.isEmpty ? books : books.filter { !hidden.contains($0.id) }
    }

    func isAudio(_ bookID: UUID) -> Bool { audioInfo(for: bookID) != nil }

    func audioInfo(for bookID: UUID) -> AudioInfo? {
        if let cached = audioCache[bookID] { return cached }
        let loaded = store.loadAudioInfo(for: bookID)
        audioCache[bookID] = .some(loaded)
        return loaded
    }

    func audioFileURL(for bookID: UUID) -> URL? {
        audioInfo(for: bookID).map { store.audioFileURL(for: bookID, info: $0) }
    }

    /// Saves where the listener is in an audiobook. Called often while playing, so the caller throttles it.
    func setAudioSeconds(_ seconds: Double, for bookID: UUID) {
        guard var info = audioInfo(for: bookID) else { return }
        info.seconds = max(0, min(seconds, info.duration))
        audioCache[bookID] = .some(info)
        try? store.saveAudioInfo(info, for: bookID)
        let chapter = info.chapter(at: info.seconds)
        if book(id: bookID)?.position.page != chapter {
            setPosition(bookID: bookID, position: ReadingPosition(page: chapter, chunk: 0))
        }
    }

    /// The ebook or PDF this audiobook is paired with.
    func pairedText(forAudio audioID: UUID) -> UUID? {
        guard let text = pairs[audioID], book(id: text) != nil else { return nil }
        return text
    }

    /// The audiobook paired with this ebook or PDF.
    func pairedAudio(forText textID: UUID) -> UUID? {
        _ = pairs.count
        if audioForTextStale {
            var reverse: [UUID: UUID] = [:]
            for (audio, text) in pairs where reverse[text] == nil { reverse[text] = audio }
            audioForTextCache = reverse
            audioForTextStale = false
        }
        guard let audio = audioForTextCache[textID], book(id: audio) != nil else { return nil }
        return audio
    }

    /// The other half of a pair, either way round.
    func partner(of bookID: UUID) -> UUID? { pairedText(forAudio: bookID) ?? pairedAudio(forText: bookID) }

    /// Pairs an audiobook with an ebook or PDF. Each can be in one pair only.
    @discardableResult
    func pair(audio audioID: UUID, text textID: UUID) -> Bool {
        guard isAudio(audioID), !isAudio(textID), book(id: audioID) != nil, book(id: textID) != nil else { return false }
        pairs = pairs.filter { $0.key != audioID && $0.value != textID }
        pairs[audioID] = textID
        try? store.savePairs(pairs)
        return true
    }

    /// Adds a free edition found for a book, and pairs it when that makes sense: a found audiobook with a scanned
    /// PDF or an ebook that has no audiobook yet, or a found EPUB with an audiobook that has no text yet.
    /// Returns the book added, and the one it duplicates if it's already in the library (then nothing is paired).
    func addFoundEdition(at file: URL, for bookID: UUID?) async throws -> (book: Book, duplicateOf: UUID?) {
        defer { BookFinder.removeDownload(file) }
        let added = try await importFile(from: file)
        if let same = duplicate(of: added.id) { return (added, same.existing) }
        guard let bookID else { return (added, nil) }
        if isAudio(added.id), !isAudio(bookID), pairedAudio(forText: bookID) == nil {
            pair(audio: added.id, text: bookID)
        } else if !isAudio(added.id), isAudio(bookID), pairedText(forAudio: bookID) == nil {
            pair(audio: bookID, text: added.id)
        }
        return (added, nil)
    }

    /// Paragraph counts for a page, for estimating places within a chapter.
    private func chunkCount(_ book: Book, page: Int) -> Int {
        book.pages[safe: page]?.text.map { TextChunker.chunks(from: $0).count } ?? 1
    }

    /// Moves the paired ebook's place to match the narrator: same chapter, about the same point in it.
    func syncPairedText(fromAudio audioID: UUID) {
        guard let textID = pairedText(forAudio: audioID), let text = book(id: textID),
              var audio = audioInfo(for: audioID) else { return }
        let sections = sections(for: textID)
        guard !sections.isEmpty else { return }
        let (chapter, fraction) = PairedPlace.chapterAndFraction(at: audio.seconds, in: audio)
        let section = sections[min(chapter, sections.count - 1)]
        var target = PairedPlace.position(at: fraction, in: section.pages) { chunkCount(text, page: $0) }
        // 0.71.0: where the chapter has been matched word by word, the exact paragraph being spoken.
        if let map = store.loadNarration(for: audioID, chapter: chapter), let hit = map.word(at: audio.seconds),
           let page = text.pages[safe: hit.page]?.text {
            target = ReadingPosition(page: hit.page, chunk: Self.chunkIndex(in: page, word: hit.word))
        }
        if target != text.position { setPosition(bookID: textID, position: target) }
        guard audio.syncedTextPosition != target else { return }
        audio.syncedTextPosition = target
        audioCache[audioID] = .some(audio)
        try? store.saveAudioInfo(audio, for: audioID)
    }

    /// Where the narrator should start for a paired ebook: the exact saved place if nobody has read on since the
    /// narrator last played, otherwise the same chapter at about the same point as the ebook's place.
    func narratorStart(forText textID: UUID) -> (audioID: UUID, seconds: Double)? {
        guard let audioID = pairedAudio(forText: textID), let audio = audioInfo(for: audioID),
              let text = book(id: textID) else { return nil }
        if audio.syncedTextPosition == text.position { return (audioID, audio.seconds) }
        let sections = sections(for: textID)
        guard let index = BookSections.index(of: text.position.page, in: sections) else { return (audioID, audio.seconds) }
        let fraction = PairedPlace.fraction(of: text.position, in: sections[index].pages) { chunkCount(text, page: $0) }
        return (audioID, PairedPlace.seconds(chapter: index, fraction: fraction, in: audio))
    }

    /// Where the narrator reads a place on the page, such as a tapped word: the exact time from the narration map
    /// when that chapter has been matched word by word, otherwise the same point in the same chapter.
    func narratorStart(forText textID: UUID, at position: ReadingPosition, character offset: Int) -> (audioID: UUID, seconds: Double)? {
        guard let audioID = pairedAudio(forText: textID), let audio = audioInfo(for: audioID),
              let text = book(id: textID) else { return nil }
        let sections = sections(for: textID)
        guard let index = BookSections.index(of: position.page, in: sections) else { return narratorStart(forText: textID) }
        if let map = store.loadNarration(for: audioID, chapter: index), let page = text.pages[safe: position.page]?.text {
            let word = Self.wordIndex(in: page, chunk: position.chunk, character: offset)
            if let hit = map.entries.first(where: { Int($0[1]) == position.page && Int($0[2]) >= word }) {
                return (audioID, hit[0])
            }
        }
        let fraction = PairedPlace.fraction(of: position, in: sections[index].pages) { chunkCount(text, page: $0) }
        return (audioID, PairedPlace.seconds(chapter: index, fraction: fraction, in: audio))
    }

    /// The paragraph holding a printed word (counted as `wordIndex` counts them). The inverse of `wordIndex`.
    nonisolated static func chunkIndex(in page: String, word: Int) -> Int {
        let chunks = TextChunker.chunks(from: page)
        var words = 0
        for (i, c) in chunks.enumerated() where FigureMarkup.token(in: c) == nil {
            words += Anchoring.words(in: c).count
            if word < words { return i }
        }
        return max(0, chunks.count - 1)
    }

    /// The number of words on a page before a paragraph and character: how the narration map counts printed words.
    nonisolated static func wordIndex(in page: String, chunk: Int, character offset: Int) -> Int {
        // Counted the way the narration map counts: printed words of chunks that aren't pictures.
        let chunks = TextChunker.chunks(from: page)
        var words = 0
        for c in chunks.prefix(min(chunk, chunks.count)) where FigureMarkup.token(in: c) == nil {
            words += Anchoring.words(in: c).count
        }
        if chunk < chunks.count, FigureMarkup.token(in: chunks[chunk]) == nil {
            // The offset is in UTF-16 units, as the player measures it.
            let paragraph = chunks[chunk] as NSString
            let head: String = paragraph.substring(to: min(max(0, offset), paragraph.length))
            words += Anchoring.words(in: head).count
        }
        return words
    }

    /// Unpairs: both books are shown on their own again, with nothing deleted.
    func unpair(_ bookID: UUID) {
        let before = pairs.count
        pairs = pairs.filter { $0.key != bookID && $0.value != bookID }
        if pairs.count != before { try? store.savePairs(pairs) }
    }

    /// A book already in the library that this one could pair with: same title, one audio and one text.
    func pairCandidate(for bookID: UUID, ignoring: Set<UUID> = []) -> UUID? {
        guard let new = book(id: bookID), partner(of: bookID) == nil else { return nil }
        let newIsAudio = isAudio(bookID)
        return books.first { other in
            other.id != bookID && !ignoring.contains(other.id) && TitleMatch.same(other.title, new.title)
                && isAudio(other.id) != newIsAudio && partner(of: other.id) == nil
        }?.id
    }

    /// A book already in the library that this one duplicates: the identical file, or the same title in the same
    /// form (both audio, or both text). Identical wins.
    func duplicate(of bookID: UUID, ignoring: Set<UUID> = []) -> (existing: UUID, identical: Bool)? {
        guard let new = book(id: bookID) else { return nil }
        if let print = fingerprints[bookID],
           let match = fingerprints.first(where: { $0.key != bookID && !ignoring.contains($0.key) && $0.value == print && book(id: $0.key) != nil }) {
            return (match.key, true)
        }
        // A paper book is never a duplicate of a file: owning both is the point.
        if isPaperOnly(bookID) { return nil }
        let newIsAudio = isAudio(bookID)
        if let match = books.first(where: { other in
            other.id != bookID && !ignoring.contains(other.id) && !isPaperOnly(other.id) && TitleMatch.same(other.title, new.title) && isAudio(other.id) == newIsAudio
        }) {
            return (match.id, false)
        }
        // The same recording under another title or in another format: about the same length, and a title alike.
        if newIsAudio, let length = audioInfo(for: bookID)?.duration,
           let match = books.first(where: { other in
               guard other.id != bookID, !ignoring.contains(other.id), isAudio(other.id),
                     let theirs = audioInfo(for: other.id)?.duration else { return false }
               return TitleMatch.sameLength(length, theirs) && TitleMatch.similar(other.title, new.title)
           }) {
            return (match.id, false)
        }
        return nil
    }

    /// Every duplicate already in the library, each newer copy set against the older one it matches (once per pair).
    func findDuplicates() -> [ImportDecision] {
        let ordered = books.sorted { $0.createdAt < $1.createdAt }
        var seen = Set<UUID>()
        var found: [ImportDecision] = []
        for (i, book) in ordered.enumerated() where !seen.contains(book.id) {
            // Compare only with older books, so each pair is offered once with the newer copy as "new".
            let newer = Set(ordered[i...].map(\.id))
            if let match = duplicate(of: book.id, ignoring: newer.union(seen)) {
                found.append(.duplicate(new: book.id, existing: match.existing, identical: match.identical))
                seen.insert(book.id)
            }
        }
        return found
    }

    func setFingerprint(_ print: String, for bookID: UUID) {
        fingerprints[bookID] = print
        try? store.saveFingerprints(fingerprints)
    }

    /// Fingerprints books added before 0.15.0, off the main thread, once.
    func fingerprintMissingBooks() async {
        let store = self.store
        let missing = books.map(\.id).filter { fingerprints[$0] == nil }
        guard !missing.isEmpty else { return }
        let found = await Task.detached(priority: .background) { () -> [UUID: String] in
            var result: [UUID: String] = [:]
            for id in missing {
                if let url = store.sourceURL(for: id), let print = FileFingerprint.of(url) { result[id] = print }
            }
            return result
        }.value
        for (id, print) in found where book(id: id) != nil { fingerprints[id] = print }
        try? store.saveFingerprints(fingerprints)
    }

    enum MultiPartError: LocalizedError {
        case noAudio
        var errorDescription: String? { "There are no audio files (MP3, M4A, M4B) in it." }
    }

    /// Audio files picked together: files that share an album tag naming a book become one book; everything else
    /// (untagged files, a generic tag, a file that's a whole audiobook with its own chapters) is a book by itself.
    func importAudioFiles(_ urls: [URL]) async -> (books: [Book], failures: [(URL, Error)]) {
        var contents: [URL: AudiobookReader.Content] = [:]
        var keys: [String?] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            let content = try? await AudiobookReader.read(url, precise: true)
            if scoped { url.stopAccessingSecurityScopedResource() }
            contents[url] = content
            let ownChapters = (content?.chapters.count ?? 0) > 1 && content?.chapters.first?.title.hasPrefix("Part ") == false
            if let album = content?.album, !AudioParts.isGeneric(album: album),
               url.pathExtension.lowercased() != "m4b", !ownChapters {
                keys.append("album:" + album.lowercased())
            } else {
                keys.append(nil)
            }
        }
        var books: [Book] = []
        var failures: [(URL, Error)] = []
        for group in AudioParts.groups(albumKeys: keys) {
            let members = group.map { urls[$0] }
            do {
                if members.count == 1 {
                    books.append(try await importAudiobook(from: members[0]))
                } else {
                    let scopes = members.map { $0.startAccessingSecurityScopedResource() }
                    defer { for (url, scoped) in zip(members, scopes) where scoped { url.stopAccessingSecurityScopedResource() } }
                    let files = members.map { url in
                        (url: url, path: url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent)
                    }
                    let fallback = members[0].deletingLastPathComponent().lastPathComponent
                    books.append(try await importAudiobookParts(files, fallbackTitle: fallback, fingerprint: nil, known: contents))
                }
            } catch {
                failures.append((members[0], error))
            }
        }
        return (books, failures)
    }

    /// A folder of audio files (with disc subfolders, if any), picked in Files: one book.
    func importFolder(from url: URL) async throws -> Book {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let files = Self.audioFiles(under: url)
        guard !files.isEmpty else { throw MultiPartError.noAudio }
        if files.count == 1 { return try await importAudiobook(from: files[0].url) }
        return try await importAudiobookParts(files, fallbackTitle: url.lastPathComponent, fingerprint: nil, known: [:])
    }

    /// Every audio file under a folder, with its path inside it. Not async, so the directory walk is allowed.
    nonisolated static func audioFiles(under url: URL) -> [(url: URL, path: String)] {
        let base = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        var files: [(url: URL, path: String)] = []
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return files
        }
        for case let file as URL in walker where AudiobookReader.isAudio(file) {
            let parts = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            let relative = parts.count > base.count ? parts.dropFirst(base.count).joined(separator: "/") : file.lastPathComponent
            files.append((file, relative))
        }
        return files
    }

    /// A zip of audio files: unzipped on the phone, a piece at a time, into one book. The zip's fingerprint is kept,
    /// so adding the same zip again is caught as a duplicate.
    func importZip(from url: URL) async throws -> Book {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("unzip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let (files, print) = try await Self.unzipAudio(url, into: temp)
        guard !files.isEmpty else { throw MultiPartError.noAudio }
        let title = url.deletingPathExtension().lastPathComponent
        if files.count == 1 {
            let book = try await importAudiobook(from: files[0].url)
            if let print { setFingerprint(print, for: book.id) }
            return book
        }
        return try await importAudiobookParts(files, fallbackTitle: title, fingerprint: print, known: [:])
    }

    /// The audio files in a zip, written into `temp` under numbered names (never a path from inside the zip, so
    /// nothing lands outside it), with each entry's own path kept for ordering; and the zip's fingerprint.
    nonisolated static func unzipAudio(_ url: URL, into temp: URL) async throws -> ([(url: URL, path: String)], String?) {
        try await Task.detached(priority: .userInitiated) { () throws -> ([(url: URL, path: String)], String?) in
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            let entries = try ZipStream.entries(of: url).filter { entry in
                !entry.isDirectory && !entry.name.hasPrefix("__MACOSX/") && !entry.fileName.hasPrefix(".")
                    && AudiobookReader.extensions.contains((entry.fileName as NSString).pathExtension.lowercased())
            }
            var written: [(url: URL, path: String)] = []
            for (i, entry) in entries.enumerated() {
                let ext = (entry.fileName as NSString).pathExtension.lowercased()
                let dest = temp.appendingPathComponent(String(format: "%04d.", i) + ext)
                try ZipStream.extract(entry, from: url, to: dest)
                written.append((dest, entry.name))
            }
            return (written, FileFingerprint.of(url))
        }.value
    }

    /// 0.56.0: puts a removed audiobook's sound back from a fresh download of its free recording. Only the sound
    /// files and audio.json change; the book, its pages (chapter titles), notes, narration and fingerprint stay.
    /// The place is kept by time; chapter times follow the new files when the chapter count matches.
    func restoreAudio(from zip: URL, for bookID: UUID) async throws {
        defer { BookFinder.removeDownload(zip) }
        guard audioInfo(for: bookID) != nil else { throw MultiPartError.noAudio }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("unzip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let (files, _) = try await Self.unzipAudio(zip, into: temp)
        // The zip isn't needed once unzipped: free its space before the files are placed.
        BookFinder.removeDownload(zip)
        guard !files.isEmpty else { throw MultiPartError.noAudio }
        var sources: [AudioParts.Source] = []
        for file in files {
            let content = try await AudiobookReader.read(file.url, precise: true)
            sources.append(AudioParts.Source(url: file.url, path: file.path, track: content.track,
                                             title: content.title, duration: content.duration))
        }
        let ordered = AudioParts.ordered(sources)
        let store = self.store
        let orderedURLs = ordered.map(\.url)
        let folder = store.folder(for: bookID)
        // Staged beside the book first, checked, then swapped in; on any failure the staging folder goes and the
        // book is left as it was (removed), never half-copied.
        let staging = folder.appendingPathComponent(".restoring-\(UUID().uuidString)", isDirectory: true)
        let names: [String]
        do {
            names = try await Task.detached(priority: .userInitiated) { () throws -> [String] in
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                var names: [String] = []
                for (i, url) in orderedURLs.enumerated() {
                    let ext = url.pathExtension.lowercased()
                    let name = orderedURLs.count == 1 ? "source.\(ext.isEmpty ? "mp3" : ext)"
                        : String(format: "part-%03d.", i + 1) + (ext.isEmpty ? "mp3" : ext)
                    try FileManager.default.moveItem(at: url, to: staging.appendingPathComponent(name))
                    names.append(name)
                }
                let placed = try FileManager.default.contentsOfDirectory(atPath: staging.path)
                guard placed.count == names.count else { throw MultiPartError.noAudio }
                return names
            }.value
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        // The book may have been deleted, or its sound put back, while this was downloading.
        guard book(id: bookID) != nil, let old = audioInfo(for: bookID) else {
            try? FileManager.default.removeItem(at: staging)
            throw MultiPartError.noAudio
        }
        do {
            try await Task.detached(priority: .userInitiated) {
                try store.removeAudioFiles(for: bookID)
                for name in names {
                    try FileManager.default.moveItem(at: staging.appendingPathComponent(name), to: folder.appendingPathComponent(name))
                }
                try? FileManager.default.removeItem(at: staging)
            }.value
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        let parts = AudioParts.parts(ordered, storedNames: names)
        let fresh = AudioInfo(fileName: names[0], duration: parts.reduce(0) { $0 + $1.duration },
                              chapters: AudioParts.chapters(ordered), parts: names.count > 1 ? parts : nil)
        let merged = AudioRestore.merged(old: old, new: fresh)
        try store.saveAudioInfo(merged, for: bookID)
        audioCache[bookID] = .some(merged)
        // Follow-along maps hold times: set them aside (never deleted) if the timing moved.
        if Self.timingMoved(old: old, new: merged) {
            store.setAsideNarration(for: bookID)
            // 0.61.0: drop the follow-along maps already in memory too, so the page never follows the old times.
            NotificationCenter.default.post(name: NarrationSync.setAside, object: nil, userInfo: ["audioID": bookID])
        }
    }

    nonisolated static func timingMoved(old: AudioInfo, new: AudioInfo) -> Bool {
        if abs(old.duration - new.duration) > 1 || old.chapters.count != new.chapters.count { return true }
        return zip(old.chapters, new.chapters).contains { abs($0.start - $1.start) > 1 }
    }

    /// Several audio files as one book: in order by folder, then track number or file name; one chapter each,
    /// played end to end. Stored as part-001.mp3 (the extension follows the file) beside audio.json. Lengths are
    /// measured precisely so chapter times match playback. Nothing leaves the phone.
    func importAudiobookParts(_ files: [(url: URL, path: String)], fallbackTitle: String, fingerprint: String?,
                              known: [URL: AudiobookReader.Content]) async throws -> Book {
        let id = UUID()
        let store = self.store
        do {
            var contents = known
            for file in files where contents[file.url] == nil {
                contents[file.url] = try await AudiobookReader.read(file.url, precise: true)
            }
            let sources = files.map { file in
                AudioParts.Source(url: file.url, path: file.path, track: contents[file.url]?.track,
                                  title: contents[file.url]?.title, duration: contents[file.url]?.duration ?? 0)
            }
            let ordered = AudioParts.ordered(sources)
            let orderedURLs = ordered.map(\.url)
            let (names, partPrints) = try await Task.detached(priority: .userInitiated) { () throws -> ([String], [String]) in
                try FileManager.default.createDirectory(at: store.folder(for: id), withIntermediateDirectories: true)
                var names: [String] = []
                var prints: [String] = []
                for (i, url) in orderedURLs.enumerated() {
                    let ext = url.pathExtension.lowercased()
                    let name = String(format: "part-%03d.", i + 1) + (ext.isEmpty ? "mp3" : ext)
                    let dest = store.folder(for: id).appendingPathComponent(name)
                    try FileManager.default.copyItem(at: url, to: dest)
                    names.append(name)
                    if fingerprint == nil, let print = FileFingerprint.of(dest) { prints.append(print) }
                }
                return (names, prints)
            }.value
            let parts = AudioParts.parts(ordered, storedNames: names)
            let chapters = AudioParts.chapters(ordered)
            let duration = parts.reduce(0) { $0 + $1.duration }
            let info = AudioInfo(fileName: names[0], duration: duration, chapters: chapters, parts: parts)
            try store.saveAudioInfo(info, for: id)
            let first = orderedURLs.first.flatMap { contents[$0] }
            if let cover = orderedURLs.lazy.compactMap({ contents[$0]?.cover }).first {
                try? cover.write(to: store.coverURL(for: id), options: [.atomic])
            }
            let album = first?.album.flatMap { AudioParts.isGeneric(album: $0) ? nil : $0 }
            let title = album ?? fallbackTitle
            var book = Book(id: id, title: title, pageCount: chapters.count)
            for (i, chapter) in chapters.enumerated() { book.pages[i].text = chapter.title }
            try store.save(book)
            audioCache[id] = .some(info)
            let print = fingerprint ?? partPrints.joined(separator: "+")
            if !print.isEmpty { fingerprints[id] = print; try? store.saveFingerprints(fingerprints) }
            books.insert(book, at: 0)
            return book
        } catch {
            try? store.delete(id: id)
            throw error
        }
    }

    /// Imports an audiobook: copies the file, reads its chapters and cover, and makes a book with one page per
    /// chapter (each page holds the chapter's title). Nothing leaves the phone.
    @discardableResult
    /// An audiobook entry for a book still in the reader's folder (0.61.9): an audio.json naming `fileName`, which
    /// isn't on the phone, with no length or chapters until the first play fills them in.
    func addFolderAudiobook(title: String, fileName: String, cover: URL?) throws -> Book {
        let id = UUID()
        do {
            let book = Book(id: id, title: title, pageCount: 0)
            try store.save(book)
            let info = AudioInfo(fileName: fileName, duration: 0, chapters: [])
            try store.saveAudioInfo(info, for: id)
            if let cover { try? FolderIO.coordinatedCopy(from: cover, to: store.coverURL(for: id)) }
            audioCache[id] = .some(info)
            books.insert(book, at: 0)
            return book
        } catch {
            try? store.delete(id: id)
            throw error
        }
    }

    /// After a folder audiobook's first copy to the phone: its length and chapters, and a page per chapter. The id,
    /// title and date added stay, so its place in the reading order, shelves and notes are unchanged.
    func finishFolderAudiobook(_ bookID: UUID, info: AudioInfo) throws {
        guard let old = book(id: bookID) else { return }
        var fresh = Book(id: bookID, title: old.title, pageCount: info.chapters.count, createdAt: old.createdAt)
        for (i, chapter) in info.chapters.enumerated() { fresh.pages[i].text = chapter.title }
        try store.saveAudioInfo(info, for: bookID)
        audioCache[bookID] = .some(info)
        try store.save(fresh)
        if let i = books.firstIndex(where: { $0.id == bookID }) { books[i] = fresh }
        // Its file is here now: let its own tags be read for an author if none was found (0.61.10).
        if authors[bookID] == "" { authors.removeValue(forKey: bookID); try? store.saveAuthors(authors) }
    }

    func importAudiobook(from url: URL) async throws -> Book {
        let id = UUID()
        let store = self.store
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let content = try await AudiobookReader.read(url)
            let (fileName, print) = try await Task.detached(priority: .userInitiated) { () throws -> (String, String?) in
                let name = try store.storeAudio(from: url, for: id)
                return (name, FileFingerprint.of(store.folder(for: id).appendingPathComponent(name)))
            }.value
            let info = AudioInfo(fileName: fileName, duration: content.duration, chapters: content.chapters)
            try store.saveAudioInfo(info, for: id)
            if let cover = content.cover { try? cover.write(to: store.coverURL(for: id), options: [.atomic]) }
            let title = content.title ?? url.deletingPathExtension().lastPathComponent
            var book = Book(id: id, title: title, pageCount: info.chapters.count)
            for (i, chapter) in info.chapters.enumerated() { book.pages[i].text = chapter.title }
            try store.save(book)
            audioCache[id] = .some(info)
            if let print { fingerprints[id] = print; try? store.saveFingerprints(fingerprints) }
            books.insert(book, at: 0)
            return book
        } catch {
            try? store.delete(id: id)
            throw error
        }
    }

    // MARK: Notes (highlights and saved moments)

    func notes(for bookID: UUID) -> [ReadingNote] {
        _ = notesVersion
        if let cached = notesByBook[bookID] { return cached }
        let loaded = store.loadNotes(for: bookID)
        notesByBook[bookID] = loaded
        return loaded
    }

    /// A book's notes with its linked copy's (0.53.0): an audiobook and its ebook show one list.
    func linkedNotes(for bookID: UUID) -> [ReadingNote] {
        notes(for: bookID) + (partner(of: bookID).map { notes(for: $0) } ?? [])
    }

    /// Which copy holds a note (its own book, or the linked copy).
    private func noteOwner(_ noteID: UUID, near bookID: UUID) -> UUID {
        if notes(for: bookID).contains(where: { $0.id == noteID }) { return bookID }
        if let other = partner(of: bookID), notes(for: other).contains(where: { $0.id == noteID }) { return other }
        return bookID
    }

    @discardableResult
    func addNote(_ note: ReadingNote, to bookID: UUID) -> Bool {
        var list = notes(for: bookID)
        list.append(note)
        notesByBook[bookID] = list
        notesVersion += 1
        return (try? store.saveNotes(list, for: bookID)) != nil
    }

    func removeNote(_ noteID: UUID, from requested: UUID) {
        let bookID = noteOwner(noteID, near: requested)
        var list = notes(for: bookID)
        list.removeAll { $0.id == noteID }
        notesByBook[bookID] = list
        notesVersion += 1
        try? store.saveNotes(list, for: bookID)
    }

    /// Saves a changed note in place. A highlight keeps its passage, which is how the page finds it again.
    @discardableResult
    func updateNote(_ note: ReadingNote, in requested: UUID) -> Bool {
        let bookID = noteOwner(note.id, near: requested)
        var list = notes(for: bookID)
        guard let i = list.firstIndex(where: { $0.id == note.id }) else { return false }
        // Only the words and a moment's passage change; position, kind and date stay as stored.
        let words = note.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        list[i].note = words.isEmpty ? nil : words
        if list[i].kind == .moment { list[i].text = note.text }
        notesByBook[bookID] = list
        notesVersion += 1
        return (try? store.saveNotes(list, for: bookID)) != nil
    }

    /// The highlight covering this paragraph, if any. The text must match too, so a page converted again
    /// (whose paragraphs may shift) doesn't mark the wrong one.
    func highlight(bookID: UUID, at position: ReadingPosition, text: String? = nil) -> ReadingNote? {
        notes(for: bookID).first { $0.kind == .highlight && $0.position == position && (text == nil || $0.text == text) }
    }

    /// Where a note's passage is now: its saved spot, or the paragraph on that page with the same text
    /// if the page was converted again.
    func currentPosition(of note: ReadingNote, in bookID: UUID) -> ReadingPosition {
        guard let text = book(id: bookID)?.pages[safe: note.position.page]?.text else { return note.position }
        let chunks = TextChunker.chunks(from: text)
        if chunks[safe: note.position.chunk] == note.text { return note.position }
        if let i = chunks.firstIndex(of: note.text) { return ReadingPosition(page: note.position.page, chunk: i) }
        return note.position
    }

    /// Highlights or un-highlights a paragraph.
    func toggleHighlight(bookID: UUID, at position: ReadingPosition, text: String) {
        if let existing = highlight(bookID: bookID, at: position, text: text) {
            removeNote(existing.id, from: bookID)
        } else {
            addNote(ReadingNote(kind: .highlight, position: position, text: text), to: bookID)
        }
    }

    /// Up to `count` highlights from finished books (or any book, if none are finished), picked at random.
    struct RevisitPick: Identifiable, Hashable {
        var bookID: UUID
        var note: ReadingNote
        var id: UUID { note.id }
    }

    func revisitPicks(count: Int = 3) -> [RevisitPick] {
        // Highlights from finished books first; 0.61.12: if those have none (books finished on Audible, say), any
        // highlight; then saved moments, so Revisit is never empty while there are notes.
        let all = books.flatMap { book in notes(for: book.id).map { (book.id, $0) } }
        let highlights = all.filter { $0.1.kind == .highlight }
        let finished = highlights.filter { isFinished($0.0) }
        let pool = !finished.isEmpty ? finished : !highlights.isEmpty ? highlights : all
        return Array(pool.shuffled().prefix(count)).map { RevisitPick(bookID: $0.0, note: $0.1) }
    }

    // MARK: Listen log

    @ObservationIgnored private var logs: [UUID: [ListenEvent]] = [:]
    private(set) var logVersion = 0

    /// Newest first.
    func listenLog(for bookID: UUID) -> [ListenEvent] {
        _ = logVersion
        if let cached = logs[bookID] { return cached }
        let loaded = store.loadLog(for: bookID)
        logs[bookID] = loaded
        return loaded
    }

    func record(_ event: ListenEvent, for bookID: UUID) {
        guard book(id: bookID) != nil else { return }
        var log = listenLog(for: bookID)
        // Two of the same thing at the same spot within a few seconds (pause, play, pause) is noise.
        if let last = log.first, last.kind == event.kind, last.position == event.position,
           event.date.timeIntervalSince(last.date) < 5 { return }
        if event.kind == .moved, let last = log.first, last.kind == .moved, event.date.timeIntervalSince(last.date) < 10 {
            // Several quick skips are one move, from where they started.
            var merged = event
            merged.from = last.from
            log[0] = merged
        } else {
            log.insert(event, at: 0)
        }
        if log.count > ListenEvent.keep { log.removeLast(log.count - ListenEvent.keep) }
        logs[bookID] = log
        logVersion += 1
        try? store.saveLog(log, for: bookID)
    }

    func clearLog(for bookID: UUID) {
        guard book(id: bookID) != nil else { return }
        logs[bookID] = []
        logVersion += 1
        try? store.saveLog([], for: bookID)
    }

    // MARK: Chapters and sections

    @ObservationIgnored private var chapterMaps: [UUID: ChapterMap] = [:]
    /// Each page's heading, remembered by page and text length, so only newly converted pages are scanned.
    @ObservationIgnored private var headingCache: [UUID: [Int: (length: Int, heading: String?)]] = [:]
    @ObservationIgnored private var sectionCache: [UUID: (signature: String, sections: [BookSection])] = [:]
    /// Changes when chapters are found or replaced, so views redraw.
    private(set) var chaptersVersion = 0

    /// A scanned book's chapters. Headings are looked for on the phone, and looked for again as more pages convert,
    /// unless Claude found them (those are kept until the reader asks again). EPUBs already come in chapters.
    func chapterMap(for bookID: UUID) -> ChapterMap? {
        guard let book = book(id: bookID), !isEPUB(bookID) else { return nil }
        let current = chapterMaps[bookID] ?? store.loadChapters(for: bookID)
        if let current, current.source != .found || current.convertedCount == book.convertedCount {
            chapterMaps[bookID] = current
            return current
        }
        var cache = headingCache[bookID] ?? [:]
        let chapters = ChapterFinder.find(in: book) { page in
            guard let text = page.text else { return nil }
            if let hit = cache[page.index], hit.length == text.utf8.count { return hit.heading }
            let heading = ChapterFinder.pageHeading(text)
            cache[page.index] = (text.utf8.count, heading)
            return heading
        }
        headingCache[bookID] = cache
        let map = ChapterMap(chapters: chapters, source: .found, convertedCount: book.convertedCount)
        chapterMaps[bookID] = map
        if map.chapters != current?.chapters || current == nil { try? store.saveChapters(map, for: bookID) }
        return map
    }

    /// The reader prefers pages: keep this book listed by page until they ask for chapters again.
    func usePages(for bookID: UUID) {
        guard let book = book(id: bookID) else { return }
        let map = ChapterMap(chapters: [], source: .pages, convertedCount: book.convertedCount)
        chapterMaps[bookID] = map
        try? store.saveChapters(map, for: bookID)
        chaptersVersion += 1
    }

    /// Looks for chapter headings on the phone again, replacing Claude's chapters or the choice of pages.
    func findChaptersAgain(for bookID: UUID) {
        let map = ChapterMap(chapters: [], source: .found, convertedCount: -1)
        chapterMaps[bookID] = map
        try? store.saveChapters(map, for: bookID)
        chaptersVersion += 1
    }

    /// How many real chapters there are (not counting the opening pages before the first one).
    func chapterCount(for bookID: UUID) -> Int {
        sections(for: bookID).filter { $0.title != BookSections.openingTitle }.count
    }

    func hasChapters(_ bookID: UUID) -> Bool {
        if isAudio(bookID) { return (book(id: bookID)?.pageCount ?? 0) >= 2 }
        return (chapterMap(for: bookID)?.chapters.count ?? 0) >= 2
    }

    /// "chapter" when the book has chapters (found, or an EPUB), otherwise "page".
    func sectionWord(for bookID: UUID) -> String {
        isEPUB(bookID) || isAudio(bookID) || hasChapters(bookID) ? "chapter" : "page"
    }

    /// The book's chapters, or one section per page when none are known.
    func sections(for bookID: UUID) -> [BookSection] {
        _ = chaptersVersion
        guard let book = book(id: bookID) else { return [] }
        if let audio = audioInfo(for: bookID) {
            // An audiobook's pages are its chapters.
            let chapters = audio.chapters.enumerated().map { BookChapter(title: $0.element.title, startPage: $0.offset) }
            return BookSections.make(pageCount: book.pageCount, chapters: chapters, unit: "Chapter")
        }
        let map = chapterMap(for: bookID)
        let signature = "\(book.pageCount)|\(map?.convertedCount ?? -1)|\(map?.chapters.count ?? 0)|\(map?.source.rawValue ?? "")|\(chaptersVersion)"
        if let cached = sectionCache[bookID], cached.signature == signature { return cached.sections }
        let made = BookSections.make(pageCount: book.pageCount, chapters: map?.chapters ?? [], unit: unitName(for: bookID))
        sectionCache[bookID] = (signature, made)
        return made
    }

    /// The section holding a page, and its place in the list.
    func section(for bookID: UUID, page: Int) -> (index: Int, section: BookSection)? {
        let list = sections(for: bookID)
        guard let i = BookSections.index(of: page, in: list) else { return nil }
        return (i, list[i])
    }

    /// Saves chapters Claude found. An empty list leaves the current chapters alone.
    func setClaudeChapters(_ chapters: [BookChapter], for bookID: UUID) {
        guard let book = book(id: bookID), chapters.count >= 2 else { return }
        let map = ChapterMap(chapters: chapters, source: .claude, convertedCount: book.convertedCount)
        chapterMaps[bookID] = map
        try? store.saveChapters(map, for: bookID)
        chaptersVersion += 1
    }

    // MARK: Story so far

    func storySoFar(for bookID: UUID) -> StorySoFar? { store.loadStorySoFar(for: bookID) }

    // MARK: Atmosphere

    @ObservationIgnored private var moods: [UUID: BookMood] = [:]
    /// Books with no mood file yet, so the disk isn't asked again on every redraw.
    @ObservationIgnored private var moodMisses: Set<UUID> = []
    @ObservationIgnored private var moodWork: Set<UUID> = []
    private(set) var moodVersion = 0

    /// The book's mood scores, if worked out. Call `refreshMood` to work them out (or score new pages).
    func mood(for bookID: UUID) -> BookMood? {
        _ = moodVersion
        if let cached = moods[bookID] { return cached }
        if moodMisses.contains(bookID) { return nil }
        guard let loaded = store.loadMood(for: bookID) else { moodMisses.insert(bookID); return nil }
        moods[bookID] = loaded
        return loaded
    }

    /// Scores new pages off the main thread. Text books only. `force` re-scores after a convert-again.
    func refreshMood(for bookID: UUID, force: Bool = false) {
        // Not while converting again: old and new text are mixed until it's done; it's scored afresh then.
        guard let book = book(id: bookID), audioInfo(for: bookID) == nil, book.convertedCount > 0,
              !moodWork.contains(bookID), !isReconverting(bookID) else { return }
        let previous = force ? nil : mood(for: bookID)
        guard force || previous?.convertedPages != book.convertedCount else { return }
        moodWork.insert(bookID)
        Task.detached(priority: .utility) {
            let mood = MoodScorer.score(book, previous: previous)
            await MainActor.run {
                self.moodWork.remove(bookID)
                // Deleted while scoring: don't recreate its folder.
                guard self.book(id: bookID) != nil else { return }
                try? self.store.saveMood(mood, for: bookID)
                self.moods[bookID] = mood
                self.moodMisses.remove(bookID)
                self.moodVersion += 1
            }
        }
    }

    func saveStorySoFar(_ recap: StorySoFar, for bookID: UUID) {
        try? store.saveStorySoFar(recap, for: bookID)
    }

    // MARK: Read on iPhone

    @ObservationIgnored private var onPhoneCache: [UUID: OnPhonePages] = [:]

    func onPhone(for bookID: UUID) -> OnPhonePages {
        _ = anchorsVersion
        if let hit = onPhoneCache[bookID] { return hit }
        let loaded = store.loadOnPhone(for: bookID)
        onPhoneCache[bookID] = loaded
        return loaded
    }

    /// Saves a page read on the iPhone, with its word boxes, unless it got text meanwhile (Claude's text wins).
    func savePageReadOnPhone(bookID: UUID, index: Int, page: OnDeviceReader.Page) {
        guard let book = book(id: bookID), book.pages[safe: index]?.text == nil else { return }
        guard setPageText(bookID: bookID, index: index, text: page.text) else { return }
        try? store.saveAnchors(page.anchors, for: bookID, page: index)
        anchorCache["\(bookID)#\(index)"] = page.anchors
        anchorMisses.remove("\(bookID)#\(index)")
        var record = onPhone(for: bookID)
        record.read.insert(index)
        if page.confidence < OnDeviceReader.unsureBelow { record.unsure.insert(index) } else { record.unsure.remove(index) }
        onPhoneCache[bookID] = record
        try? store.saveOnPhone(record, for: bookID)
        anchorsVersion += 1
    }

    // MARK: Anchor

    @ObservationIgnored private var anchorCache: [String: PageAnchors] = [:]
    @ObservationIgnored private var anchorMisses: Set<String> = []
    @ObservationIgnored private var anchorWork: Set<String> = []
    private(set) var anchorsVersion = 0

    /// A scanned page's word boxes, if worked out. Call `findAnchors` to work them out on the phone.
    func anchors(for bookID: UUID, page: Int) -> PageAnchors? {
        _ = anchorsVersion
        let key = "\(bookID)#\(page)"
        if let hit = anchorCache[key] { return hit }
        if anchorMisses.contains(key) { return nil }
        guard let loaded = store.loadAnchors(for: bookID, page: page) else { anchorMisses.insert(key); return nil }
        anchorCache[key] = loaded
        return loaded
    }

    /// Recognizes the printed words on a page (Vision, on the phone), matches them to its text and saves them,
    /// all off the main thread.
    func findAnchors(for bookID: UUID, page: Int) {
        let key = "\(bookID)#\(page)"
        guard !isEPUB(bookID), audioInfo(for: bookID) == nil, anchors(for: bookID, page: page) == nil,
              !anchorWork.contains(key), let text = book(id: bookID)?.pages[safe: page]?.text else { return }
        anchorWork.insert(key)
        let url = pdfURL(for: bookID)
        let chunks = TextChunker.chunks(from: text)
        let store = self.store
        Task.detached(priority: .utility) {
            let image = await ScanRenderer.shared.image(url: url, page: page, maxDimension: 2000)
            let found = image?.cgImage.map { Anchoring.anchors(image: $0, chunks: chunks) }
            if let found { try? store.saveAnchors(found, for: bookID, page: page) }
            await MainActor.run {
                self.anchorWork.remove(key)
                // The page's text changed while its words were being found (converted again): drop the old boxes.
                guard let found, self.book(id: bookID)?.pages[safe: page]?.text == text else {
                    store.retireAnchors(for: bookID, page: page)
                    return
                }
                self.anchorCache[key] = found
                self.anchorMisses.remove(key)
                self.anchorsVersion += 1
            }
        }
    }

    // MARK: Strata and Bound

    @ObservationIgnored private var sittingCache: [UUID: [Sitting]] = [:]
    private(set) var sittingsVersion = 0

    func sittings(for bookID: UUID) -> [Sitting] {
        _ = sittingsVersion
        if let cached = sittingCache[bookID] { return cached }
        let loaded = store.loadSittings(for: bookID)
        sittingCache[bookID] = loaded
        return loaded
    }

    /// A stretch of listening or reading, joined onto the last sitting if it was less than ten minutes ago.
    func recordSitting(bookID: UUID, start: Date, end: Date, at position: ReadingPosition) {
        guard book(id: bookID) != nil else { return }
        let updated = SittingLog.adding(sittings(for: bookID), start: start, end: end, to: position)
        sittingCache[bookID] = updated
        try? store.saveSittings(updated, for: bookID)
        sittingsVersion += 1
    }

    @ObservationIgnored private var boundCache: [UUID: BoundNote] = [:]

    func bound(for bookID: UUID) -> BoundNote {
        _ = sittingsVersion
        if let cached = boundCache[bookID] { return cached }
        let loaded = store.loadBound(for: bookID) ?? BoundNote()
        boundCache[bookID] = loaded
        return loaded
    }

    func saveBound(_ note: BoundNote, for bookID: UUID) {
        guard boundCache[bookID] != note else { return }
        boundCache[bookID] = note
        try? store.saveBound(note, for: bookID)
        sittingsVersion += 1
    }

    // MARK: Reading activity

    func logListening(seconds: Double, at date: Date = Date()) {
        activity.add(listened: seconds, on: date)
        try? store.saveActivity(activity)
    }

    func logReading(seconds: Double, at date: Date = Date()) {
        activity.add(read: seconds, on: date)
        try? store.saveActivity(activity)
    }

    /// Finished applies to the whole linked book (0.53.0): an audiobook and its ebook finish together, whichever
    /// was marked. The mark is kept on the ebook when linked (so a pair counts once), and either copy's mark counts.
    func isFinished(_ bookID: UUID) -> Bool { finishedDate(bookID) != nil }

    func finishedDate(_ bookID: UUID) -> Date? {
        activity.finished[bookID.uuidString] ?? partner(of: bookID).flatMap { activity.finished[$0.uuidString] }
    }

    func setFinished(_ bookID: UUID, _ finished: Bool, at date: Date = Date()) {
        let other = partner(of: bookID)
        if finished {
            let keep = isAudio(bookID) ? (other ?? bookID) : bookID
            activity.finished[keep.uuidString] = date
        } else {
            activity.finished[bookID.uuidString] = nil
            if let other { activity.finished[other.uuidString] = nil }
        }
        try? store.saveActivity(activity)
    }

    func declineShelfSuggestion(for bookID: UUID) {
        declinedShelfSuggestions.insert(bookID)
        try? store.saveDeclinedSuggestions(declinedShelfSuggestions)
    }

    // MARK: Want to read

    /// Every unfinished book is in the reading order.
    func isWanted(_ bookID: UUID) -> Bool { book(id: bookID) != nil && !isFinished(bookID) }

    var wantCountOnList: Int { visibleWantOrder.count }

    /// 1 for the book wanted most. Nil when the book isn't on the list.
    func wantRank(_ bookID: UUID) -> Int? {
        _ = visibleWantOrder
        return rankCache[bookID].map { $0 + 1 }
    }

    /// The book just above this one on the want-to-read list, if any.
    func wantAbove(_ bookID: UUID) -> UUID? { WantList.above(bookID, in: visibleWantOrder) }

    /// Adds the book to the bottom of the want-to-read list, or takes it off.
    func toggleWant(_ bookID: UUID) {
        guard book(id: bookID) != nil else { return }
        if let i = wantOrder.firstIndex(of: bookID) { wantOrder.remove(at: i) } else { wantOrder.append(bookID) }
        saveWantOrder()
    }

    /// Swaps the book with the one above it. Returns false at the top.
    @discardableResult
    func moveWantUp(_ bookID: UUID) -> Bool {
        placeAll()
        guard let above = wantAbove(bookID), let moved = WantList.swapping(bookID, above, in: wantOrder) else { return false }
        wantOrder = moved
        saveWantOrder()
        return true
    }

    /// Swaps the book with the one below it. Returns false at the bottom.
    @discardableResult
    func moveWantDown(_ bookID: UUID) -> Bool {
        placeAll()
        guard let below = WantList.below(bookID, in: visibleWantOrder),
              let moved = WantList.swapping(bookID, below, in: wantOrder) else { return false }
        wantOrder = moved
        saveWantOrder()
        return true
    }

    private func saveWantOrder() { try? store.saveWantOrder(wantOrder) }

    /// Moves books on the want-to-read list as a List's drag does (offsets in `visibleWantOrder`).
    /// Applies a reading order Claude proposed: `first` at the top in that order, `last` at the bottom, everything
    /// else keeping its order between. Returns the order before, for Undo.
    @discardableResult
    func applyReadingOrder(first: [UUID], last: [UUID]) -> [UUID] {
        let before = visibleWantOrder
        let known = Set(before)
        let top = first.filter { known.contains($0) }
        let bottom = last.filter { known.contains($0) && !top.contains($0) }
        let moved = Set(top + bottom)
        let middle = before.filter { !moved.contains($0) }
        let visible = top + middle + bottom
        wantOrder = visible + wantOrder.filter { !known.contains($0) }
        saveWantOrder()
        return before
    }

    /// Puts back an order saved by `applyReadingOrder`.
    func restoreReadingOrder(_ order: [UUID]) {
        let known = Set(order)
        wantOrder = order + wantOrder.filter { !known.contains($0) }
        saveWantOrder()
    }

    func moveWants(fromOffsets source: IndexSet, toOffset destination: Int) {
        var visible = visibleWantOrder
        visible.move(fromOffsets: source, toOffset: destination)
        // Books that didn't load keep their saved places at the end.
        wantOrder = visible + wantOrder.filter { !visible.contains($0) }
        saveWantOrder()
    }

    /// Puts books at the top, halfway down, or at the bottom of the reading order, keeping their order among
    /// themselves. Only the reading order changes; finished books and books that didn't load keep their places.
    func place(_ bookIDs: [UUID], at placement: WantList.Placement) {
        placeAll()
        let shown = visibleWantOrder
        let moving = bookIDs.filter { shown.contains($0) }
        guard !moving.isEmpty else { return }
        wantOrder = WantList.placing(moving, at: placement, in: wantOrder, shown: Set(shown))
        saveWantOrder()
    }

    /// Moves a book to the top of the want-to-read list.
    func moveWantToTop(_ bookID: UUID) {
        placeAll()
        guard let i = wantOrder.firstIndex(of: bookID) else { return }
        wantOrder.remove(at: i)
        wantOrder.insert(bookID, at: 0)
        saveWantOrder()
    }

    /// Moves a book to the bottom of the reading order (0.61.8): "Read last".
    func moveWantToBottom(_ bookID: UUID) {
        placeAll()
        let shown = Set(visibleWantOrder)
        guard let i = wantOrder.firstIndex(of: bookID), shown.contains(bookID) else { return }
        wantOrder.remove(at: i)
        // After the last book still in the order; books that didn't load keep their places after that.
        let lastShown = wantOrder.lastIndex { shown.contains($0) } ?? -1
        wantOrder.insert(bookID, at: lastShown + 1)
        saveWantOrder()
    }

    // MARK: Audible history

    /// What the reader brought in from Amazon's copy of their Audible data, if anything.
    var audible: AudibleData? {
        if !audibleLoaded { audibleStore = store.loadAudible(); audibleLoaded = true }
        return audibleStore
    }
    private var audibleStore: AudibleData?

    // MARK: Paper copies

    /// Paper copies the reader owns, by book id (Books/print.json).
    var prints: [UUID: PrintCopy] {
        if !printsLoaded { printStore = store.loadPrints(); printsLoaded = true }
        return printStore
    }
    private var printStore: [UUID: PrintCopy] = [:]
    @ObservationIgnored private var printsLoaded = false

    func printCopy(_ bookID: UUID) -> PrintCopy? { prints[bookID] }

    /// A book added from paper, with no file behind it.
    func isPaperOnly(_ bookID: UUID) -> Bool {
        if prints[bookID]?.paperOnly == true { return true }
        // Also when print.json is missing or damaged: a book with no pages and no file to read or play.
        guard let book = book(id: bookID), book.pageCount == 0 else { return false }
        return !isAudio(bookID) && !FileManager.default.fileExists(atPath: pdfURL(for: bookID).path)
    }

    func setPrint(_ copy: PrintCopy?, for bookID: UUID) {
        var all = prints
        all[bookID] = copy
        printStore = all
        try? store.savePrints(all)
    }

    /// Adds a book the reader owns only on paper: no file, and a cover found from the ISBN, title and author.
    func addPaperBook(title: String, author: String?, copy: PrintCopy) throws -> Book {
        let book = Book(title: title, pageCount: 0)
        try store.save(book)
        books.append(book)
        setKind(.book, for: book.id)
        if let author, !author.isEmpty { setAuthor(author, for: book.id) }
        var paper = copy
        paper.paperOnly = true
        setPrint(paper, for: book.id)
        return book
    }
    @ObservationIgnored private var audibleLoaded = false

    /// Reads the export off the main thread and keeps it (replacing any earlier import).
    func importAudible(from url: URL) async throws -> AudibleData {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try await Task.detached(priority: .userInitiated) { try AudibleImport.read(url) }.value
        try store.saveAudible(data)
        audibleStore = data
        audibleLoaded = true
        return data
    }

    func removeAudible() {
        try? store.saveAudible(nil)
        audibleStore = nil
        audibleLoaded = true
    }

    // MARK: Covers

    /// The book shows a plain cloth cover (a letter on cloth) because there's no picture to draw: no chosen cover, no
    /// cover picture of its own, and no scan whose first page can be drawn (a missing, locked or unreadable PDF, or
    /// one that's really an EPUB or audiobook). Exactly when BookCover falls back to cloth.
    func lacksCover(_ bookID: UUID) -> Bool {
        if let known = coverless[bookID] { return known }
        let lacks = Self.drawsCloth(folder: store.folder(for: bookID))
        coverless[bookID] = lacks
        return lacks
    }

    /// The same steps as ThumbnailCache.image(for:), in the same order: a chosen cover, then the PDF's first page
    /// when there is a PDF, otherwise the book's own cover picture.
    nonisolated static func drawsCloth(folder: URL) -> Bool {
        if UIImage(contentsOfFile: folder.appendingPathComponent("found-cover.jpg").path) != nil { return false }
        let pdf = folder.appendingPathComponent("source.pdf")
        if FileManager.default.fileExists(atPath: pdf.path) { return PDFDocument(url: pdf)?.page(at: 0) == nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent("cover.jpg").path) == nil
    }

    /// Every book showing a cloth cover, checked fresh and off the main thread (opening hundreds of PDFs takes a while).
    func findBooksLackingCovers() async -> [UUID] {
        let folders = books.map { ($0.id, store.folder(for: $0.id)) }
        let checked = await Task.detached(priority: .userInitiated) {
            folders.map { ($0.0, Library.drawsCloth(folder: $0.1)) }
        }.value
        for (id, lacks) in checked { coverless[id] = lacks }
        return checked.filter(\.1).map(\.0)
    }
    /// Remembered for the session (opening each PDF is slow); forgotten when a cover is chosen or removed.
    @ObservationIgnored private var coverless: [UUID: Bool] = [:]


    /// Keeps the cover the reader chose (`found-cover.jpg`, shown before any other picture).
    func saveFoundCover(_ jpeg: Data, for bookID: UUID) throws {
        let folder = store.folder(for: bookID)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try jpeg.write(to: folder.appendingPathComponent("found-cover.jpg"), options: [.atomic])
        coverless[bookID] = nil
        ThumbnailCache.forget(pdfURL(for: bookID))
        CoverRefresh.shared.version += 1
    }

    /// Goes back to the book's own cover.
    func removeFoundCover(for bookID: UUID) {
        try? FileManager.default.removeItem(at: store.folder(for: bookID).appendingPathComponent("found-cover.jpg"))
        coverless[bookID] = nil
        ThumbnailCache.forget(pdfURL(for: bookID))
        CoverRefresh.shared.version += 1
    }

    /// 0.64.1: the picture a title shows everywhere: a cover the reader chose with Find a cover on any of its copies
    /// first, then this copy's own. So the player, the book page and Home show the same cover.
    func titleCoverURL(for bookID: UUID) -> URL {
        if hasFoundCover(bookID) { return pdfURL(for: bookID) }
        let others = linkedCopies(of: bookID).map(\.bookID).filter { $0 != bookID }
        if let chosen = others.first(where: { hasFoundCover($0) }) { return pdfURL(for: chosen) }
        // 0.65.0: then a printed book's own cover (a paper copy's from its ISBN, an ebook's or scan's) over an
        // audiobook's square art, so the title looks like the book on the shelf.
        if isAudio(bookID), let printed = others.first(where: { !isAudio($0) &&
            (FileManager.default.fileExists(atPath: store.coverURL(for: $0).path)
             || FileManager.default.fileExists(atPath: pdfURL(for: $0).path)) }) {
            return pdfURL(for: printed)
        }
        return pdfURL(for: bookID)
    }

    func hasFoundCover(_ bookID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: store.folder(for: bookID).appendingPathComponent("found-cover.jpg").path)
    }

    // MARK: Authors

    /// Who wrote the book, when known.
    func author(of bookID: UUID) -> String? {
        if authors.isEmpty, !authorsLoaded { authors = store.loadAuthors(); authorsLoaded = true }
        return authors[bookID].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The reader's own entry (empty clears it).
    func setAuthor(_ name: String, for bookID: UUID) {
        _ = author(of: bookID)
        authors[bookID] = AuthorFinder.clean(name) ?? ""
        try? store.saveAuthors(authors)
    }

    /// Looks inside books not yet checked for an author, once each, in the background.
    func findAuthors() {
        _ = author(of: UUID())
        let todo = books.map(\.id).filter { authors[$0] == nil }
        guard !todo.isEmpty, !findingAuthors else { return }
        findingAuthors = true
        let store = self.store
        Task {
            for id in todo {
                let found = await Task.detached(priority: .utility) { await AuthorFinder.find(folder: store.folder(for: id)) }.value
                if authors[id] == nil { authors[id] = found ?? "" }
            }
            try? store.saveAuthors(authors)
            findingAuthors = false
        }
    }

    // MARK: Conversations

    func chat(for bookID: UUID) -> BookChat { store.loadChat(for: bookID) }

    func saveChat(_ chat: BookChat, for bookID: UUID) {
        try? store.saveChat(chat, for: bookID)
    }

    /// The paragraph at a reading position, as plain text, if that page is converted.
    func passage(bookID: UUID, at position: ReadingPosition) -> String? {
        guard let book = book(id: bookID), let text = book.pages[safe: position.page]?.text else { return nil }
        let chunks = TextChunker.chunks(from: text)
        guard let chunk = chunks[safe: position.chunk] ?? chunks.first else { return nil }
        if let figure = FigureMarkup.token(in: chunk) { return "[Figure: \(figure.caption)]" }
        return chunk
    }

    func shadowStudy(for bookID: UUID) -> ShadowStudy? { store.loadShadowStudy(for: bookID) }

    func saveShadowStudy(_ study: ShadowStudy, for bookID: UUID) {
        try? store.saveShadowStudy(study, for: bookID)
    }

    // MARK: Last opened

    /// Puts a book's last-opened time back (nil takes it off), for Undo (0.61.2).
    func restoreOpened(_ bookID: UUID, to date: Date?) {
        lastOpened[bookID] = date
        try? store.saveRecents(lastOpened)
    }

    func markOpened(_ bookID: UUID, at date: Date = Date()) {
        guard book(id: bookID) != nil else { return }
        lastOpened[bookID] = date
        try? store.saveRecents(lastOpened)
        if notNow.remove(bookID) != nil { try? store.saveNotNow(notNow) }
    }

    /// "Not now": off Now reading until the reader opens it again. Place, notes and shelves stay.
    func setNotNow(_ bookID: UUID) {
        guard let book = book(id: bookID), notNow.insert(bookID).inserted else { return }
        try? store.saveNotNow(notNow)
        // 0.69.4: when it went back on the shelf, and where it was left, for the reader's own record.
        record(ListenEvent(kind: .shelved, position: book.position), for: bookID)
    }

    /// On Now reading: unfinished, not set aside, and opened or with converted pages.
    func isReadingNow(_ bookID: UUID) -> Bool {
        guard let book = book(id: bookID), !isFinished(bookID), !notNow.contains(bookID) else { return false }
        return lastOpened[bookID] != nil || book.convertedCount > 0
    }

    func markMadeAudio(_ bookID: UUID) {
        guard madeAudio.insert(bookID).inserted else { return }
        try? store.saveMadeAudio(madeAudio)
    }

    /// Undo for Not now.
    func clearNotNow(_ bookID: UUID) {
        if notNow.remove(bookID) != nil { try? store.saveNotNow(notNow) }
    }

    /// The item opened or listened to most recently, if any.
    var mostRecentlyOpened: Book? {
        books
            .compactMap { book in lastOpened[book.id].map { (book, $0) } }
            .max { $0.1 < $1.1 }?.0
    }

    // MARK: Conversion work

    func isReconverting(_ bookID: UUID) -> Bool { reconvertProgress[bookID] != nil }

    /// The next page this book needs converted, or nil when there is nothing to do.
    /// Converting again comes first; otherwise the first unconverted page that hasn't failed too often.
    /// Single pages the reader asked to convert again (Report this page). Each keeps its text until the new one is
    /// saved; not stored, so quitting simply leaves the old text.
    @ObservationIgnored private var pagesAgain: [UUID: Set<Int>] = [:]

    func convertPageAgain(bookID: UUID, page: Int) {
        pagesAgain[bookID, default: []].insert(page)
    }

    func nextPageToWork(on book: Book) -> Int? {
        if let again = pagesAgain[book.id]?.min() { return again }
        if let next = reconvertProgress[book.id] {
            return next < book.pageCount ? next : nil
        }
        return book.pages.first { $0.text == nil && $0.failedAttempts < ConversionQueue.maxFailuresPerPage }?.index
    }

    /// Gives failed pages a fresh set of tries. Called when the reader taps Convert or Continue.
    func resetFailures(bookID: UUID) {
        guard let book = self.book(id: bookID), book.pages.contains(where: { $0.failedAttempts > 0 && $0.text == nil }) else { return }
        _ = mutate(bookID) { book in
            for i in book.pages.indices where book.pages[i].text == nil { book.pages[i].failedAttempts = 0 }
        }
    }

    // MARK: Kinds

    func kind(of book: Book) -> LibraryKind {
        if let set = kindOverrides[book.id] { return set }
        return isEPUB(book.id) || isAudio(book.id) ? .book : LibraryKind.guess(pageCount: book.pageCount)
    }

    func setKind(_ kind: LibraryKind, for bookID: UUID) {
        kindOverrides[bookID] = kind
        try? store.saveKinds(kindOverrides)
    }

    func items(_ filter: LibraryFilter) -> [Book] {
        if filter == .readingNow {
            return shelfBooks.filter { isReadingNow($0.id) && lastOpened[$0.id] != nil }
                .sorted { (lastOpened[$0.id] ?? .distantPast) > (lastOpened[$1.id] ?? .distantPast) }
        }
        let finished = Set(activity.finished.keys.compactMap(UUID.init(uuidString:)))
        let found = LibraryFilter.items(shelfBooks, filter: filter, shelves: shelves, kindOf: kind(of:), wants: wants, finished: finished)
        return filter == .mostWanted ? found : LibrarySort.sorted(found, by: sort, wants: wants)
    }

    func title(for filter: LibraryFilter) -> String {
        switch filter {
        case .all: return "All"
        case .mostWanted: return "Reading order"
        case .finished: return "Finished"
        case .readingNow: return "Now reading"
        case .kind(let kind): return kind.pluralTitle
        case .shelf(let id): return shelves.first { $0.id == id }?.name ?? "Shelf"
        }
    }

    // MARK: Shelves

    var sections: [ShelfSection] { ShelfSection.sections(books: books, shelves: shelves) }

    func shelf(containing bookID: UUID) -> Shelf? {
        shelves.first { $0.bookIDs.contains(bookID) }
    }

    @discardableResult
    func addShelf(named name: String) -> UUID? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let shelf = Shelf(name: trimmed)
        shelves.append(shelf)
        saveShelves()
        return shelf.id
    }

    func renameShelf(_ shelfID: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = shelves.firstIndex(where: { $0.id == shelfID }) else { return }
        shelves[i].name = trimmed
        saveShelves()
    }

    /// Removes the shelf only. Its books stay in the library, on no shelf.
    func deleteShelf(_ shelfID: UUID) {
        shelves.removeAll { $0.id == shelfID }
        saveShelves()
    }

    /// Puts a book on a shelf (taking it off any other), or on no shelf when `shelfID` is nil.
    func move(bookID: UUID, toShelf shelfID: UUID?) {
        for i in shelves.indices { shelves[i].bookIDs.removeAll { $0 == bookID } }
        if let shelfID, let i = shelves.firstIndex(where: { $0.id == shelfID }) {
            shelves[i].bookIDs.append(bookID)
        }
        saveShelves()
    }

    func moveShelf(fromOffsets: IndexSet, toOffset: Int) {
        shelves.move(fromOffsets: fromOffsets, toOffset: toOffset)
        saveShelves()
    }

    /// Moves a shelf one place up (-1) or down (+1) on the home screen. Returns false at either end.
    @discardableResult
    func nudgeShelf(_ shelfID: UUID, by step: Int) -> Bool {
        guard let i = shelves.firstIndex(where: { $0.id == shelfID }) else { return false }
        let j = i + step
        guard shelves.indices.contains(j) else { return false }
        shelves.swapAt(i, j)
        saveShelves()
        return true
    }

    private func saveShelves() {
        try? store.saveShelves(shelves)
    }

    func book(id: UUID) -> Book? {
        _ = books.count
        guard let i = bookIndex[id], i < books.count, books[i].id == id else { return books.first { $0.id == id } }
        return books[i]
    }

    /// Imports a PDF or an EPUB picked from Files.
    @discardableResult
    func importFile(from url: URL) async throws -> Book {
        let ext = url.pathExtension.lowercased()
        if ext == "zip" { return try await importZip(from: url) }
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { return try await importFolder(from: url) }
        if AudiobookReader.extensions.contains(ext) { return try await importAudiobook(from: url) }
        let book = ext == "epub" ? try await importEPUB(from: url) : try importPDF(from: url)
        if let source = store.sourceURL(for: book.id) {
            let print = await Task.detached(priority: .userInitiated) { FileFingerprint.of(source) }.value
            if let print { setFingerprint(print, for: book.id) }
        }
        return book
    }

    /// EPUBs already hold their text: every chapter is ready at once, and nothing goes to Claude.
    /// Reading, unzipping and saving pictures happen off the main thread so a large book doesn't freeze the screen.
    @discardableResult
    func importEPUB(from url: URL) async throws -> Book {
        let id = UUID()
        let store = self.store
        let (data, content) = try await Task.detached(priority: .userInitiated) { () throws -> (Data, EPUBReader.Content) in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            do {
                let content = try EPUBReader.read(data) { image in try? store.saveFigure(image, bookID: id) }
                return (data, content)
            } catch {
                try? store.delete(id: id)
                throw error
            }
        }.value
        do {
            let title = content.title ?? url.deletingPathExtension().lastPathComponent
            var book = Book(id: id, title: title, pageCount: content.chapters.count)
            for (i, text) in content.chapters.enumerated() { book.pages[i].text = text }
            try store.storeEPUB(data, cover: content.cover, for: id)
            try store.save(book)
            books.insert(book, at: 0)
            return book
        } catch {
            try? store.delete(id: id)
            throw error
        }
    }

    func isEPUB(_ bookID: UUID) -> Bool {
        if let known = epubCache[bookID] { return known }
        let value = store.isEPUB(bookID)
        epubCache[bookID] = value
        return value
    }

    /// Whether each book is an EPUB, remembered so redraws don't check the disk every time.
    @ObservationIgnored private var epubCache: [UUID: Bool] = [:]

    /// "Chapter" for EPUBs, "Page" for PDFs.
    func unitName(for bookID: UUID) -> String { isEPUB(bookID) || isAudio(bookID) ? "Chapter" : "Page" }

    /// Imports a PDF picked from Files. Handles security-scoped URLs.
    @discardableResult
    func importPDF(from url: URL) throws -> Book {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let document = PDFDocument(url: url) else { throw LibraryError.unreadablePDF }
        guard document.pageCount > 0 else { throw LibraryError.emptyPDF }

        let title = Library.title(for: document, fallbackURL: url)
        let book = Book(title: title, pageCount: document.pageCount)
        try store.storePDF(from: url, for: book.id)
        try store.save(book)
        books.insert(book, at: 0)
        return book
    }

    static func title(for document: PDFDocument, fallbackURL: URL) -> String {
        if let t = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String {
            let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return fallbackURL.deletingPathExtension().lastPathComponent
    }

    /// Saves a page's text. Returns false if it couldn't be written to disk.
    /// When converting again, the page's old pictures are removed once the new text is safely saved.
    @discardableResult
    func setPageText(bookID: UUID, index: Int, text: String) -> Bool {
        pagesAgain[bookID]?.remove(index)
        if var record = onPhoneCache[bookID] ?? Optional(store.loadOnPhone(for: bookID)), record.read.contains(index),
           book(id: bookID)?.pages[safe: index]?.text != nil {
            // Claude's text replaces the iPhone's reading of this page.
            record.read.remove(index)
            record.unsure.remove(index)
            onPhoneCache[bookID] = record
            try? store.saveOnPhone(record, for: bookID)
        }
        let oldText = book(id: bookID)?.pages[safe: index]?.text
        // New text for a page: its word boxes no longer line up, so they're worked out again when next shown.
        if oldText != nil, !isEPUB(bookID) {
            anchorCache["\(bookID)#\(index)"] = nil
            anchorMisses.insert("\(bookID)#\(index)")
            store.retireAnchors(for: bookID, page: index)
        }
        let saved = mutate(bookID) { book in
            guard book.pages.indices.contains(index) else { return }
            book.pages[index].text = text
            book.pages[index].failedAttempts = 0
        }
        guard saved else { return false }
        defer { onPageConverted?(bookID, index) }
        if let oldText {
            let keep = Set(FigureMarkup.figureIDs(in: text))
            for id in FigureMarkup.figureIDs(in: oldText) where !keep.contains(id) {
                store.deleteFigure(bookID: bookID, figureID: id)
            }
        }
        if let next = reconvertProgress[bookID], next == index {
            let pageCount = book(id: bookID)?.pageCount ?? 0
            if index + 1 >= pageCount {
                reconvertProgress.removeValue(forKey: bookID)
            } else {
                reconvertProgress[bookID] = index + 1
            }
            try? store.saveReconvert(reconvertProgress)
        }
        return true
    }

    func markPageFailed(bookID: UUID, index: Int) {
        // A page asked for again that fails keeps its old text; don't try it forever.
        if pagesAgain[bookID]?.remove(index) != nil, book(id: bookID)?.pages[safe: index]?.text != nil { return }
        // A page that fails while converting again keeps its old text; move on to the next page.
        if let next = reconvertProgress[bookID], next == index {
            let pageCount = book(id: bookID)?.pageCount ?? 0
            if index + 1 >= pageCount { reconvertProgress.removeValue(forKey: bookID) } else { reconvertProgress[bookID] = index + 1 }
            try? store.saveReconvert(reconvertProgress)
            return
        }
        _ = mutate(bookID) { book in
            guard book.pages.indices.contains(index) else { return }
            book.pages[index].failedAttempts += 1
        }
        // A page given up on is skipped when listening, so a player waiting for it can move on.
        if let attempts = book(id: bookID)?.pages[safe: index]?.failedAttempts, attempts >= ConversionQueue.maxFailuresPerPage {
            onPageConverted?(bookID, index)
        }
    }

    /// Updates the position at once and writes it to disk within a couple of seconds, so listening doesn't
    /// rewrite the whole book file after every paragraph. `flushPositions()` writes immediately.
    func setPosition(bookID: UUID, position: ReadingPosition) {
        guard let i = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[i].position = position
        unsavedPositions.insert(bookID)
        positionSaveTask?.cancel()
        positionSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.flushPositions()
        }
    }

    /// Writes any positions not yet saved. Called when the app goes to the background.
    func flushPositions() {
        positionSaveTask?.cancel()
        positionSaveTask = nil
        let pending = unsavedPositions
        unsavedPositions.removeAll()
        for id in pending {
            if let book = book(id: id) { try? store.save(book) }
        }
    }

    func rename(bookID: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutate(bookID) { $0.title = trimmed }
    }

    /// 0.68.0 (audit D-63): a book deleted with Undo. It leaves the library at once but nothing on disk changes for
    /// ten seconds; Undo puts it back where it was. If the app closes first, it is simply still there next time.
    struct HeldDelete: Equatable { let book: Book; let index: Int; var trashFolderCopy = false; let id = UUID()
        /// More books deleted together (0.73.0: a group of loose parts, or a selection), restored together by Undo.
        var others: [Book] = []
        static func == (a: HeldDelete, b: HeldDelete) -> Bool { a.id == b.id } }
    private(set) var heldDelete: HeldDelete?

    /// `trashFolderCopy` (0.69.0, Switch only): when the ten seconds are up, the recording's copy in the reader's
    /// folder goes to Recently Deleted too.
    func deleteWithUndo(bookID: UUID, trashFolderCopy: Bool = false) {
        commitHeldDelete()
        guard let i = books.firstIndex(where: { $0.id == bookID }) else { return }
        let held = HeldDelete(book: books.remove(at: i), index: i, trashFolderCopy: trashFolderCopy)
        heldDelete = held
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if self?.heldDelete == held { self?.commitHeldDelete() }
        }
    }

    func undoDelete() {
        guard let held = heldDelete else { return }
        heldDelete = nil
        books.insert(held.book, at: min(held.index, books.count))
        books.append(contentsOf: held.others)
    }

    /// Several books at once, with the same ten-second Undo (0.73.0). Nothing in the reader's folder is touched.
    func deleteManyWithUndo(_ ids: [UUID]) {
        commitHeldDelete()
        let doomed = Set(ids)
        guard let first = ids.first, let i = books.firstIndex(where: { $0.id == first }) else { return }
        let lead = books.remove(at: i)
        let others = books.filter { doomed.contains($0.id) && $0.id != first }
        books.removeAll { doomed.contains($0.id) }
        let held = HeldDelete(book: lead, index: i, others: others)
        heldDelete = held
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if self?.heldDelete == held { self?.commitHeldDelete() }
        }
    }

    /// Deletes the held book for good (after ten seconds, or when another delete starts).
    func commitHeldDelete() {
        guard let held = heldDelete else { return }
        heldDelete = nil
        // Before delete(), which forgets the folder record.
        if held.trashFolderCopy { AudioStorage.shared.trashFolderCopy(of: held.book.id) }
        delete(bookID: held.book.id)
        for other in held.others { delete(bookID: other.id) }
    }

    /// Switch (0.69.0): the new recording takes the old one's place. Its links with the ebook and paper copy, the
    /// listening place (same chapter and fraction), notes and clips, shelves, place in the reading order and on Now
    /// reading move to it; then the old recording is deleted with the ten-second Undo, and its folder copy goes to
    /// Recently Deleted. Undo brings the old recording back as a second copy.
    func switchRecording(from oldID: UUID, to newID: UUID) {
        guard oldID != newID, isAudio(oldID), isAudio(newID), book(id: oldID) != nil, book(id: newID) != nil else { return }
        // Place
        if let a = audioInfo(for: oldID), let b = audioInfo(for: newID), a.seconds > 0 {
            setAudioSeconds(NarratorFinder.seconds(a.seconds, from: a, to: b), for: newID)
        }
        // Links
        if let text = pairedText(forAudio: oldID) { pair(audio: newID, text: text) }
        // Notes and clips, at the same point in the new recording
        let old = notes(for: oldID)
        if !old.isEmpty, let a = audioInfo(for: oldID), let b = audioInfo(for: newID) {
            var list = notes(for: newID)
            for var note in old {
                let at = NarratorFinder.seconds(a.start(of: note.position.page), from: a, to: b)
                note.position = ReadingPosition(page: b.chapter(at: at), chunk: 0)
                list.append(note)
            }
            notesByBook[newID] = list
            notesVersion += 1
            try? store.saveNotes(list, for: newID)
        }
        // Shelves
        if shelves.contains(where: { $0.bookIDs.contains(oldID) }) {
            for i in shelves.indices where shelves[i].bookIDs.contains(oldID) && !shelves[i].bookIDs.contains(newID) {
                shelves[i].bookIDs.append(newID)
            }
            saveShelves()
        }
        // Reading order and Now reading
        if let i = wantOrder.firstIndex(of: oldID) {
            wantOrder.removeAll { $0 == newID }
            wantOrder.insert(newID, at: min(i, wantOrder.count))
            saveWantOrder()
        }
        if let opened = lastOpened[oldID] {
            lastOpened[newID] = max(opened, lastOpened[newID] ?? .distantPast)
            try? store.saveRecents(lastOpened)
        }
        deleteWithUndo(bookID: oldID, trashFolderCopy: true)
    }

    func delete(bookID: UUID) {
        try? store.delete(id: bookID)
        AudioStorage.shared.forget(bookID)
        books.removeAll { $0.id == bookID }
        if kindOverrides.removeValue(forKey: bookID) != nil {
            try? store.saveKinds(kindOverrides)
        }
        if reconvertProgress.removeValue(forKey: bookID) != nil {
            try? store.saveReconvert(reconvertProgress)
        }
        unsavedPositions.remove(bookID)
        if let paper = prints[bookID] {
            // A paper copy marked on one half of a pair stays with the other half.
            if !paper.paperOnly, let other = partner(of: bookID), prints[other] == nil { setPrint(paper, for: other) }
            setPrint(nil, for: bookID)
        }
        if declinedShelfSuggestions.remove(bookID) != nil {
            try? store.saveDeclinedSuggestions(declinedShelfSuggestions)
        }
        if let i = wantOrder.firstIndex(of: bookID) {
            wantOrder.remove(at: i)
            saveWantOrder()
        }
        if notNow.remove(bookID) != nil { try? store.saveNotNow(notNow) }
        if madeAudio.remove(bookID) != nil { try? store.saveMadeAudio(madeAudio) }
        if lastOpened.removeValue(forKey: bookID) != nil {
            try? store.saveRecents(lastOpened)
        }
        notesByBook.removeValue(forKey: bookID)
        WidgetBridge.forget(bookID)
        chapterMaps.removeValue(forKey: bookID)
        logs.removeValue(forKey: bookID)
        headingCache.removeValue(forKey: bookID)
        sectionCache.removeValue(forKey: bookID)
        epubCache.removeValue(forKey: bookID)
        audioCache.removeValue(forKey: bookID)
        if fingerprints.removeValue(forKey: bookID) != nil { try? store.saveFingerprints(fingerprints) }
        unpair(bookID)
        if activity.finished.removeValue(forKey: bookID.uuidString) != nil {
            try? store.saveActivity(activity)
        }
        if shelves.contains(where: { $0.bookIDs.contains(bookID) }) {
            for i in shelves.indices { shelves[i].bookIDs.removeAll { $0 == bookID } }
            saveShelves()
        }
    }

    func pdfURL(for bookID: UUID) -> URL {
        store.pdfURL(for: bookID)
    }

    func figureURL(bookID: UUID, figureID: String) -> URL {
        store.figureURL(bookID: bookID, figureID: figureID)
    }

    func saveFigure(_ jpeg: Data, bookID: UUID) -> String? {
        try? store.saveFigure(jpeg, bookID: bookID)
    }

    /// Starts converting the whole book again from page 1. Nothing is erased: each page's text and pictures
    /// are replaced only when its new version has been saved. Stopping partway leaves a mix of old and new pages.
    func startReconvert(bookID: UUID) {
        // Every page's text will be replaced, so its mood starts again (the old scores are kept out of use, not reused).
        let blank = BookMood(convertedPages: -1, raw: [])
        moods[bookID] = blank
        moodMisses.remove(bookID)
        try? store.saveMood(blank, for: bookID)
        guard book(id: bookID) != nil else { return }
        reconvertProgress[bookID] = 0
        try? store.saveReconvert(reconvertProgress)
    }

    /// Saves a change to a book. Returns false if it couldn't be written to disk.
    @discardableResult
    private func mutate(_ bookID: UUID, _ change: (inout Book) -> Void) -> Bool {
        guard let i = books.firstIndex(where: { $0.id == bookID }) else { return false }
        change(&books[i])
        do {
            try store.save(books[i])
            return true
        } catch {
            return false
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
