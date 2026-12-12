import Foundation

/// Where a chapter starts in a scanned book.
struct BookChapter: Codable, Hashable {
    var title: String
    var startPage: Int
}

/// A scanned book's chapters, kept in its chapters.json.
/// "found" chapters come from headings on the converted pages and are refreshed as more pages convert;
/// "claude" chapters were found by Claude from each page's first lines and are kept until asked again.
struct ChapterMap: Codable, Hashable {
    /// found: from headings on the phone; claude: found by Claude when asked; pages: the reader chose pages instead.
    enum Source: String, Codable { case found, claude, pages }

    var chapters: [BookChapter]
    var source: Source
    /// How many pages were converted when these were found, so found chapters refresh as conversion goes on.
    var convertedCount: Int

    /// Keeps chapters in page order, one per page, inside the book. Fewer than two means "no chapters".
    static func cleaned(_ chapters: [BookChapter], pageCount: Int) -> [BookChapter] {
        var seen = Set<Int>()
        // The first chapter given for a page wins; then page order.
        return chapters
            .filter { (0..<pageCount).contains($0.startPage) }
            .filter { seen.insert($0.startPage).inserted }
            .sorted { $0.startPage < $1.startPage }
            .map { BookChapter(title: String($0.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
                               startPage: $0.startPage) }
    }
}

/// A stretch of the book you move through as one unit: a chapter, or a single page (or EPUB chapter)
/// when no chapters are known.
struct BookSection: Hashable {
    var title: String
    var pages: ClosedRange<Int>
}

enum BookSections {
    static let openingTitle = "Opening pages"

    /// Chapters when there are at least two, otherwise one section per page titled "Page n" (or "Chapter n").
    /// Pages before the first chapter (title page, contents) are a section of their own.
    static func make(pageCount: Int, chapters: [BookChapter], unit: String) -> [BookSection] {
        guard pageCount > 0 else { return [] }
        let clean = ChapterMap.cleaned(chapters, pageCount: pageCount)
        guard clean.count >= 2 else {
            return (0..<pageCount).map { BookSection(title: "\(unit) \($0 + 1)", pages: $0...$0) }
        }
        var result: [BookSection] = []
        if let first = clean.first, first.startPage > 0 {
            result.append(BookSection(title: openingTitle, pages: 0...(first.startPage - 1)))
        }
        for (i, chapter) in clean.enumerated() {
            let end = i + 1 < clean.count ? clean[i + 1].startPage - 1 : pageCount - 1
            result.append(BookSection(title: chapter.title, pages: chapter.startPage...end))
        }
        return result
    }

    static func index(of page: Int, in sections: [BookSection]) -> Int? {
        sections.firstIndex { $0.pages.contains(page) }
    }
}

/// Finds chapter headings on converted pages, on the phone, without sending anything anywhere.
/// Looks at the first few lines of each page for "Chapter 5", "CHAPTER V", "Book One", "Part II" and the like,
/// and skips contents pages (pages that list several headings).
enum ChapterFinder {
    private static let numberWords = "one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth"
    private static let heading = try! NSRegularExpression(
        pattern: "^(chapter|book|part|volume|letter)\\s+([0-9]{1,3}|[ivxlc]{1,8}|(\(numberWords))([- ](\(numberWords)))?)\\b[.:]?.*$",
        options: [.caseInsensitive]
    )
    private static let romanAlone = try! NSRegularExpression(pattern: "^([IVXLC]{2,8}\\.?|[IVX]\\.)$", options: [])

