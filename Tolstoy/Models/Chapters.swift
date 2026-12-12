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
    enum Source: String, Codable { case found, claude }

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
            result.append(BookSection(title: "Opening pages", pages: 0...(first.startPage - 1)))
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
            let isHeading = heading.firstMatch(in: line, range: range) != nil
                || romanAlone.firstMatch(in: line, range: range) != nil
            guard isHeading else { continue }
            var title = line.trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
            if i + 1 < lines.count {
                let next = lines[i + 1]
                let nextRange = NSRange(next.startIndex..., in: next)
                let nextIsHeading = heading.firstMatch(in: next, range: nextRange) != nil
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

    /// True for a contents page: three or more heading-like lines anywhere on it.
    static func looksLikeContents(_ text: String) -> Bool {
        headingLines(in: text).filter { line in
            line.count <= 80 && heading.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }.count >= 3
    }

    static func find(in book: Book) -> [BookChapter] {
        let found: [BookChapter] = book.pages.compactMap { page in
            guard let text = page.text, !looksLikeContents(text), let title = heading(atTopOf: text) else { return nil }
            return BookChapter(title: title, startPage: page.index)
        }
        return ChapterMap.cleaned(found, pageCount: book.pageCount)
    }

    /// The first words of each converted page, for asking Claude where chapters start: "[12] CHAPTER V ...".
    static func pageOpenings(in book: Book, characters: Int = 160) -> String {
        book.pages.compactMap { page in
            guard let text = page.text else { return nil }
            let opening = headingLines(in: text).joined(separator: " ").prefix(characters)
            return opening.isEmpty ? nil : "[\(page.index + 1)] \(opening)"
        }.joined(separator: "\n")
    }

    /// Reads Claude's reply: {"chapters": [{"title": "...", "page": 12}]} with 1-based pages.
    static func parse(_ reply: String, pageCount: Int) -> [BookChapter] {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["chapters"] as? [[String: Any]] else { return [] }
        let chapters: [BookChapter] = list.compactMap { entry in
            guard let title = entry["title"] as? String, !title.trimmingCharacters(in: .whitespaces).isEmpty,
                  let page = (entry["page"] as? Int) ?? (entry["page"] as? String).flatMap(Int.init) else { return nil }
            return BookChapter(title: title, startPage: page - 1)
        }
        return ChapterMap.cleaned(chapters, pageCount: pageCount)
    }
}
