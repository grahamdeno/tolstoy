import Foundation
import UIKit

// Add audiobooks from backup folders (0.58.0), including books split into byte pieces ("Title.m4b.part00",
// ".part01", ...). The reader picks one book folder, a parent folder of many, or the files themselves. Pieces are read
// through Files with NSFileCoordinator (a cloud provider downloads each on access), joined in numeric order with
// FileHandle a few MB at a time into one file in the app's own storage, checked (size equals the sum of the pieces,
// and it opens with a length), then added as an audiobook. The source is only ever read. A run can be repeated:
// books already added are remembered in Books/split-imports.json and skipped.

/// One book found in the picked folders or files.
struct SplitBook: Identifiable, Equatable {
    /// The name the book is known by: "Title.m4b" (pieces joined) or the single file's name.
    var name: String
    var pieces: [URL]
    /// Sizes from the folder listing (0 when the provider didn't say).
    var listedSizes: [Int64]
    var cover: URL?
    var id: String { SplitImport.key(for: name) }
    var joined: Bool { pieces.count > 1 || pieces.first.map { SplitImport.pieceNumber($0.lastPathComponent) != nil } == true }
}

enum SplitImport {
    /// "Title.m4b.part07" → 7.
    static func pieceNumber(_ fileName: String) -> Int? {
        guard let range = fileName.range(of: #"\.part(\d+)$"#, options: .regularExpression) else { return nil }
        return Int(fileName[range].dropFirst(".part".count))
    }

    /// What to say when someone picks one piece of a split audiobook instead of the folder.
    static let partFileMessage = "This is part of a split audiobook. Add the whole folder instead."

    /// True when the picked items include audiobook pieces (a name like "Title.m4b.part00"), complete or not.
    static func hasSplitPieces(in picked: [URL]) -> Bool {
        if picked.contains(where: { pieceBase($0.lastPathComponent) != nil }) { return true }
        let found = find(in: picked)
        return found.books.contains(where: \.joined) || !found.problems.isEmpty
    }

    /// "Title.m4b.part07" → "Title.m4b".
    static func pieceBase(_ fileName: String) -> String? {
        guard let range = fileName.range(of: #"\.part\d+$"#, options: .regularExpression) else { return nil }
        let base = String(fileName[..<range.lowerBound])
        return AudiobookReader.extensions.contains((base as NSString).pathExtension.lowercased()) ? base : nil
    }

    /// "Blown to Bits [B002V8MRVE].m4b" → "B002V8MRVE".
    static func asin(in name: String) -> String? {
        guard let range = name.range(of: #"\[[A-Z0-9]{10}\]"#, options: .regularExpression) else { return nil }
        return String(name[range].dropFirst().dropLast())
    }

    /// How a book is remembered between runs: its ASIN when the name has one, otherwise its file name.
    static func key(for name: String) -> String {
        if let asin = asin(in: name) { return "asin:" + asin }
        return "name:" + name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The file name the joined book gets: the original name without the ASIN, kept readable.
    static func outputName(for name: String) -> String {
        var stem = (name as NSString).deletingPathExtension
        if let range = stem.range(of: #"\s*\[[A-Z0-9]{10}\]"#, options: .regularExpression) { stem.removeSubrange(range) }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._-'"))
        stem = String(stem.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " })
            .split(separator: " ").joined(separator: " ")
        let ext = (name as NSString).pathExtension.lowercased()
        return (stem.isEmpty ? "Audiobook" : String(stem.prefix(120))) + "." + (ext.isEmpty ? "m4b" : ext)
    }

    /// Why a set of pieces can't be joined: a gap, or a last piece the full size of the others (more may still be
    /// uploading). Nil when it looks whole.
    static func problem(numbers: [Int], sizes: [Int64]) -> String? {
        let sorted = numbers.sorted()
        for (expected, n) in sorted.enumerated() where n != expected {
            return "piece \(String(format: "%02d", expected)) is missing"
        }
        let known = sizes.filter { $0 > 0 }
        if sizes.count > 1, known.count == sizes.count {
            let full = sizes[0]
            if sizes.dropLast().contains(where: { $0 != full }) { return "the pieces aren't all the same size" }
            if let last = sizes.last, last >= full { return "the last piece is full size, so more may still be uploading" }
        }
        return nil
    }

    /// Books in the picked items: each folder (and its subfolders) by its single audiobook files and its sets of
    /// pieces, plus any loose files picked. Listing only; nothing is downloaded.
    static func find(in picked: [URL]) -> (books: [SplitBook], problems: [(name: String, reason: String)]) {
        var groups: [String: (dir: String, files: [(url: URL, size: Int64)])] = [:]   // key: dir + "/" + base
        var singles: [(url: URL, size: Int64)] = []
        var covers: [String: URL] = [:]                                                  // dir → first picture
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey, .isDirectoryKey]

        func consider(_ url: URL, size: Int64) {
            let name = url.lastPathComponent
            let dir = url.deletingLastPathComponent().standardizedFileURL.path
            let ext = url.pathExtension.lowercased()
            if ["jpg", "jpeg", "png"].contains(ext) {
                if covers[dir] == nil || name.lowercased().hasPrefix("cover") { covers[dir] = url }
            } else if let base = pieceBase(name) {
                groups[dir + "/" + base, default: (dir, [])].files.append((url, size))
            } else if AudiobookReader.extensions.contains(ext) {
                singles.append((url, size))
            }
        }

        for item in picked {
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: item.path, isDirectory: &isFolder)
            if isFolder.boolValue {
                // 0.74.1: hidden files aren't skipped wholesale any more. A book added to iCloud Drive from another
                // device and not downloaded to this iPhone yet can be listed as `.Name.m4b.icloud`; it counts under
                // its real name and the size iCloud recorded for it. Other hidden files and folders are skipped.
                let walker = FileManager.default.enumerator(at: item, includingPropertiesForKeys: keys, options: [])
                while let url = walker?.nextObject() as? URL {
                    let name = url.lastPathComponent
                    let values = try? url.resourceValues(forKeys: Set(keys))
                    if name.hasPrefix(".") {
                        if values?.isDirectory == true { walker?.skipDescendants(); continue }
                        guard let placeholder = ICloudPlaceholder.real(url) else { continue }
                        consider(placeholder.url, size: placeholder.size)
                        continue
                    }
                    guard values?.isRegularFile == true else { continue }
                    consider(url, size: Int64(values?.fileSize ?? 0))
                }
            } else {
                consider(item, size: Int64((try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
            }
        }

        var books: [SplitBook] = []
        var problems: [(String, String)] = []
        for (key, group) in groups {
            let base = String(key.dropFirst(group.dir.count + 1))
            let ordered = group.files.sorted { (pieceNumber($0.url.lastPathComponent) ?? 0) < (pieceNumber($1.url.lastPathComponent) ?? 0) }
            let numbers = ordered.compactMap { pieceNumber($0.url.lastPathComponent) }
            if let reason = problem(numbers: numbers, sizes: ordered.map(\.size)) { problems.append((base, reason)); continue }
            books.append(SplitBook(name: base, pieces: ordered.map(\.url), listedSizes: ordered.map(\.size), cover: covers[group.dir]))
        }
        for single in singles {
            let dir = single.url.deletingLastPathComponent().standardizedFileURL.path
            books.append(SplitBook(name: single.url.lastPathComponent, pieces: [single.url], listedSizes: [single.size],
                                   cover: covers[dir]))
        }
        // One entry per book even if picked twice (a folder and its parent).
        var seen = Set<String>()
        books = books.filter { seen.insert($0.id).inserted }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (books, problems)
    }

    /// Joins the pieces into `output`, a few MB at a time, each piece read through Files. Returns the bytes written.
    /// `progress` gets the fraction done (0...1) of this book.
    static func join(_ pieces: [URL], into output: URL, expected: Int64, progress: @escaping (Double) -> Void) throws -> Int64 {
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let out = try FileHandle(forWritingTo: output)
        defer { try? out.close() }
        var written: Int64 = 0
        let chunk = 4 * 1024 * 1024
        for piece in pieces {
            var coordinationError: NSError?
            var readError: Error?
            NSFileCoordinator().coordinate(readingItemAt: piece, options: [], error: &coordinationError) { local in
                do {
                    let input = try FileHandle(forReadingFrom: local)
                    defer { try? input.close() }
                    while true {
                        let more = try autoreleasepool { () throws -> Bool in
                            guard let data = try input.read(upToCount: chunk), !data.isEmpty else { return false }
                            try out.write(contentsOf: data)
                            written += Int64(data.count)
                            if expected > 0 { progress(min(Double(written) / Double(expected), 1)) }
                            return true
                        }
                        if !more { break }
                    }
                } catch {
                    readError = error
                }
            }
            if let error = coordinationError ?? readError { throw error }
        }
        try out.synchronize()
        return written
    }

    /// Size of each piece once Files has it (the listing can be 0 for a file not yet downloaded).
    static func coordinatedSize(_ url: URL) -> Int64? {
        var size: Int64?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { local in
            size = (try? local.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        }
        return size
    }

    static func freeBytes(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

/// Runs an import and reports progress, one book at a time.
@Observable @MainActor
final class SplitImporter {
    static let shared = SplitImporter()

    enum Outcome: Equatable {
        case added, alreadyDone, failed(String)
    }

    struct Result: Identifiable, Equatable {
        var id: String
        var name: String
        var outcome: Outcome
    }

    private(set) var running = false
    private(set) var total = 0
    private(set) var index = 0
    private(set) var current: String?
    private(set) var fraction: Double = 0
    private(set) var results: [Result] = []
    private(set) var stopped: String?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var background: UIBackgroundTaskIdentifier = .invalid

    var added: Int { results.filter { $0.outcome == .added }.count }
    var alreadyDone: Int { results.filter { $0.outcome == .alreadyDone }.count }
    var failed: [Result] { results.filter { if case .failed = $0.outcome { return true } else { return false } } }

    func cancel() { cancelled = true }

    /// Finds the books in the picked items and adds each one not already added.
    func run(_ picked: [URL], library: Library) {
        guard !running else { return }
        running = true
        cancelled = false
        stopped = nil
        results = []
        index = 0
        fraction = 0
        let store = library.store
        let staging = store.root.deletingLastPathComponent().appendingPathComponent("Joining", isDirectory: true)
        Task { @MainActor in
            defer {
                // 0.61.10: authors from the Audible export, then links with the only matching ebook or paper book.
                library.fillAudiobookAuthorsFromAudible()
                let recorded = store.loadSplitImports()
                library.autoLinkAudiobooks(among: Set(results.compactMap { r in r.outcome == .added ? recorded[r.id] : nil }))
                running = false
                current = nil
                endBackground()
                try? FileManager.default.removeItem(at: staging)
                for url in picked { url.stopAccessingSecurityScopedResource() }
            }
            let scoped = picked.map { $0.startAccessingSecurityScopedResource() }
            _ = scoped
            // Whatever a cut-off run left behind.
            try? FileManager.default.removeItem(at: staging)
            try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

            let (books, problems) = await Task.detached(priority: .userInitiated) { SplitImport.find(in: picked) }.value
            results = problems.map { Result(id: SplitImport.key(for: $0.name), name: $0.name, outcome: .failed($0.reason)) }
            total = books.count
            var done = store.loadSplitImports()

            for (i, book) in books.enumerated() {
                if cancelled { stopped = "Stopped. Run it again to carry on; finished books are skipped."; break }
                index = i + 1
                current = book.name
                fraction = 0
                beginBackground()

                if let existing = done[book.id], library.book(id: existing) != nil {
                    results.append(Result(id: book.id, name: book.name, outcome: .alreadyDone))
                    continue
                }
                let listed = book.listedSizes.reduce(0, +)
                let need = max(listed, 50_000_000) + 300_000_000
                if SplitImport.freeBytes(at: store.root) < need {
                    stopped = "Stopped: not enough free space for \(book.name) (about \(ByteCountFormatter.string(fromByteCount: need, countStyle: .file)) needed). Free some space and run it again."
                    break
                }

                let output = staging.appendingPathComponent(SplitImport.outputName(for: book.name))
                do {
                    let pieces = book.pieces
                    let written = try await Task.detached(priority: .userInitiated) { () throws -> Int64 in
                        // Sizes as Files has them (each piece is downloaded if needed), then the join.
                        let sizes = pieces.map { SplitImport.coordinatedSize($0) }
                        guard !sizes.contains(where: { $0 == nil }) else { throw ImportFailure.unreadable }
                        let expected = sizes.compactMap { $0 }.reduce(0, +)
                        let written = try SplitImport.join(pieces, into: output, expected: expected) { value in
                            Task { @MainActor in SplitImporter.shared.fraction = value }
                        }
                        guard written == expected else { throw ImportFailure.size(written, expected) }
                        return written
                    }.value
                    _ = written
                    // Opens with a length (AudiobookReader also refuses a file with no sound).
                    let content = try await AudiobookReader.read(output)
                    guard content.duration > 0 else { throw ImportFailure.noLength }
                    let added = try await library.importAudiobook(from: output)
                    if let cover = book.cover, let data = Self.coordinatedData(cover), UIImage(data: data) != nil {
                        try? data.write(to: store.coverURL(for: added.id), options: [.atomic])
                    }
                    done[book.id] = added.id
                    try? store.saveSplitImports(done)
                    results.append(Result(id: book.id, name: book.name, outcome: .added))
                } catch {
                    results.append(Result(id: book.id, name: book.name,
                                          outcome: .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)))
                }
                // Only the joined copy in the app's own storage is removed; the source is never touched.
                try? FileManager.default.removeItem(at: output)
            }
        }
    }

    enum ImportFailure: LocalizedError {
        case unreadable, size(Int64, Int64), noLength
        var errorDescription: String? {
            switch self {
            case .unreadable: return "a piece couldn't be read from Files"
            case .size(let got, let want): return "joined size \(got) bytes isn't the pieces' \(want) bytes"
            case .noLength: return "the joined file doesn't open with a length"
            }
        }
    }

    nonisolated static func coordinatedData(_ url: URL) -> Data? {
        var data: Data?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { local in data = try? Data(contentsOf: local) }
        return data
    }

    private func beginBackground() {
        endBackground()
        background = UIApplication.shared.beginBackgroundTask(withName: "Add audiobooks") { [weak self] in
            Task { @MainActor in self?.endBackground() }
        }
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }
}


/// iCloud Drive's stand-in for a file not downloaded to this iPhone yet: `.Name.ext.icloud`, a small property list
/// holding the real name and size (0.74.1).
enum ICloudPlaceholder {
    static func real(_ url: URL) -> (url: URL, size: Int64)? {
        let name = url.lastPathComponent
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return nil }
        let realName = String(name.dropFirst().dropLast(".icloud".count))
        guard !realName.isEmpty else { return nil }
        let realURL = url.deletingLastPathComponent().appendingPathComponent(realName)
        var size: Int64 = 0
        if let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            size = (plist["NSURLFileSizeKey"] as? NSNumber)?.int64Value ?? 0
        }
        return (realURL, size)
    }
}
