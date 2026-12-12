import Foundation

/// Backs the library up to a folder the reader picks (such as one in iCloud Drive), and restores it.
/// A backup is a plain copy of the Books folder inside "Tolstoy Backup", updated in place: only files that changed are
/// copied again. Nothing goes anywhere but the folder chosen. The Claude key is never included.
enum Backup {
    static let folderName = "Tolstoy Backup"
    static let markerName = "tolstoy-backup.json"

    struct Marker: Codable, Equatable {
        var date: Date
        var books: Int
        var appVersion: String
    }

    struct Report: Equatable {
        var copied: Int
        var removed: Int
        var books: Int
    }

    enum BackupError: LocalizedError {
        case notABackup, noAccess, emptyLibrary, unreadableLibrary, incomplete(found: Int, expected: Int)
        var errorDescription: String? {
            switch self {
            case .notABackup: return "That folder isn't a Tolstoy backup. Choose the folder named \"Tolstoy Backup\"."
            case .noAccess: return "Tolstoy can't open that folder any more. Choose it again in Settings."
            case .emptyLibrary: return "Your library is empty, so there's nothing to back up. An existing backup is left as it is."
            case .unreadableLibrary: return "Tolstoy couldn't read your library's files, so the backup was left as it is."
            case .incomplete(let found, let expected):
                return "The backup has \(found) of its \(expected) items on this iPhone. If it's in iCloud Drive, open the folder in Files to download it, then try again."
            }
        }
    }

    // MARK: Backing up

    /// Copies `root` into `<destination>/Tolstoy Backup`, mirroring it: new and changed files are copied,
    /// and files no longer in the library are removed from the backup folder (only inside Tolstoy Backup).
    static func backUp(root: URL, into destination: URL, appVersion: String, now: Date = Date()) throws -> Report {
        let fm = FileManager.default
        // Never mirror an empty or unreadable library over a backup: that would delete the backup.
        let books = bookCount(in: root)
        guard books > 0 else { throw BackupError.emptyLibrary }
        let source = files(under: root)
        guard !source.isEmpty else { throw BackupError.unreadableLibrary }
        // Picking the "Tolstoy Backup" folder itself backs up into it, not into a second one inside it.
        let target = destination.lastPathComponent == folderName ? destination : destination.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let existing = files(under: target)
        var copied = 0, removed = 0
        for (path, info) in source {
            let to = target.appendingPathComponent(path)
            if let old = existing[path], old.size == info.size, old.modified >= info.modified { continue }
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Copy beside it first, so a failed copy (a full iCloud Drive) never loses the file already backed up.
            let temp = to.deletingLastPathComponent().appendingPathComponent(".\(to.lastPathComponent).copying")
            if fm.fileExists(atPath: temp.path) { try fm.removeItem(at: temp) }
            try fm.copyItem(at: root.appendingPathComponent(path), to: temp)
            if fm.fileExists(atPath: to.path) {
                _ = try fm.replaceItemAt(to, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: to)
            }
            copied += 1
        }
        for path in existing.keys where source[path] == nil && path != markerName {
            try? fm.removeItem(at: target.appendingPathComponent(path))
            removed += 1
        }
        let marker = Marker(date: now, books: books, appVersion: appVersion)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(marker).write(to: target.appendingPathComponent(markerName), options: [.atomic])
        return Report(copied: copied, removed: removed, books: books)
    }

    // MARK: Restoring

    /// Reads a backup folder's marker. The reader may pick "Tolstoy Backup" itself or the folder that holds it.
    static func marker(in folder: URL) -> (folder: URL, marker: Marker)? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for candidate in [folder, folder.appendingPathComponent(folderName, isDirectory: true)] {
            if let data = try? Data(contentsOf: candidate.appendingPathComponent(markerName)),
               let marker = try? decoder.decode(Marker.self, from: data) {
                return (candidate, marker)
            }
        }
        return nil
    }

    /// Replaces the library with a backup. The current library is set aside as "Books before restore <date>",
    /// never deleted, so a wrong restore can be undone.
    @discardableResult
    static func restore(from backupFolder: URL, root: URL, now: Date = Date()) throws -> URL {
        guard let (folder, marker) = marker(in: backupFolder) else { throw BackupError.notABackup }
        let fm = FileManager.default
        let parent = root.deletingLastPathComponent()
        let staging = parent.appendingPathComponent("Books restoring", isDirectory: true)
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        do {
            try fm.copyItem(at: folder, to: staging)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        try? fm.removeItem(at: staging.appendingPathComponent(markerName))
        // A backup not fully downloaded from iCloud Drive would restore fewer books: stop before changing anything.
        let found = bookCount(in: staging)
        guard found >= marker.books else {
            try? fm.removeItem(at: staging)
            throw BackupError.incomplete(found: found, expected: marker.books)
        }
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
        let aside = parent.appendingPathComponent("Books before restore \(stamp)", isDirectory: true)
        if fm.fileExists(atPath: root.path) { try fm.moveItem(at: root, to: aside) }
        do {
            try fm.moveItem(at: staging, to: root)
        } catch {
            // Put the library back as it was.
            if fm.fileExists(atPath: aside.path) { try? fm.moveItem(at: aside, to: root) }
            throw error
        }
        return aside
    }

    // MARK: Helpers

    struct FileInfo: Equatable {
        var size: Int
        var modified: Date
    }

    /// Every file under a folder, by path relative to it.
    static func files(under folder: URL) -> [String: FileInfo] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { return [:] }
        // Relative paths come from path components, so /var and /private/var spellings of the same folder agree.
        let base = folder.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        var result: [String: FileInfo] = [:]
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let parts = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            guard parts.count > base.count, Array(parts.prefix(base.count)) == base else { continue }
            let path = parts.dropFirst(base.count).joined(separator: "/")
            if path.hasSuffix(".copying") { continue }
            result[path] = FileInfo(size: values.fileSize ?? 0, modified: values.contentModificationDate ?? .distantPast)
        }
        return result
    }

    /// Whether a folder (or the "Tolstoy Backup" inside it) already holds backed-up books, even without a marker
    /// (one not downloaded yet, or a first backup that was interrupted).
    static func holdsBooks(_ folder: URL) -> Bool {
        let target = folder.lastPathComponent == folderName ? folder : folder.appendingPathComponent(folderName, isDirectory: true)
        // Any file at all in "Tolstoy Backup" counts, so an interrupted first backup is never mirrored over.
        return bookCount(in: target) > 0 || !files(under: target).isEmpty
    }

    static func bookCount(in root: URL) -> Int {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("book.json").path) }.count
    }

    /// Weekly backups run when Tolstoy opens and the last one is at least this old.
    static let weekly: TimeInterval = 7 * 24 * 3600

    static func isDue(last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= weekly
    }
}

