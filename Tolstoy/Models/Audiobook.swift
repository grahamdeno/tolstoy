import Foundation

/// One chapter of an audiobook: its title and where it starts, in seconds.
struct AudioChapter: Codable, Hashable {
    var title: String
    var start: Double
}

/// One file of an audiobook that came as several (a zip or folder of MP3s): where it starts in the whole book.
struct AudioPart: Codable, Hashable {
    var fileName: String
    var start: Double
    var duration: Double
}

/// An audiobook's sound file (or files) and chapters, kept beside its book.json as audio.json.
/// The Book itself has one page per chapter, holding the chapter's title, so it fits the library like any other book.
struct AudioInfo: Codable, Hashable {
    /// The sound file, or the first of `parts`.
    var fileName: String
    var duration: Double
    var chapters: [AudioChapter]
    /// Where the listener is, in seconds.
    var seconds: Double = 0
    /// For a paired audiobook: the ebook place last written from the narrator. If the ebook is still there, nobody
    /// has read on since, so listening starts from `seconds` exactly instead of an estimate.
    var syncedTextPosition: ReadingPosition?
    /// Set when the book is several files played one after another as one book. Nil for a single file.
    var parts: [AudioPart]?

    /// The chapter playing at this time.
    func chapter(at time: Double) -> Int {
        AudioChapters.index(at: time, in: chapters)
    }

    func start(of chapter: Int) -> Double { chapters[safe: chapter]?.start ?? 0 }

    func end(of chapter: Int) -> Double { chapters[safe: chapter + 1]?.start ?? duration }
}

enum AudioChapters {
    /// Books with no chapter marks are split into parts of this length, so chapters, the sleep timer and
    /// skipping all still work.
    static let partLength: Double = 15 * 60

    /// Sorted, deduplicated chapters, always starting at 0. Falls back to 15-minute parts.
    static func make(_ found: [AudioChapter], duration: Double) -> [AudioChapter] {
        var seen = Set<Int>()
        let cleaned = found
            .filter { $0.start >= 0 && $0.start < max(duration, 1) }
            .sorted { $0.start < $1.start }
            .filter { seen.insert(Int($0.start)).inserted }
        if cleaned.count >= 2 {
            var result = cleaned
            if result[0].start > 0.5 { result.insert(AudioChapter(title: "Opening", start: 0), at: 0) } else { result[0].start = 0 }
            return result.map { chapter in
                let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return AudioChapter(title: title.isEmpty ? "Chapter" : title, start: chapter.start)
            }
        }
        let parts = max(1, Int((duration / partLength).rounded(.up)))
        return (0..<parts).map { AudioChapter(title: "Part \($0 + 1)", start: Double($0) * partLength) }
    }

    static func index(at time: Double, in chapters: [AudioChapter]) -> Int {
        var found = 0
        for (i, chapter) in chapters.enumerated() where chapter.start <= time + 0.01 { found = i }
        return found
    }

