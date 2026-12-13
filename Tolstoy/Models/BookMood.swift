import Foundation
import NaturalLanguage
import SwiftUI

/// Atmosphere: how each paragraph feels, scored on the phone (Apple's Natural Language sentiment) and smoothed so the
/// colour drifts rather than flickers. Stored per book in `mood.json`. Nothing is sent anywhere.
struct BookMood: Codable, Equatable {
    var version = 1
    /// How many pages had text when this was worked out; more pages converted means the new ones are scored.
    var convertedPages: Int
    /// Per page, per paragraph, the tagger's own score from -1 (tense, grim) to 1 (warm, tender). Nil for a page with
    /// no text yet. Stored raw so only new pages need scoring; smoothed when loaded.
    var raw: [[Double]?]
    /// Smoothed over five paragraphs either side (not stored).
    private(set) var scores: [[Double]?] = []
    /// The whole book in 26 values, for the line on a cover (not stored).
    private(set) var coverLine: [Double] = []

    enum CodingKeys: String, CodingKey { case version, convertedPages, raw }

    init(convertedPages: Int, raw: [[Double]?]) {
        self.convertedPages = convertedPages
        self.raw = raw
        derive()
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        convertedPages = try c.decode(Int.self, forKey: .convertedPages)
        raw = try c.decode([[Double]?].self, forKey: .raw)
        derive()
    }

    private mutating func derive() {
        scores = MoodScorer.smooth(raw, radius: 5)
        coverLine = outline(count: 26)
    }

    func score(at position: ReadingPosition) -> Double? {
        guard let page = scores[safe: position.page] ?? nil, !page.isEmpty else { return nil }
        return page[safe: position.chunk] ?? page.last
    }

    /// Where the mood next changes, ahead of a place: the new mood's word and how many words until it, looking no
    /// further than `limit` words and not past `lastPage` (the chapter's end). Nil when it holds steady.
    func turn(after here: ReadingPosition, in book: Book, lastPage: Int, limit: Int = 3000) -> (word: String, words: Int)? {
        guard let now = score(at: here) else { return nil }
        let current = MoodPalette.word(now)
        var words = 0
        var page = here.page, chunk = here.chunk + 1
        while page <= min(lastPage, book.pageCount - 1), words <= limit {
            guard let text = book.pages[safe: page]?.text else { return nil }
            let chunks = TextChunker.chunks(from: text)
            while chunk < chunks.count {
                // A turn counts only if the new mood holds for the next three paragraphs, so noise isn't announced.
                if let s = (scores[safe: page] ?? nil)?[safe: chunk], MoodPalette.word(s) != current {
                    let next = (1...2).compactMap { (scores[safe: page] ?? nil)?[safe: chunk + $0] }
                    if next.count == 2, next.allSatisfy({ MoodPalette.word($0) == MoodPalette.word(s) }) {
                        return (MoodPalette.word(s), words)
                    }
                }
                words += ListeningTime.words(in: chunks[chunk])
                if words > limit { return nil }
                chunk += 1
            }
            page += 1; chunk = 0
        }
        return nil
    }

    /// The scores for a run of pages, in reading order (for the ribbon).
    func scores(pages: ClosedRange<Int>) -> [Double] {
        pages.flatMap { (scores[safe: $0] ?? nil) ?? [] }
    }

    /// The whole book, thinned to at most `count` values.
    func outline(count: Int) -> [Double] {
        let all = scores.compactMap { $0 }.flatMap { $0 }
        guard all.count > count, count > 0 else { return all }
        return (0..<count).map { i in
            let lo = i * all.count / count, hi = max(lo + 1, (i + 1) * all.count / count)
            return all[lo..<hi].reduce(0, +) / Double(hi - lo)
        }
    }
}

enum MoodScorer {
    /// Scores the paragraphs of converted pages. Pages already scored in `previous` are kept, so converting more
    /// pages only scores the new ones.
    static func score(_ book: Book, previous: BookMood? = nil) -> BookMood {
        let tagger = NLTagger(tagSchemes: [.sentimentScore])
        var raw: [[Double]?] = []
        for (index, page) in book.pages.enumerated() {
            guard let text = page.text else { raw.append(nil); continue }
            if let kept = previous?.raw[safe: index] ?? nil { raw.append(kept); continue }
            let chunks = TextChunker.chunks(from: text)
            raw.append(chunks.map { chunk in
                if FigureMarkup.token(in: chunk) != nil { return 0 }
                tagger.string = chunk
                let (tag, _) = tagger.tag(at: chunk.startIndex, unit: .paragraph, scheme: .sentimentScore)
                return Double(tag?.rawValue ?? "0") ?? 0
            })
        }
        return BookMood(convertedPages: book.convertedCount, raw: raw)
    }

    /// A moving average across paragraph boundaries and pages, keeping each page's shape.
    static func smooth(_ raw: [[Double]?], radius: Int) -> [[Double]?] {
        let flat = raw.compactMap { $0 }.flatMap { $0 }
        guard !flat.isEmpty else { return raw }
        var prefix = [0.0]
        for v in flat { prefix.append(prefix.last! + v) }
        var smoothed: [Double] = []
        for i in flat.indices {
            let lo = max(0, i - radius), hi = min(flat.count, i + radius + 1)
            smoothed.append((prefix[hi] - prefix[lo]) / Double(hi - lo))
        }
        var index = 0
        return raw.map { page in
            page.map { values in
                values.map { _ in defer { index += 1 }; return smoothed[index] }
            }
        }
    }
}

/// The mood scale: slate (tense) to indigo (sombre) to rose (tender) to amber (warm). Colour never carries the
/// meaning alone: the ribbon's height shows it too, and VoiceOver says "calmer" or "more tense".
enum MoodPalette {
    static let slate = RGB(hex: 0x4A5878)
    static let indigo = RGB(hex: 0x6C63FF)
    static let rose = RGB(hex: 0xE58FA0)
    static let amber = RGB(hex: 0xF2A65A)

    static func rgb(_ score: Double) -> RGB {
        let s = min(max(score * 2.5, -1), 1)   // literary prose rarely scores far from zero, so stretch it
        let stops: [(Double, RGB)] = [(-1, slate), (-0.33, indigo), (0.33, rose), (1, amber)]
        for i in 0..<(stops.count - 1) where s <= stops[i + 1].0 {
            let (a, ca) = stops[i], (b, cb) = stops[i + 1]
            let t = (s - a) / (b - a)
            var c = ca
            c.r = ca.r + (cb.r - ca.r) * t; c.g = ca.g + (cb.g - ca.g) * t; c.b = ca.b + (cb.b - ca.b) * t
            return c
        }
        return amber
    }

    static func color(_ score: Double) -> Color { Paper.pigment(rgb(score)) }

    /// Plain words, shown only when the reader turns mood words on.
    static func word(_ score: Double) -> String {
        let s = score * 2.5
        if s > 0.4 { return "Warm" }
        if s > 0.1 { return "Tender" }
        if s < -0.4 { return "Tense" }
        if s < -0.1 { return "Sombre" }
        return "Even"
    }

    /// For VoiceOver: how the passage compares with the book's middle.
    static func spoken(_ score: Double) -> String {
        let s = score * 2.5
        if s > 0.2 { return "warmer" }
        if s < -0.2 { return "more tense" }
        return "calm"
    }
}
