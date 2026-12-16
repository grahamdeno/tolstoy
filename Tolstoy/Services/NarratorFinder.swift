import AVFoundation
import Foundation

/// Find another narrator and Switch (0.69.0, approved by Graham 2026-12-16). Recognising the reader's own recording,
/// reading the narrator from a file's tags, moving a place between recordings, and the store-search prompt.
/// Nothing here touches the network: LibriVox is searched in `BookFinder`, the store search goes through
/// `ClaudeChat.findRecordings`.
enum NarratorFinder {
    // MARK: The reader's own recording

    /// What is known about the recording the reader has, to leave it out of the results.
    struct Mine: Equatable {
        var narrator: String?
        var seconds: Double?
        /// "lv1234" when it came from LibriVox (download or confirmed match).
        var librivoxID: String?
    }

    /// The same recording: the same LibriVox id, the same narrator, or (with no narrator known on one side) a length
    /// within 1%.
    static func isMine(id: String?, readers: [String], seconds: Double?, mine: Mine) -> Bool {
        if let id, let lv = mine.librivoxID, id == lv { return true }
        if let narrator = mine.narrator, !readers.isEmpty {
            return readers.contains { sameName($0, narrator) }
        }
        if let a = seconds, let b = mine.seconds, a > 0, b > 0 {
            return abs(a - b) / max(a, b) <= 0.01
        }
        return false
    }

    /// Names compared without case, punctuation or spacing ("J. Smith" vs "J Smith").
    static func sameName(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter } }
        return !key(a).isEmpty && key(a) == key(b)
    }

    /// The narrator written in an audiobook file's tags: the iTunes or ID3 composer or narrator field, else an
    /// artist that isn't the author. Read on the phone; nil when none is set or the file isn't here.
    static func narrator(of url: URL, author: String?) async -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.metadata) else { return nil }
        var composer: String?
        var artist: String?
        for item in items {
            let key = (item.key as? String) ?? item.identifier?.rawValue ?? ""
            guard let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
            let lower = key.lowercased()
            if lower.contains("nrt") || lower.contains("narrator") || lower.contains("©wrt") || lower.contains("tcom")
                || item.identifier == .iTunesMetadataComposer || item.identifier == .id3MetadataComposer {
                composer = composer ?? value
            } else if item.commonKey == .commonKeyArtist {
                artist = artist ?? value
            }
        }
        if let composer { return clean(composer) }
        if let artist, !(author.map { sameName($0, artist) } ?? false) { return clean(artist) }
        return nil
    }

    /// "Read by Mark Smith" and "Narrated by Mark Smith" become "Mark Smith".
    static func clean(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespaces)
        for prefix in ["Narrated by ", "Read by ", "narrated by ", "read by "] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        return s
    }

    // MARK: Moving the place

    /// The same point in the new recording: the same chapter and the same fraction into it when both have the same
    /// number of chapters, otherwise the same fraction of the whole book.
    static func seconds(_ old: Double, from a: AudioInfo, to b: AudioInfo) -> Double {
        guard a.duration > 0, b.duration > 0 else { return 0 }
        if a.chapters.count > 1, a.chapters.count == b.chapters.count {
            let i = a.chapter(at: old)
            let aStart = a.chapters[i].start
            let aEnd = i + 1 < a.chapters.count ? a.chapters[i + 1].start : a.duration
            let bStart = b.chapters[i].start
            let bEnd = i + 1 < b.chapters.count ? b.chapters[i + 1].start : b.duration
            let fraction = aEnd > aStart ? (old - aStart) / (aEnd - aStart) : 0
            return min(b.duration, max(0, bStart + fraction * (bEnd - bStart)))
        }
        return min(b.duration, max(0, old / a.duration * b.duration))
    }

    // MARK: Stores (Claude's web search)

    struct Offer: Codable, Hashable, Identifiable {
        var store: String
        var narrator: String
        var length: String?
        var price: String?
        var url: String
        var drmFree: Bool?
        var id: String { url }
        var link: URL? { URL(string: url).flatMap { $0.scheme == "https" ? $0 : nil } }
    }

    static func prompt(title: String, author: String?, leaving narrator: String?) -> String {
        let book = author.map { "\"\(title)\" by \($0)" } ?? "\"\(title)\""
        let leave = narrator.map { " The reader already has the recording narrated by \($0): leave that narrator out." } ?? ""
        return """
        Find audiobook recordings of \(book) that can be bought today, and who narrates each. Search the web.\(leave)
        Look at Audible, Apple Books, Libro.fm, Downpour and Google Play. One entry per different recording (narrator),
        with the store that sells it cheapest. Say drmFree true only for stores that sell files without copy
        protection (Libro.fm, Downpour).
        Answer with only JSON: {"recordings":[{"store":"Libro.fm","narrator":"Name","length":"17 h 5 min",\
        "price":"$14.99","url":"(the https link to that recording's page)","drmFree":true}]}
        Up to 8 entries. If unsure of a price, say "Check". If there are none, return {"recordings":[]}.
        """
    }

    /// Entries one by one: a bad entry is dropped, not the whole answer. Nil when the reply holds no answer.
    static func read(_ reply: String) -> [Offer]? {
        struct Loose: Decodable { let recordings: [Item] }
        struct Item: Decodable {
            let offer: Offer?
            init(from decoder: Decoder) throws { offer = try? Offer(from: decoder) }
        }
        let marker = reply.range(of: #"\{\s*"recordings""#, options: .regularExpression)?.lowerBound
        guard let start = marker ?? reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let loose = try? JSONDecoder().decode(Loose.self, from: data) else { return nil }
        return loose.recordings.compactMap(\.offer).filter { $0.link != nil }
    }
}

/// Asks once, when another recording of an audiobook already in the library arrives: switch to it, keep both, or
/// remove the new one (0.69.0).
@Observable @MainActor
final class SwitchAsk {
    static let shared = SwitchAsk()
    struct Pending: Identifiable, Equatable {
        let old: UUID
        let new: UUID
        var id: UUID { new }
    }
    var pending: Pending?

    func offer(old: UUID, new: UUID) {
        guard old != new else { return }
        pending = Pending(old: old, new: new)
    }

    /// The audiobook already in the library that a newly added one is another recording of: same title (and the
    /// author doesn't conflict). Nil when there is none or more than one.
    static func existing(for newID: UUID, in library: Library) -> UUID? {
        guard library.isAudio(newID), let new = library.book(id: newID) else { return nil }
        let newAuthor = library.author(of: newID)
        let matches = library.books.filter { other in
            other.id != newID && library.isAudio(other.id) && !library.madeAudio.contains(other.id)
                && TitleMatch.same(other.title, new.title)
                && !authorsConflict(library.author(of: other.id), newAuthor)
        }
        return matches.count == 1 ? matches[0].id : nil
    }

    /// Both authors known and their last names differ.
    nonisolated static func authorsConflict(_ a: String?, _ b: String?) -> Bool {
        func last(_ s: String?) -> String? {
            guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return s.split(separator: ",").first.map(String.init)?.split(separator: " ").last.map { $0.lowercased() }
        }
        guard let x = last(a), let y = last(b) else { return false }
        return x != y
    }
}