    /// "4 h 12 min", "38 min".
    static func durationLabel(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(max(minutes, 1)) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

/// Places in a paired book: the same chapter, at about the same point within it.
/// Version 1 matches by chapter number, and estimates within the chapter by how far through it you are.
enum PairedPlace {
    /// How far through a text section a position is, 0 to 1, by paragraphs.
    static func fraction(of position: ReadingPosition, in pages: ClosedRange<Int>, chunksOnPage: (Int) -> Int) -> Double {
        var total = 0, before = 0
        for page in pages {
            let count = max(chunksOnPage(page), 1)
            if page < position.page { before += count }
            if page == position.page { before += min(position.chunk, count - 1) }
            total += count
        }
        return total == 0 ? 0 : min(max(Double(before) / Double(total), 0), 1)
    }

    /// The position at a fraction of a text section.
    static func position(at fraction: Double, in pages: ClosedRange<Int>, chunksOnPage: (Int) -> Int) -> ReadingPosition {
        let counts = pages.map { max(chunksOnPage($0), 1) }
        let total = counts.reduce(0, +)
        var target = Int((Double(total) * min(max(fraction, 0), 1)).rounded(.down))
        for (offset, count) in counts.enumerated() {
            if target < count { return ReadingPosition(page: pages.lowerBound + offset, chunk: target) }
            target -= count
        }
        return ReadingPosition(page: pages.upperBound, chunk: max((counts.last ?? 1) - 1, 0))
    }

    /// Seconds in the audiobook for the same chapter and fraction. Chapter numbers past the audiobook's last chapter
    /// go to its last chapter.
    static func seconds(chapter: Int, fraction: Double, in audio: AudioInfo) -> Double {
        let index = min(max(chapter, 0), max(audio.chapters.count - 1, 0))
        let start = audio.start(of: index), end = audio.end(of: index)
        return start + (end - start) * min(max(fraction, 0), 1)
    }

    /// The chapter and fraction for a time in the audiobook.
    static func chapterAndFraction(at seconds: Double, in audio: AudioInfo) -> (chapter: Int, fraction: Double) {
        let index = audio.chapter(at: seconds)
        let start = audio.start(of: index), end = audio.end(of: index)
        let length = max(end - start, 0.001)
        return (index, min(max((seconds - start) / length, 0), 1))
    }
}

/// Titles compared for duplicates and pairing: case, punctuation, a leading "The", "A" or "An", and anything after a
/// colon or opening bracket are ignored, so "The Idiot: A Novel (Unabridged)" matches "Idiot".
enum TitleMatch {
    static func key(_ title: String) -> String {
        var text = title.lowercased()
        if let cut = text.firstIndex(where: { $0 == ":" || $0 == "(" || $0 == "[" }) { text = String(text[..<cut]) }
        let words = text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let trimmed = words.first.map { ["the", "a", "an"].contains($0) } == true && words.count > 1 ? Array(words.dropFirst()) : words
        return trimmed.joined(separator: " ")
    }

    static func same(_ a: String, _ b: String) -> Bool {
        let ka = key(a), kb = key(b)
        return !ka.isEmpty && ka == kb
    }

    /// Loosely alike: most of the shorter title's words (ignoring small ones) appear in the other, as with
    /// "War and Peace Part 1" and "War & Peace". Used only together with a matching length.
    static func similar(_ a: String, _ b: String) -> Bool {
        // 0.64.1: everyday title words ("how to", "your", "guide") no longer count, and a match needs two shared
        // words, unless both titles are one word. "How to hypnotize" isn't "The Yes Brain: How to Cultivate…", and
        // "Six metaphysical meditations" isn't "Meditations".
        let small: Set<String> = ["and", "of", "the", "a", "an", "part", "book", "unabridged", "audiobook", "edition", "vol",
                                  "volume", "how", "to", "in", "on", "for", "your", "you", "my", "with", "what", "why",
                                  "guide", "introduction", "by", "at", "from", "is", "it", "its", "this", "that", "be",
                                  "become", "every", "all", "new", "art", "classic"]
        let wa = Set(key(a).split(separator: " ").map(String.init)).subtracting(small)
        let wb = Set(key(b).split(separator: " ").map(String.init)).subtracting(small)
        let shorter = wa.count <= wb.count ? wa : wb, longer = wa.count <= wb.count ? wb : wa
        guard !shorter.isEmpty else { return false }
        let shared = shorter.intersection(longer).count
        if shorter.count == 1 { return longer.count == 1 && shared == 1 }
        return shared >= 2 && Double(shared) / Double(shorter.count) >= 0.75
    }

    /// Two recordings of the same length to within a minute (and at least ten minutes long, so short pieces don't match).
    static func sameLength(_ a: Double, _ b: Double) -> Bool {
        min(a, b) >= 600 && abs(a - b) <= 60
    }
}

/// Putting several audio files in order as one book.
enum AudioParts {
    /// What's known about one file before it joins the book.
    struct Source: Hashable {
        /// Where the file is now (a temporary copy for a zip).
        var url: URL
        /// Its path within the book as it came (a zip entry's path, or a path inside the folder), for ordering.
        var path: String
        var track: Int?
        var title: String?
        var duration: Double

        var folder: String { (path as NSString).deletingLastPathComponent }
        var name: String { (path as NSString).lastPathComponent }
    }

    /// Folder by folder in natural order ("Disc 1" before "Disc 2"), then within a folder by track number when every
    /// file has a different one, otherwise by file name in natural order ("Chapter 2" before "Chapter 10").
    static func ordered(_ sources: [Source]) -> [Source] {
        let folders = Dictionary(grouping: sources, by: \.folder)
        return folders.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.flatMap { key -> [Source] in
            let files = folders[key] ?? []
            let tracks = files.compactMap(\.track)
            let byTrack = tracks.count == files.count && Set(tracks).count == tracks.count
            return files.sorted { a, b in
                if byTrack, let ta = a.track, let tb = b.track { return ta < tb }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    /// One chapter per file, titled by its tag, or by its file name when the tags don't tell the files apart.
    static func chapters(_ ordered: [Source]) -> [AudioChapter] {
        let titles = ordered.map { $0.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let useTags = !titles.contains("") && Set(titles).count == titles.count
        var start = 0.0
        return ordered.enumerated().map { i, source in
            defer { start += source.duration }
            let title = useTags ? titles[i] : (source.name as NSString).deletingPathExtension
            return AudioChapter(title: title, start: start)
        }
    }

    /// The parts with their start times in the whole book.
    static func parts(_ ordered: [Source], storedNames: [String]) -> [AudioPart] {
        var start = 0.0
        return zip(ordered, storedNames).map { source, name in
            defer { start += source.duration }
            return AudioPart(fileName: name, start: start, duration: source.duration)
        }
    }

    /// Files picked together become one book only when they share an album tag that names a book. Untagged files,
    /// generic tags and files that are whole audiobooks themselves (with chapter marks) stay separate.
    /// `keys` holds each file's album key, or nil to keep it on its own. Returns groups of indexes, first-seen order.
    static func groups(albumKeys keys: [String?]) -> [[Int]] {
        var order: [String] = []
        var members: [String: [Int]] = [:]
        for (i, key) in keys.enumerated() {
            let k = key ?? "single:\(i)"
            if members[k] == nil { order.append(k) }
            members[k, default: []].append(i)
        }
        return order.compactMap { members[$0] }
    }

    /// Album tags too general to say two files are the same book.
    static func isGeneric(album: String) -> Bool {
        let key = album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return key.isEmpty || ["audiobook", "audiobooks", "audio book", "unknown", "unknown album", "untitled"].contains(key)
    }
}