    static func headingLines(in text: String) -> [String] {
        FigureMarkup.plainText(text)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The heading at the top of a page, if any (joined with a following short subtitle).
    static func heading(atTopOf text: String) -> String? {
        let lines = Array(headingLines(in: text).prefix(4))
        for (i, line) in lines.enumerated() where line.count <= 60 {
            let range = NSRange(line.startIndex..., in: line)
            let isHeading = isChapterLine(line)
                || (romanAlone.firstMatch(in: line, range: range) != nil
                    && isRomanNumeral(line.trimmingCharacters(in: CharacterSet(charactersIn: "."))))
            guard isHeading else { continue }
            var title = line.trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
            if i + 1 < lines.count {
                let next = lines[i + 1]
                let nextIsHeading = isChapterLine(next)
                if nextIsHeading {
                    title += " · " + next.trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
                } else if next.count <= 40, !next.hasSuffix("."), next.split(separator: " ").count <= 6 {
                    title += ": " + next
                }
            }
            return title
        }
        return nil
    }

    /// "Chapter 5", "BOOK ONE", "Part IV": a heading word and a number. Roman numerals must be real ones.
    static func isChapterLine(_ line: String) -> Bool {
        // A sentence that happens to start with "Part one of..." or "Book I read..." isn't a heading.
        let words = line.split(separator: " ")
        if line.hasSuffix("."), words.count > 3, words.dropFirst(2).contains(where: { $0.first?.isLowercase == true }) {
            return false
        }
        guard line.count <= 60,
              let match = heading.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let numberRange = Range(match.range(at: 2), in: line) else { return false }
        let number = String(line[numberRange])
        if number.allSatisfy({ "ivxlcIVXLC".contains($0) }) { return isRomanNumeral(number.uppercased()) }
        return true
    }

    /// A well-formed Roman numeral from 1 to 399 (so "CV" counts but "LLC" and "XXL" don't).
    static func isRomanNumeral(_ s: String) -> Bool {
        let values: [Character: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100]
        guard !s.isEmpty, s.allSatisfy({ values[$0] != nil }) else { return false }
        var total = 0, previous = 0
        for c in s.reversed() {
            let v = values[c]!
            if v < previous { total -= v } else { total += v; previous = v }
        }
        guard (1...399).contains(total) else { return false }
        return roman(total) == s
    }

    private static func roman(_ n: Int) -> String {
        let table: [(Int, String)] = [(100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var n = n, out = ""
        for (v, s) in table { while n >= v { out += s; n -= v } }
        return out
    }

    /// True for a contents page: three or more heading-like lines anywhere on it.
    static func looksLikeContents(_ text: String) -> Bool {
        headingLines(in: text).filter { line in
            line.count <= 80 && heading.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }.count >= 3
    }

    /// The heading a page starts with, or nil (also nil for contents pages).
    static func pageHeading(_ text: String) -> String? {
        looksLikeContents(text) ? nil : heading(atTopOf: text)
    }

    static func find(in book: Book, heading pageHeading: (PageText) -> String? = { $0.text.flatMap(ChapterFinder.pageHeading) }) -> [BookChapter] {
        let found: [BookChapter] = book.pages.compactMap { page in
            guard page.text != nil, let title = pageHeading(page) else { return nil }
            return BookChapter(title: title, startPage: page.index)
        }
        return plausible(found, convertedCount: book.convertedCount, pageCount: book.pageCount)
    }

    /// Drops what is probably not chapters: the same title on page after page (a running header kept by the
    /// conversion), and books where most pages "start a chapter".
    static func plausible(_ found: [BookChapter], convertedCount: Int, pageCount: Int) -> [BookChapter] {
        var kept: [BookChapter] = []
        for chapter in found where kept.last.map({ $0.title.lowercased() != chapter.title.lowercased() }) ?? true {
            kept.append(chapter)
        }
        if kept.count > 10 && Double(kept.count) > Double(max(convertedCount, 1)) * 0.6 { return [] }
        return ChapterMap.cleaned(kept, pageCount: pageCount)
    }

    /// The first words of each converted page, for asking Claude where chapters start: "[12] CHAPTER V ...".
    static func pageOpenings(in book: Book, characters: Int = 160) -> String {
        // Shorter openings for long books, so every page fits in one request.
        let perPage = max(40, min(characters, ClaudeChat.openingsLimit / max(book.convertedCount, 1) - 8))
        return book.pages.compactMap { page in
            guard let text = page.text else { return nil }
            let opening = headingLines(in: text).joined(separator: " ").prefix(perPage)
            return opening.isEmpty ? nil : "[\(page.index + 1)] \(opening)"
        }.joined(separator: "\n")
    }

    /// Reads Claude's reply: {"chapters": [{"title": "...", "page": 12}]} with 1-based pages.
    static func parse(_ reply: String, pageCount: Int) -> [BookChapter] {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["chapters"] as? [[String: Any]] else { return salvage(reply, pageCount: pageCount) }
        let chapters: [BookChapter] = list.compactMap { entry in
            guard let title = entry["title"] as? String, !title.trimmingCharacters(in: .whitespaces).isEmpty,
                  let page = (entry["page"] as? Int) ?? (entry["page"] as? String).flatMap(Int.init) else { return nil }
            return BookChapter(title: title, startPage: page - 1)
        }
        return ChapterMap.cleaned(chapters, pageCount: pageCount)
    }

    /// Reads what it can from a reply that was cut off before its JSON closed.
    static func salvage(_ reply: String, pageCount: Int) -> [BookChapter] {
        guard let pattern = try? NSRegularExpression(pattern: "\"title\"\\s*:\\s*\"([^\"]*)\"\\s*,\\s*\"page\"\\s*:\\s*\"?([0-9]+)") else { return [] }
        let range = NSRange(reply.startIndex..., in: reply)
        let chapters: [BookChapter] = pattern.matches(in: reply, range: range).compactMap { m in
            guard let t = Range(m.range(at: 1), in: reply), let p = Range(m.range(at: 2), in: reply),
                  let page = Int(reply[p]), !reply[t].trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return BookChapter(title: String(reply[t]), startPage: page - 1)
        }
        return ChapterMap.cleaned(chapters, pageCount: pageCount)
    }
}
