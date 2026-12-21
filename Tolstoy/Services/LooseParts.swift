import Foundation

/// Numbered pieces that came in as books of their own (0.73.0, Graham, 2026-12-20: "nearly 200 came in as
/// individual parts … I don't know what any of them actually are"). Each group is the pieces from one folder,
/// or added together, so they can be heard, joined into one audiobook, or deleted together. Worked out on the phone.
struct PartsGroup: Identifiable, Equatable {
    var id: String
    var title: String
    var detail: String
    /// The parts in number order.
    var bookIDs: [UUID]
    /// The book these are Tolstoy's own folder copy of, when it's in the library.
    var owner: UUID?
    /// Every part is on the phone, so they can be joined into one audiobook.
    var canJoin: Bool
}

enum LooseParts {
    /// "Part 092", "part-092", "Track 12", "Chapter 3", "Disc 1", "07": a numbered piece with no name of its own.
    nonisolated static func isPartTitle(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespaces).lowercased()
        return t.range(of: #"^((part|track|chapter|disc|cd|file)[\s_\-.]*)?\d{1,4}$"#, options: .regularExpression) != nil
    }

    nonisolated static func number(in title: String) -> Int {
        let digits = title.reversed().prefix { $0.isNumber }
        return Int(String(digits.reversed())) ?? 0
    }

    /// Tolstoy's own folder copy: "Tolstoy - <title> - <first 8 of the id>". Returns the title and id prefix.
    nonisolated static func tolstoyCopy(_ folderName: String) -> (title: String, idPrefix: String)? {
        let pattern = #"^Tolstoy - (.+) - ([0-9a-f]{8})$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: folderName, range: NSRange(folderName.startIndex..., in: folderName)),
              let t = Range(m.range(at: 1), in: folderName), let p = Range(m.range(at: 2), in: folderName) else { return nil }
        return (String(folderName[t]), String(folderName[p]))
    }

    /// The groups, largest first. A group needs two parts, or one that's a piece of a book already in the library.
    @MainActor
    static func groups(library: Library, storage: AudioStorage) -> [PartsGroup] {
        let parts = library.books.filter { library.isAudio($0.id) && isPartTitle($0.title) }
        let partIDs = Set(parts.map(\.id))
        var buckets: [String: [Book]] = [:]
        var folders: [String: String] = [:]
        for book in parts {
            let key: String
            if let path = storage.folderBooks[book.id]?.paths.first, path.contains("/") {
                let folder = (path as NSString).deletingLastPathComponent
                key = "folder:" + folder
                folders[key] = (folder as NSString).lastPathComponent
            } else {
                // Added together: the same ten minutes.
                key = "added:\(Int(book.createdAt.timeIntervalSince1970 / 600))"
            }
            buckets[key, default: []].append(book)
        }
        var out: [PartsGroup] = []
        let format = DateFormatter()
        format.dateStyle = .medium
        format.timeStyle = .short
        for (key, books) in buckets {
            let ordered = books.sorted { number(in: $0.title) < number(in: $1.title) }
            let folderName = folders[key]
            var owner: UUID?
            var title: String
            var detail: String
            if let folderName, let copy = tolstoyCopy(folderName) {
                owner = library.books.first {
                    !partIDs.contains($0.id) && $0.id.uuidString.lowercased().hasPrefix(copy.idPrefix)
                }?.id
                if let owner, let book = library.book(id: owner) {
                    title = "Pieces of “\(book.title)”"
                    detail = "Tolstoy's own copy of a book already in your library, read in piece by piece. Deleting these doesn't touch that book or your folder."
                } else {
                    title = "Pieces of “\(copy.title)”"
                    detail = "Tolstoy's own copy of a book no longer in your library, read in piece by piece. Deleting these doesn't touch your folder."
                }
            } else if let folderName {
                title = "Numbered parts from “\(folderName)”"
                detail = "Probably one audiobook in pieces. Play one to hear it."
            } else {
                title = "Numbered parts added \(format.string(from: ordered.first?.createdAt ?? Date()))"
                detail = "Probably one audiobook in pieces. Play one to hear it."
            }
            guard ordered.count >= 2 || owner != nil else { continue }
            let onPhone = ordered.allSatisfy { b in
                library.audioFileURL(for: b.id).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                    && !storage.isRemoved(b.id) && storage.folderBooks[b.id] == nil
            }
            out.append(PartsGroup(id: key, title: title, detail: detail, bookIDs: ordered.map(\.id), owner: owner,
                                  canJoin: owner == nil && onPhone && ordered.count >= 2))
        }
        return out.sorted { $0.bookIDs.count > $1.bookIDs.count }
    }
}