/// Remembers the backup folder across launches (a security-scoped bookmark) and runs backups off the main thread.
@MainActor
@Observable
final class BackupRunner {
    private let defaults: UserDefaults
    private(set) var isWorking = false
    private(set) var lastBackup: Date?
    private(set) var lastError: String?
    private(set) var folderName: String?

    var weekly: Bool {
        didSet { defaults.set(weekly, forKey: Keys.weekly) }
    }

    var hasFolder: Bool { defaults.data(forKey: Keys.bookmark) != nil }

    private enum Keys {
        static let bookmark = "backupFolderBookmark"
        static let last = "lastBackupDate"
        static let weekly = "weeklyBackup"
        static let name = "backupFolderName"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        weekly = defaults.object(forKey: Keys.weekly) as? Bool ?? true
        lastBackup = defaults.object(forKey: Keys.last) as? Date
        folderName = defaults.string(forKey: Keys.name)
    }

    /// What's already in a folder the reader picked.
    enum Existing: Equatable {
        case none
        case backup(Backup.Marker?)
    }

    /// A folder the reader picked for backups. If it already holds a backup (with or without its marker), nothing is
    /// remembered and nothing is written: the reader chooses to restore from it or replace it, and only then is it
    /// adopted. Otherwise it's remembered and backed up into at once.
    @discardableResult
    func choose(folder: URL, library: Library) -> Existing {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        if let found = Backup.marker(in: folder) { return .backup(found.marker) }
        if Backup.holdsBooks(folder) { return .backup(nil) }
        if adopt(folder: folder) { backUpNow(library: library) }
        return .none
    }

    /// Remembers a folder as the place backups go: after "Replace it with this library", or after restoring from it.
    @discardableResult
    func adopt(folder: URL) -> Bool {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        guard let data = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            lastError = "Tolstoy couldn't keep access to that folder. Choose it again, or pick another."
            return false
        }
        defaults.set(data, forKey: Keys.bookmark)
        defaults.set(folder.lastPathComponent, forKey: Keys.name)
        folderName = folder.lastPathComponent
        return true
    }

    func backUpIfDue(library: Library) {
        guard weekly, hasFolder, !isWorking, !library.books.isEmpty, Backup.isDue(last: lastBackup) else { return }
        backUpNow(library: library)
    }

    func backUpNow(library: Library) {
        guard !isWorking else { return }
        guard let folder = resolvedFolder() else {
            lastError = hasFolder ? Backup.BackupError.noAccess.localizedDescription : nil
            return
        }
        isWorking = true
        lastError = nil
        let root = library.store.root
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        Task {
            let result = await Task.detached(priority: .utility) { () -> Result<Backup.Report, Error> in
                let scoped = folder.startAccessingSecurityScopedResource()
                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                return Result { try Backup.backUp(root: root, into: folder, appVersion: version) }
            }.value
            isWorking = false
            switch result {
            case .success:
                let now = Date()
                lastBackup = now
                defaults.set(now, forKey: Keys.last)
            case .failure(let error):
                lastError = "The backup didn't finish: \(error.localizedDescription)"
            }
        }
    }

    /// Restores from a folder the reader picked. Listening and converting must be stopped first.
    private(set) var isRestoring = false

    func restore(from folder: URL, library: Library) async -> String? {
        guard !isWorking else { return "A backup is running. Try again when it finishes." }
        library.flushPositions()
        isWorking = true
        isRestoring = true
        defer {
            isWorking = false
            isRestoring = false
        }
        let root = library.store.root
        let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            return Result { try Backup.restore(from: folder, root: root) }
        }.value
        switch result {
        case .success:
            library.reloadFromDisk()
            return nil
        case .failure(let error):
            return error.localizedDescription
        }
    }

    private func resolvedFolder() -> URL? {
        guard let data = defaults.data(forKey: Keys.bookmark) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(fresh, forKey: Keys.bookmark)
        }
        return url
    }
}
