import Foundation

// Your folder (0.57.0): audiobooks that aren't on a free site can be kept in a folder the reader chooses in Files,
// such as one in Google Drive, and copied back when they're wanted. Tolstoy reaches the folder only through Files
// (a security-scoped bookmark and NSFileCoordinator), never a cloud service's API: whatever provider holds the
// folder does its own syncing. Nothing on the phone is removed until the copy in the folder has been read back and
// its SHA-256 matches the original, file by file. Stored in Books/audio-folder.json.

/// One sound file of a book kept in the folder.
struct FolderFile: Codable, Hashable {
    /// Where it is, relative to the chosen folder ("Tolstoy - Walden - 1a2b3c4d/part-001.mp3").
    var path: String
    /// Its name in the book's own folder on the phone ("part-001.mp3"), so audio.json needs no change.
    var local: String
    /// SHA-256 of its contents, checked when it's put there and when it's copied back.
    var sha: String
    /// Its size, checked against the folder's listing before the phone's copy is removed.
    var size: Int64? = nil
}

struct FolderCopy: Codable, Hashable {
    var files: [FolderFile]
    var date: Date
}

struct AudioFolderStore: Codable, Equatable {
    var bookmark: Data?
    var name: String?
    /// Book id (uuidString) to its copy in the folder.
    var copies: [String: FolderCopy] = [:]
}

enum FolderIO {
    enum Failure: LocalizedError {
        case noFolder, noAccess, mismatch(String), missing(String), uploading(String)

        var errorDescription: String? {
            switch self {
            case .noFolder: return "Choose your folder in Settings → Storage first."
            case .noAccess: return "Tolstoy can't open your folder. Choose it again in Settings → Storage."
            case .mismatch(let name): return "The copy of \(name) in your folder doesn't match. Nothing was removed."
            case .missing(let name): return "\(name) isn't in your folder any more. Nothing was changed."
            case .uploading(let name): return "\(name) is still uploading from your folder's app. Try again once it shows there."
            }
        }
    }

    /// A folder name made from a title: letters, digits, spaces and . _ - only, with the book's short id.
    static func subfolderName(title: String, id: UUID) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._-"))
        let cleaned = String(title.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " })
            .split(separator: " ").joined(separator: " ")
        let short = String(id.uuidString.prefix(8)).lowercased()
        return "Tolstoy - \(cleaned.prefix(60)) - \(short)"
    }

    /// Copies a file with Files' coordination, so a cloud folder fetches or stores it properly.
    static func coordinatedCopy(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], writingItemAt: destination,
                                       options: .forReplacing, error: &coordinationError) { readURL, writeURL in
            do {
                if FileManager.default.fileExists(atPath: writeURL.path) { try FileManager.default.removeItem(at: writeURL) }
                try FileManager.default.copyItem(at: readURL, to: writeURL)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError { throw error }
    }

    static func coordinatedCreateFolder(_ url: URL) throws {
        var coordinationError: NSError?
        var createError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { writeURL in
            do { try FileManager.default.createDirectory(at: writeURL, withIntermediateDirectories: true) } catch { createError = error }
        }
        if let error = coordinationError ?? createError { throw error }
    }

    /// SHA-256 of a file in the folder, read with coordination (a cloud folder downloads it first).
    static func coordinatedHash(_ url: URL) -> String? {
        var result: String?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = FileFingerprint.of(readURL)
        }
        return result
    }

    /// Sound files anywhere under the folder, with their sizes (read from the listing, without downloading).
    static func audioFiles(under folder: URL) -> [(url: URL, path: String, size: Int64)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { return [] }
        let base = folder.resolvingSymlinksInPath().standardizedFileURL.path
        var found: [(URL, String, Int64)] = []
        for case let url as URL in walker {
            guard AudiobookReader.extensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let full = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard full.hasPrefix(base + "/") else { continue }
            found.append((url, String(full.dropFirst(base.count + 1)), Int64(values.fileSize ?? 0)))
        }
        return found.map { (url: $0.0, path: $0.1, size: $0.2) }
    }

    /// Which folder files are the book's files: each local file paired with a folder file of the same size and
    /// SHA-256 (sizes first, so only likely files are downloaded and read). Nil unless every file is found.
    static func match(local: [(name: String, size: Int64, sha: () -> String?)],
                      folder: [(path: String, size: Int64, sha: () -> String?)]) -> [FolderFile]? {
        guard !local.isEmpty else { return nil }
        var used = Set<String>()
        var result: [FolderFile] = []
        for file in local {
            guard file.size > 0 else { return nil }
            let sameSize = folder.filter { $0.size == file.size && !used.contains($0.path) }
            guard !sameSize.isEmpty, let sha = file.sha() else { return nil }
            guard let hit = sameSize.first(where: { $0.sha() == sha }) else { return nil }
            used.insert(hit.path)
            result.append(FolderFile(path: hit.path, local: file.name, sha: sha, size: file.size))
        }
        return result
    }

    /// Before the phone's copy goes: every recorded file is listed in the folder at its size, and none reports it is
    /// still uploading. (A cloud app's own upload can't be proved from here; the reader is asked to check too.)
    static func stillThere(_ copy: FolderCopy, under base: URL) throws {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey]
        for file in copy.files {
            let url = base.appendingPathComponent(file.path)
            let values: URLResourceValues
            do {
                values = try url.resourceValues(forKeys: keys)
            } catch let error as NSError where error.code == NSFileReadNoSuchFileError {
                throw Failure.missing(file.path)
            } catch {
                throw Failure.noAccess
            }
            if let size = file.size, let listed = values.fileSize, Int64(listed) != size { throw Failure.mismatch(file.path) }
            if values.ubiquitousItemIsUploading == true || values.ubiquitousItemIsUploaded == false {
                throw Failure.uploading(file.path)
            }
        }
    }
}

/// An audiobook added from the reader's folder without downloading it (0.61.9). Its library entry has an audio.json
/// whose file isn't on the phone yet (length 0, no chapters), so it shows as not downloaded; the first play copies
/// (and, for pieces, joins) it from the folder, checks it, and fills in its length and chapters.
struct FolderBook: Codable, Hashable {
    /// Its name in the folder ("Title.m4b").
    var name: String
    /// Its file, or its pieces in order, relative to the folder.
    var paths: [String]
    /// Sizes from the folder listing (0 where the provider didn't say).
    var sizes: [Int64]
    /// `SplitImport.key`, also recorded in split-imports.json so Add from backup folders skips it.
    var key: String
}
