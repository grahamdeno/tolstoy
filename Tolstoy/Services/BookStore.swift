import Foundation

/// Reads and writes books on disk. One folder per book:
///   <root>/<book id>/book.json   metadata, page text, reading position
///   <root>/<book id>/source.pdf  the original PDF
/// Everything stays on the phone.
struct BookStore {
    let root: URL

    static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Books", isDirectory: true)
    }

    func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func pdfURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("source.pdf")
    }

    func epubURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("source.epub")
    }

    /// Cover picture for an EPUB (PDF covers are drawn from the first page instead).
    func coverURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("cover.jpg")
    }

    func isEPUB(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: epubURL(for: id).path)
    }

    // MARK: Audiobooks

    /// audio.json: the sound file's name, length, chapters and where the listener is.
    func audioInfoURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("audio.json")
    }

    func isAudio(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: audioInfoURL(for: id).path)
    }

    /// The sound file: source.m4b, source.mp3 and so on.
    func audioFileURL(for id: UUID, info: AudioInfo) -> URL {
        folder(for: id).appendingPathComponent(info.fileName)
    }

    func storeAudio(from source: URL, for id: UUID) throws -> String {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        let ext = source.pathExtension.lowercased()
        let name = "source.\(ext.isEmpty ? "m4a" : ext)"
        let dest = folder(for: id).appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
        try FileManager.default.copyItem(at: source, to: dest)
        return name
    }

    /// Nil when there's no audio.json. A damaged one is set aside (never deleted) and reads as none.
    func loadAudioInfo(for id: UUID) -> AudioInfo? {
        let url = audioInfoURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let info = try? decoder.decode(AudioInfo.self, from: data) else {
            let aside = folder(for: id).appendingPathComponent("audio.damaged-\(UUID().uuidString.prefix(8)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            return nil
        }
        return info
    }

    func saveAudioInfo(_ info: AudioInfo, for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        try encoder.encode(info).write(to: audioInfoURL(for: id), options: [.atomic])
    }

    // MARK: Reader profile

    /// profile.json: the reader profile Claude wrote, when asked.
    var profileURL: URL { root.appendingPathComponent("profile.json") }

    func loadProfile() -> ReaderProfile? {
        guard let data = try? Data(contentsOf: profileURL) else { return nil }
        guard let profile = try? decoder.decode(ReaderProfile.self, from: data) else {
            setAside(profileURL)
            return nil
        }
        // A reply that was only the cut-off note (0.32 and 0.33) isn't a profile.
        return profile.text.hasPrefix("[The rest of this page was cut off") ? nil : profile
    }

    func saveProfile(_ profile: ReaderProfile) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(profile).write(to: profileURL, options: [.atomic])
    }

    var audibleURL: URL { root.appendingPathComponent("audible.json") }

    /// The reader's imported Audible history. A damaged file is set aside, never deleted.
    func loadAudible() -> AudibleData? {
        guard let data = try? Data(contentsOf: audibleURL) else { return nil }
        guard let value = try? decoder.decode(AudibleData.self, from: data) else {
            setAside(audibleURL)
            return nil
        }
        return value
    }

    func saveAudible(_ value: AudibleData?) throws {
        guard let value else { try? FileManager.default.removeItem(at: audibleURL); return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(value).write(to: audibleURL, options: [.atomic])
    }

    var printURL: URL { root.appendingPathComponent("print.json") }

    /// Paper copies the reader owns, by book id. A damaged file is set aside.
    func loadPrints() -> [UUID: PrintCopy] {
        guard let data = try? Data(contentsOf: printURL) else { return [:] }
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            setAside(printURL)
            return [:]
        }
        // Entry by entry, so one damaged entry doesn't lose the rest.
        var found: [UUID: PrintCopy] = [:]
        for (key, value) in raw {
            guard let id = UUID(uuidString: key), let entry = try? JSONSerialization.data(withJSONObject: value),
                  let copy = try? decoder.decode(PrintCopy.self, from: entry) else { continue }
            found[id] = copy
        }
        return found
    }

    func savePrints(_ value: [UUID: PrintCopy]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: value.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: printURL, options: [.atomic])
    }

    var suggestionsURL: URL { root.appendingPathComponent("suggestions.json") }

    /// The last What to read next Claude wrote (same shape as the profile). A damaged file is set aside.
    func loadSuggestions() -> ReaderProfile? {
        guard let data = try? Data(contentsOf: suggestionsURL) else { return nil }
        guard let value = try? decoder.decode(ReaderProfile.self, from: data) else {
            setAside(suggestionsURL)
            return nil
        }
        return value.text.hasPrefix("[The rest of this page was cut off") ? nil : value
    }

    var libraryChatURL: URL { root.appendingPathComponent("library-chat.json") }

    /// The conversation with Claude about the whole library (Discover). A damaged file is set aside.
    func loadLibraryChat() -> [LibraryChatMessage] {
        guard let data = try? Data(contentsOf: libraryChatURL) else { return [] }
        guard let value = try? decoder.decode([LibraryChatMessage].self, from: data) else {
            setAside(libraryChatURL)
            return []
        }
        return value
    }

    func saveLibraryChat(_ value: [LibraryChatMessage]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(value).write(to: libraryChatURL, options: [.atomic])
    }

    func saveSuggestions(_ value: ReaderProfile) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(value).write(to: suggestionsURL, options: [.atomic])
    }

    // MARK: Pairs and fingerprints

    /// pairs.json: audiobook id to the ebook or PDF it's paired with.
    var pairsURL: URL { root.appendingPathComponent("pairs.json") }

    func loadPairs() -> [UUID: UUID] {
        guard let data = try? Data(contentsOf: pairsURL) else { return [:] }
        guard let raw = try? decoder.decode([String: String].self, from: data) else {
            setAside(pairsURL)
            return [:]
        }
        var result: [UUID: UUID] = [:]
        for (k, v) in raw { if let a = UUID(uuidString: k), let t = UUID(uuidString: v) { result[a] = t } }
        return result
    }

    func savePairs(_ pairs: [UUID: UUID]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: pairs.map { ($0.key.uuidString, $0.value.uuidString) })
        try encoder.encode(raw).write(to: pairsURL, options: [.atomic])
    }

    /// fingerprints.json: each book's source file fingerprint (SHA-256), for spotting duplicates.
    var fingerprintsURL: URL { root.appendingPathComponent("fingerprints.json") }

    func loadFingerprints() -> [UUID: String] {
        guard let data = try? Data(contentsOf: fingerprintsURL) else { return [:] }
        guard let raw = try? decoder.decode([String: String].self, from: data) else {
            setAside(fingerprintsURL)
            return [:]
        }
        var result: [UUID: String] = [:]
        for (k, v) in raw { if let id = UUID(uuidString: k) { result[id] = v } }
        return result
    }

    func saveFingerprints(_ prints: [UUID: String]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: prints.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: fingerprintsURL, options: [.atomic])
    }

    /// The file a book came from: its PDF, EPUB or sound file.
    func sourceURL(for id: UUID) -> URL? {
        if let info = loadAudioInfo(for: id) { return audioFileURL(for: id, info: info) }
        if isEPUB(id) { return epubURL(for: id) }
        let pdf = pdfURL(for: id)
        return FileManager.default.fileExists(atPath: pdf.path) ? pdf : nil
    }

    func jsonURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("book.json")
    }

    /// Pictures cropped from pages: <root>/<book id>/figures/<figure id>.jpg
    func figuresFolder(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("figures", isDirectory: true)
    }

    func figureURL(bookID: UUID, figureID: String) -> URL {
        figuresFolder(for: bookID).appendingPathComponent("\(figureID).jpg")
    }

    func saveFigure(_ jpeg: Data, bookID: UUID) throws -> String {
        try FileManager.default.createDirectory(at: figuresFolder(for: bookID), withIntermediateDirectories: true)
        let id = UUID().uuidString
        try jpeg.write(to: figureURL(bookID: bookID, figureID: id), options: [.atomic])
        return id
    }

    func deleteFigures(bookID: UUID) {
        try? FileManager.default.removeItem(at: figuresFolder(for: bookID))
    }

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func save(_ book: Book) throws {
        try FileManager.default.createDirectory(at: folder(for: book.id), withIntermediateDirectories: true)
        let data = try encoder.encode(book)
        try data.write(to: jsonURL(for: book.id), options: [.atomic])
    }

    // MARK: Shelves

    var shelvesURL: URL { root.appendingPathComponent("shelves.json") }

    /// Moves a damaged file aside under a dated name, so nothing is ever deleted or overwritten.
    func setAside(_ url: URL) {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let base = url.deletingPathExtension().lastPathComponent
        let aside = root.appendingPathComponent("\(base).damaged-\(stamp)-\(UUID().uuidString.prefix(6)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
    }

    /// Loads shelves. A damaged file is set aside under a dated name (never deleted) and shelves start empty.
    func loadShelves() -> [Shelf] {
        guard let data = try? Data(contentsOf: shelvesURL) else { return [] }
        if let shelves = try? decoder.decode([Shelf].self, from: data) { return shelves }
        setAside(shelvesURL)
        return []
    }

    // MARK: Kinds (book or document)

    var kindsURL: URL { root.appendingPathComponent("kinds.json") }

    /// Loads kind overrides. A damaged file is set aside under a dated name (never deleted).
    func loadKinds() -> [UUID: LibraryKind] {
        guard let data = try? Data(contentsOf: kindsURL) else { return [:] }
        guard let raw = try? decoder.decode([String: LibraryKind].self, from: data) else {
            setAside(kindsURL)
            return [:]
        }
        var result: [UUID: LibraryKind] = [:]
        for (key, kind) in raw { if let id = UUID(uuidString: key) { result[id] = kind } }
        return result
    }

    func saveKinds(_ kinds: [UUID: LibraryKind]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: kinds.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: kindsURL, options: [.atomic])
    }

    // MARK: Converting again (with pictures)

    /// Books being converted again, and the next page to redo. Old text stays until each page's new text is saved.
    var reconvertURL: URL { root.appendingPathComponent("reconvert.json") }

    func loadReconvert() -> [UUID: Int] {
        guard let data = try? Data(contentsOf: reconvertURL) else { return [:] }
        guard let raw = try? decoder.decode([String: Int].self, from: data) else {
            setAside(reconvertURL)
            return [:]
        }
        var result: [UUID: Int] = [:]
        for (key, page) in raw { if let id = UUID(uuidString: key) { result[id] = page } }
        return result
    }

    func saveReconvert(_ progress: [UUID: Int]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: progress.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: reconvertURL, options: [.atomic])
    }

    func deleteFigure(bookID: UUID, figureID: String) {
        try? FileManager.default.removeItem(at: figureURL(bookID: bookID, figureID: figureID))
    }

    // MARK: Last opened

    // MARK: Conversations

    func chatURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("chat.json")
    }

    /// Loads a book's conversation. A damaged file is set aside (never deleted) and the chat starts empty.
    func loadChat(for id: UUID) -> BookChat {
        let url = chatURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return BookChat() }
        if let chat = try? decoder.decode(BookChat.self, from: data) { return chat }
        let aside = folder(for: id).appendingPathComponent("chat.damaged-\(UUID().uuidString.prefix(8)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return BookChat()
    }

    func saveChat(_ chat: BookChat, for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        try encoder.encode(chat).write(to: chatURL(for: id), options: [.atomic])
    }

    func previewURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("preview.json")
    }

    /// Loads a book's shadow study, or nil if it has never been offered. A damaged file is set aside.
    func loadShadowStudy(for id: UUID) -> ShadowStudy? {
        let url = previewURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let study = try? decoder.decode(ShadowStudy.self, from: data) { return study }
        let aside = folder(for: id).appendingPathComponent("preview.damaged-\(UUID().uuidString.prefix(8)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    func saveShadowStudy(_ study: ShadowStudy, for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        try encoder.encode(study).write(to: previewURL(for: id), options: [.atomic])
    }

    // MARK: Listen log

    func logURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("log.json") }

    /// A book's listen log. A damaged file is set aside (never deleted) and the log starts empty.
    func loadLog(for id: UUID) -> [ListenEvent] {
        let url = logURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let log = try? decoder.decode([ListenEvent].self, from: data) { return log }
        let aside = folder(for: id).appendingPathComponent("log.damaged-\(UUID().uuidString.prefix(8)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return []
    }

    func saveLog(_ log: [ListenEvent], for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        try encoder.encode(log).write(to: logURL(for: id), options: [.atomic])
    }

    // MARK: Chapters

    func chaptersURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("chapters.json") }

    /// A scanned book's chapters, or nil if none have been looked for. A damaged file is set aside (never deleted).
    func loadChapters(for id: UUID) -> ChapterMap? {
        let url = chaptersURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let map = try? decoder.decode(ChapterMap.self, from: data) { return map }
        let aside = folder(for: id).appendingPathComponent("chapters.damaged-\(UUID().uuidString.prefix(8)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    func saveChapters(_ map: ChapterMap, for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        try encoder.encode(map).write(to: chaptersURL(for: id), options: [.atomic])
    }

    // MARK: Notes, recap and reading activity

    func notesURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("notes.json") }
    func recapURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("recap.json") }
    func moodURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("mood.json") }
    func sittingsURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("sittings.json") }
    func onPhoneURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("onphone.json") }
    func narrationURL(for id: UUID, chapter: Int) -> URL {
        folder(for: id).appendingPathComponent("narration").appendingPathComponent("\(chapter).json")
    }

    /// One chapter of the narrator matched to the printed page. A damaged file is set aside (never deleted).
    func loadNarration(for id: UUID, chapter: Int) -> NarrationMap? {
        let url = narrationURL(for: id, chapter: chapter)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let map = try? decoder.decode(NarrationMap.self, from: data) { return map }
        try? FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("damaged-\(UUID().uuidString.prefix(8)).json"))
        return nil
    }

    func saveNarration(_ map: NarrationMap, for id: UUID, chapter: Int) throws {
        guard FileManager.default.fileExists(atPath: folder(for: id).path) else { return }
        let url = narrationURL(for: id, chapter: chapter)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(map).write(to: url, options: [.atomic])
    }

    /// Pages read on the iPhone. A damaged file is set aside (never deleted).
    func loadOnPhone(for id: UUID) -> OnPhonePages {
        let url = onPhoneURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return OnPhonePages() }
        if let pages = try? decoder.decode(OnPhonePages.self, from: data) { return pages }
        try? FileManager.default.moveItem(at: url, to: folder(for: id).appendingPathComponent("onphone.damaged-\(UUID().uuidString.prefix(8)).json"))
        return OnPhonePages()
    }

    func saveOnPhone(_ pages: OnPhonePages, for id: UUID) throws {
        guard FileManager.default.fileExists(atPath: folder(for: id).path) else { return }
        try encoder.encode(pages).write(to: onPhoneURL(for: id), options: [.atomic])
    }
    /// Anchor: one small file per page, `anchors/<page>.json`.
    func anchorsURL(for id: UUID, page: Int) -> URL {
        folder(for: id).appendingPathComponent("anchors").appendingPathComponent("\(page).json")
    }

    /// A page's word boxes, or nil. A damaged file is set aside (never deleted) and the page is worked out again.
    func loadAnchors(for id: UUID, page: Int) -> PageAnchors? {
        let url = anchorsURL(for: id, page: page)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let anchors = try? decoder.decode(PageAnchors.self, from: data) { return anchors }
        try? FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("damaged-\(UUID().uuidString.prefix(8)).json"))
        return nil
    }

    /// Writes only into a book folder that exists: a book deleted meanwhile isn't brought back.
    func saveAnchors(_ anchors: PageAnchors, for id: UUID, page: Int) throws {
        guard FileManager.default.fileExists(atPath: folder(for: id).path) else { return }
        let url = anchorsURL(for: id, page: page)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(anchors).write(to: url, options: [.atomic])
    }

    /// New text for a page: its boxes no longer line up. Set aside, not deleted.
    func retireAnchors(for id: UUID, page: Int) {
        let url = anchorsURL(for: id, page: page)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("old-\(UUID().uuidString.prefix(8)).json"))
    }
    func boundURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("bound.json") }

    /// Strata's sittings. A damaged file is set aside (never deleted) and the list starts empty.
    func loadSittings(for id: UUID) -> [Sitting] {
        let url = sittingsURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let list = try? decoder.decode([Sitting].self, from: data) { return list }
        try? FileManager.default.moveItem(at: url, to: folder(for: id).appendingPathComponent("sittings.damaged-\(UUID().uuidString.prefix(8)).json"))
        return []
    }

    func saveSittings(_ list: [Sitting], for id: UUID) throws {
        guard FileManager.default.fileExists(atPath: folder(for: id).path) else { return }
        try encoder.encode(list).write(to: sittingsURL(for: id), options: [.atomic])
    }

    /// Bound: the reader's line for next time, and whether the share card hides dates.
    func loadBound(for id: UUID) -> BoundNote? {
        let url = boundURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let note = try? decoder.decode(BoundNote.self, from: data) { return note }
        try? FileManager.default.moveItem(at: url, to: folder(for: id).appendingPathComponent("bound.damaged-\(UUID().uuidString.prefix(8)).json"))
        return nil
    }

    func saveBound(_ note: BoundNote, for id: UUID) throws {
        guard FileManager.default.fileExists(atPath: folder(for: id).path) else { return }
        try encoder.encode(note).write(to: boundURL(for: id), options: [.atomic])
    }

    /// Atmosphere's mood scores, or nil. A damaged file is set aside (never deleted) and worked out again.
    func loadMood(for id: UUID) -> BookMood? {
        let url = moodURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let mood = try? decoder.decode(BookMood.self, from: data) { return mood }
        let aside = folder(for: id).appendingPathComponent("mood.damaged-\(UUID().uuidString.prefix(8)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    /// Writes only into a book folder that exists: a book deleted meanwhile isn't brought back.
    func saveMood(_ mood: BookMood, for id: UUID) throws {
        guard FileManager.default.fileExists(atPath: folder(for: id).path) else { return }
        try encoder.encode(mood).write(to: moodURL(for: id), options: [.atomic])
    }
    var activityURL: URL { root.appendingPathComponent("activity.json") }

    /// A book's highlights and saved moments. A damaged file is set aside (never deleted) and the list starts empty.
    func loadNotes(for id: UUID) -> [ReadingNote] {
        let url = notesURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let notes = try? decoder.decode([ReadingNote].self, from: data) { return notes }
        let aside = folder(for: id).appendingPathComponent("notes.damaged-\(UUID().uuidString.prefix(8)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return []
    }

    func saveNotes(_ notes: [ReadingNote], for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        try encoder.encode(notes).write(to: notesURL(for: id), options: [.atomic])
    }

    /// The saved "story so far", or nil. A damaged file is set aside (never deleted).
    func loadStorySoFar(for id: UUID) -> StorySoFar? {
        let url = recapURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let recap = try? decoder.decode(StorySoFar.self, from: data) { return recap }
        let aside = folder(for: id).appendingPathComponent("recap.damaged-\(UUID().uuidString.prefix(8)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    func saveStorySoFar(_ recap: StorySoFar, for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        try encoder.encode(recap).write(to: recapURL(for: id), options: [.atomic])
    }

    /// Listening and reading time. A damaged file is set aside under a dated name (never deleted).
    func loadActivity() -> ReadingActivity {
        guard let data = try? Data(contentsOf: activityURL) else { return ReadingActivity() }
        if let activity = try? decoder.decode(ReadingActivity.self, from: data) { return activity }
        setAside(activityURL)
        return ReadingActivity()
    }

    func saveActivity(_ activity: ReadingActivity) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(activity).write(to: activityURL, options: [.atomic])
    }

    // MARK: Want-to-read counts

    var wantsURL: URL { root.appendingPathComponent("wants.json") }

    func loadWants() -> [UUID: Int] {
        guard let data = try? Data(contentsOf: wantsURL) else { return [:] }
        guard let raw = try? decoder.decode([String: Int].self, from: data) else {
            setAside(wantsURL)
            return [:]
        }
        var result: [UUID: Int] = [:]
        for (key, count) in raw { if let id = UUID(uuidString: key), count > 0 { result[id] = count } }
        return result
    }

    func saveWants(_ wants: [UUID: Int]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: wants.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: wantsURL, options: [.atomic])
    }

    // MARK: Want-to-read order

    /// The want-to-read list in the reader's order, first is wanted most. Replaces the old counts in wants.json,
    /// which is read once to seed the order and then left as it is.
    var wantOrderURL: URL { root.appendingPathComponent("want-order.json") }

    /// Nil when there's no order file yet (seed it from the old counts). A damaged file is set aside, never deleted.
    func loadWantOrder() -> [UUID]? {
        guard let data = try? Data(contentsOf: wantOrderURL) else { return nil }
        guard let raw = try? decoder.decode([String].self, from: data) else {
            setAside(wantOrderURL)
            return nil
        }
        var seen = Set<UUID>()
        return raw.compactMap(UUID.init(uuidString:)).filter { seen.insert($0).inserted }
    }

    var authorsURL: URL { root.appendingPathComponent("authors.json") }

    /// Who wrote each book ("" for looked and found none). A damaged file is set aside, never deleted.
    func loadAuthors() -> [UUID: String] {
        guard let data = try? Data(contentsOf: authorsURL) else { return [:] }
        guard let raw = try? decoder.decode([String: String].self, from: data) else {
            setAside(authorsURL)
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
    }

    func saveAuthors(_ authors: [UUID: String]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: authors.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: authorsURL, options: [.atomic])
    }

    func saveWantOrder(_ order: [UUID]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(order.map(\.uuidString)).write(to: wantOrderURL, options: [.atomic])
    }

    var declinedSuggestionsURL: URL { root.appendingPathComponent("shelf-suggestions-declined.json") }

    func loadDeclinedSuggestions() -> Set<UUID> {
        guard let data = try? Data(contentsOf: declinedSuggestionsURL) else { return [] }
        guard let raw = try? decoder.decode([String].self, from: data) else {
            setAside(declinedSuggestionsURL)
            return []
        }
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }

    func saveDeclinedSuggestions(_ ids: Set<UUID>) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(ids.map(\.uuidString).sorted()).write(to: declinedSuggestionsURL, options: [.atomic])
    }

    /// Books the reader took off Now reading ("Not now"); opening one puts it back. From 0.46.0.
    var notNowURL: URL { root.appendingPathComponent("not-now.json") }

    func loadNotNow() -> Set<UUID> {
        guard let data = try? Data(contentsOf: notNowURL) else { return [] }
        guard let raw = try? decoder.decode([String].self, from: data) else {
            setAside(notNowURL)
            return []
        }
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }

    func saveNotNow(_ ids: Set<UUID>) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(ids.map(\.uuidString).sorted()).write(to: notNowURL, options: [.atomic])
    }

    /// Audiobooks the reader made with a Google voice (from 0.47.0), so covers can tell them from a narrator's.
    var madeAudioURL: URL { root.appendingPathComponent("made-audio.json") }

    func loadMadeAudio() -> Set<UUID> {
        guard let data = try? Data(contentsOf: madeAudioURL) else { return [] }
        guard let raw = try? decoder.decode([String].self, from: data) else {
            setAside(madeAudioURL)
            return []
        }
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }

    func saveMadeAudio(_ ids: Set<UUID>) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(ids.map(\.uuidString).sorted()).write(to: madeAudioURL, options: [.atomic])
    }

    // MARK: Audio sources (0.56.0)

    /// Where each free recording can be downloaded again, so its audio can be removed to save space.
    var audioSourcesURL: URL { root.appendingPathComponent("audio-sources.json") }

    /// A damaged file is set aside (never deleted) and reads as none: every audiobook is then "Only copy".
    func loadAudioSources() -> [UUID: AudioSource] {
        guard let data = try? Data(contentsOf: audioSourcesURL) else { return [:] }
        guard let raw = try? decoder.decode([String: AudioSource].self, from: data) else {
            setAside(audioSourcesURL)
            return [:]
        }
        return Dictionary(raw.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } }, uniquingKeysWith: { a, _ in a })
    }

    func saveAudioSources(_ sources: [UUID: AudioSource]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: sources.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: audioSourcesURL, options: [.atomic])
    }

    /// Books added from backup folders (0.58.0): the book's key (its ASIN, or its file name) to the book it became,
    /// so a run on the same folder skips them. A damaged file is set aside and reads as none.
    var splitImportsURL: URL { root.appendingPathComponent("split-imports.json") }

    func loadSplitImports() -> [String: UUID] {
        guard let data = try? Data(contentsOf: splitImportsURL) else { return [:] }
        guard let map = try? decoder.decode([String: UUID].self, from: data) else {
            setAside(splitImportsURL)
            return [:]
        }
        return map
    }

    func saveSplitImports(_ map: [String: UUID]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(map).write(to: splitImportsURL, options: [.atomic])
    }

    /// Audiobooks added from the reader's folder without downloading (0.61.9): book id to where its file or pieces
    /// are in the folder. A damaged file is set aside and reads as none.
    var folderBooksURL: URL { root.appendingPathComponent("folder-books.json") }

    func loadFolderBooks() -> [UUID: FolderBook] {
        guard let data = try? Data(contentsOf: folderBooksURL) else { return [:] }
        guard let raw = try? decoder.decode([String: FolderBook].self, from: data) else {
            setAside(folderBooksURL)
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
    }

    func saveFolderBooks(_ books: [UUID: FolderBook]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: books.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: folderBooksURL, options: [.atomic])
    }

    /// The reader's folder for audiobooks not on a free site, and what's kept there (0.57.0).
    var audioFolderURL: URL { root.appendingPathComponent("audio-folder.json") }

    /// A damaged file is set aside (never deleted) and reads as no folder and no copies.
    func loadAudioFolder() -> AudioFolderStore {
        guard let data = try? Data(contentsOf: audioFolderURL) else { return AudioFolderStore() }
        guard let store = try? decoder.decode(AudioFolderStore.self, from: data) else {
            setAside(audioFolderURL)
            return AudioFolderStore()
        }
        return store
    }

    func saveAudioFolder(_ folder: AudioFolderStore) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(folder).write(to: audioFolderURL, options: [.atomic])
    }

    /// A book's own sound files: source.<ext> and part-NNN.<ext>, nothing else in its folder.
    static func isOwnAudioFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        guard AudiobookReader.extensions.contains(ext) else { return false }
        let stem = (name as NSString).deletingPathExtension
        if stem == "source" { return true }
        guard stem.hasPrefix("part-") else { return false }
        let number = stem.dropFirst("part-".count)
        return !number.isEmpty && number.allSatisfy(\.isNumber)
    }

    func audioFiles(for id: UUID) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(for: id).path)) ?? []
        return names.filter(Self.isOwnAudioFile).sorted().map { folder(for: id).appendingPathComponent($0) }
    }

    /// Bytes the book's sound files take.
    func audioBytes(for id: UUID) -> Int64 {
        audioFiles(for: id).reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Moves a book's narration maps aside under a dated name (never deleted), when its audio's timing changed.
    func setAsideNarration(for id: UUID) {
        let narration = folder(for: id).appendingPathComponent("narration", isDirectory: true)
        guard FileManager.default.fileExists(atPath: narration.path) else { return }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? FileManager.default.moveItem(at: narration, to: folder(for: id).appendingPathComponent("narration.set-aside-\(stamp)"))
    }

    /// Deletes only the book's sound files. book.json, audio.json, the cover, notes and narration stay.
    func removeAudioFiles(for id: UUID) throws {
        for url in audioFiles(for: id) { try FileManager.default.removeItem(at: url) }
    }

    /// Linked books whose differing editions the reader marked as fine (from 0.49.0).
    var editionOKURL: URL { root.appendingPathComponent("edition-ok.json") }

    func loadEditionOK() -> Set<UUID> {
        guard let data = try? Data(contentsOf: editionOKURL) else { return [] }
        guard let raw = try? decoder.decode([String].self, from: data) else {
            setAside(editionOKURL)
            return []
        }
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }

    func saveEditionOK(_ ids: Set<UUID>) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(ids.map(\.uuidString).sorted()).write(to: editionOKURL, options: [.atomic])
    }

    var recentsURL: URL { root.appendingPathComponent("recents.json") }

    func loadRecents() -> [UUID: Date] {
        guard let data = try? Data(contentsOf: recentsURL) else { return [:] }
        guard let raw = try? decoder.decode([String: Date].self, from: data) else {
            setAside(recentsURL)
            return [:]
        }
        var result: [UUID: Date] = [:]
        for (key, date) in raw { if let id = UUID(uuidString: key) { result[id] = date } }
        return result
    }

    func saveRecents(_ recents: [UUID: Date]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: recents.map { ($0.key.uuidString, $0.value) })
        try encoder.encode(raw).write(to: recentsURL, options: [.atomic])
    }

    func saveShelves(_ shelves: [Shelf]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(shelves).write(to: shelvesURL, options: [.atomic])
    }

    /// Loads every readable book. A damaged book.json is skipped, never deleted.
    func loadAll() -> [Book] {
        guard let folders = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        return folders.compactMap { folder in
            let url = folder.appendingPathComponent("book.json")
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(Book.self, from: data)
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    /// Copies the PDF into the book's folder.
    func storeEPUB(_ data: Data, cover: Data?, for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        try data.write(to: epubURL(for: id), options: [.atomic])
        if let cover { try? cover.write(to: coverURL(for: id), options: [.atomic]) }
    }

    func storePDF(from source: URL, for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        let dest = pdfURL(for: id)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: source, to: dest)
    }

    func delete(id: UUID) throws {
        let folder = folder(for: id)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }
}
