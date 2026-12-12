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
        case notABackup, noAccess
        var errorDescription: String? {
            switch self {
            case .notABackup: return "That folder isn't a Tolstoy backup. Choose the folder named \"Tolstoy Backup\"."
            case .noAccess: return "Tolstoy can't open that folder any more. Choose it again in Settings."
            }
        }
    }

    // MARK: Backing up

    /// Copies `root` into `<destination>/Tolstoy Backup`, mirroring it: new and changed files are copied,
    /// and files no longer in the library are removed from the backup folder (only inside Tolstoy Backup).
    static func backUp(root: URL, into destination: URL, appVersion: String, now: Date = Date()) throws -> Report {
        let fm = FileManager.default
        let target = destination.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let source = files(under: root)
        let existing = files(under: target)
        var copied = 0, removed = 0
        for (path, info) in source {
            let to = target.appendingPathComponent(path)
            if let old = existing[path], old.size == info.size, old.modified >= info.modified { continue }
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
            try fm.copyItem(at: root.appendingPathComponent(path), to: to)
            copied += 1
        }
        for path in existing.keys where source[path] == nil && path != markerName {
            try? fm.removeItem(at: target.appendingPathComponent(path))
            removed += 1
        }
        let books = bookCount(in: root)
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
        guard let (folder, _) = marker(in: backupFolder) else { throw BackupError.notABackup }
        let fm = FileManager.default
        let parent = root.deletingLastPathComponent()
        let staging = parent.appendingPathComponent("Books restoring", isDirectory: true)
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        try fm.copyItem(at: folder, to: staging)
        try? fm.removeItem(at: staging.appendingPathComponent(markerName))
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
        let base = folder.standardizedFileURL.path
        var result: [String: FileInfo] = [:]
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            var path = url.standardizedFileURL.path
            guard path.hasPrefix(base) else { continue }
            path.removeFirst(base.count)
            while path.hasPrefix("/") { path.removeFirst() }
            result[path] = FileInfo(size: values.fileSize ?? 0, modified: values.contentModificationDate ?? .distantPast)
        }
        return result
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

    /// Remembers a folder the reader picked, then backs up into it.
    func choose(folder: URL, library: Library) {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        if let data = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(data, forKey: Keys.bookmark)
            defaults.set(folder.lastPathComponent, forKey: Keys.name)
            folderName = folder.lastPathComponent
        }
        backUpNow(library: library)
    }

    func backUpIfDue(library: Library) {
        guard weekly, hasFolder, !isWorking, Backup.isDue(last: lastBackup) else { return }
        backUpNow(library: library)
    }

    func backUpNow(library: Library) {
        guard !isWorking, let folder = resolvedFolder() else {
            if !hasFolder { lastError = nil } else { lastError = Backup.BackupError.noAccess.localizedDescription }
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
    func restore(from folder: URL, library: Library) async -> String? {
        isWorking = true
        defer { isWorking = false }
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
