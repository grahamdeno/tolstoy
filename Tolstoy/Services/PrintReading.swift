import CoreGraphics
import Foundation
import Vision

/// Paper books on the phone: reading a barcode or a page from a photo (Apple's Vision, on the iPhone; nothing is
/// sent), finding the photographed page in the book's own text or its paired ebook, and logging time in print.
enum PrintReading {
    /// The ISBN in a photo of a barcode, if one reads cleanly.
    static func isbn(inBarcode image: CGImage) -> String? {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.ean13, .ean8, .upce]
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        for result in request.results ?? [] {
            if let raw = result.payloadStringValue, let isbn = ISBNFinder.normalized(raw) { return isbn }
        }
        // Some covers print the ISBN only as text.
        let lines = OnDeviceReader.lines(in: image) ?? []
        return ISBNFinder.inText([lines.map { $0.words.map(\.0).joined(separator: " ") }.joined(separator: "\n")]).first
    }

    struct PageRead {
        var lines: [String]
        /// The printed page number, from a short number line at the top or bottom.
        var pageNumber: Int?
        var text: String { lines.joined(separator: " ") }
    }

    static func read(page image: CGImage) -> PageRead? {
        guard let found = OnDeviceReader.lines(in: image) else { return nil }
        var number: Int?
        var body: [String] = []
        for line in found {
            let text = line.words.map(\.0).joined(separator: " ")
            let edge = line.box.minY < 0.12 || line.box.maxY > 0.88
            if edge, number == nil, let n = pageNumber(in: text) { number = n; continue }
            if !text.isEmpty { body.append(text) }
        }
        return PageRead(lines: body, pageNumber: number)
    }

    /// A page number: a short edge line that is a number from 1 to 3000, alone or beside a running head.
    static func pageNumber(in line: String) -> Int? {
        let tokens = line.split(whereSeparator: { !$0.isNumber && !$0.isLetter })
        guard tokens.count <= 8 else { return nil }
        let numbers = tokens.compactMap { $0.allSatisfy(\.isASCII) ? Int($0) : nil }.filter { (1...3000).contains($0) }
        guard numbers.count == 1 else { return nil }
        let first = tokens.first.map(String.init), last = tokens.last.map(String.init)
        return (first == String(numbers[0]) || last == String(numbers[0])) ? numbers[0] : nil
    }

    private static func words(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 1 }
    }

    private static func trigrams(_ w: [String]) -> Set<String> {
        guard w.count >= 3 else { return Set(w) }
        var out = Set<String>()
        for i in 0..<(w.count - 2) {
            let run: String = [w[i], w[i + 1], w[i + 2]].joined(separator: " ")
            out.insert(run)
        }
        return out
    }

    /// The paragraph in `pages` that best matches the photographed text: shared runs of three words.
    /// Nil when nothing matches well (fewer than four runs in common).
    static func match(_ read: String, in pages: [String?]) -> ReadingPosition? {
        let target = trigrams(words(read))
        guard target.count >= 4 else { return nil }
        var best: (ReadingPosition, Int)?
        for (p, text) in pages.enumerated() {
            guard let text, !text.isEmpty else { continue }
            let chunks = TextChunker.chunks(from: text)
            for (c, chunk) in chunks.enumerated() {
                let shared = trigrams(words(chunk)).intersection(target).count
                if shared > (best?.1 ?? 3) { best = (ReadingPosition(page: p, chunk: c), shared) }
            }
        }
        return best?.0
    }
}

extension Library {
    /// The text book a paper copy lines up with: the book itself when it has text, or its paired ebook when the book
    /// is an audiobook.
    func textBook(forPrint bookID: UUID) -> Book? {
        if isAudio(bookID) { return pairedText(forAudio: bookID).flatMap { book(id: $0) } }
        guard let b = book(id: bookID), !isPaperOnly(bookID) else { return nil }
        return b
    }

    /// Sets the place from a photographed page: the printed page number, and the same paragraph in the book's text
    /// (so a paired audiobook starts there too). Returns what was found.
    @discardableResult
    func placeFromPhoto(_ read: PrintReading.PageRead, matched: ReadingPosition?, for bookID: UUID) -> (page: Int?, matched: Bool) {
        var copy = printCopy(bookID) ?? PrintCopy()
        if let n = read.pageNumber { copy.page = n }
        setPrint(copy, for: bookID)
        guard let text = textBook(forPrint: bookID), let at = matched, at.page < text.pageCount else {
            return (read.pageNumber, false)
        }
        setPosition(bookID: text.id, position: at)
        return (read.pageNumber, true)
    }

    /// Where a paper reading lands for sittings and Insights: the matched text position, or the printed page.
    func printPosition(for bookID: UUID) -> ReadingPosition {
        if let text = textBook(forPrint: bookID) { return text.position }
        return ReadingPosition(page: max(0, (printCopy(bookID)?.page ?? 1) - 1), chunk: 0)
    }

    /// Records time read on paper: a sitting and reading time, like reading in the app.
    func logPrint(bookID: UUID, minutes: Double, upTo page: Int?, finished: Bool = false, end: Date = Date()) {
        var copy = printCopy(bookID) ?? PrintCopy()
        if let page { copy.page = page }
        copy.timerStart = nil
        setPrint(copy, for: bookID)
        if let page, let text = textBook(forPrint: bookID), let pages = copy.pages, pages > 0, text.pageCount > 0 {
            // Without a photo, move the text place in proportion to the printed page.
            let index = min(text.pageCount - 1, Int(Double(page) / Double(pages) * Double(text.pageCount)))
            if index > text.position.page { setPosition(bookID: text.id, position: ReadingPosition(page: index, chunk: 0)) }
        }
        if minutes > 0 {
            let seconds = min(minutes, 240) * 60
            // Filed with the text book when there is one, so the place matches that book's own pages.
            recordSitting(bookID: textBook(forPrint: bookID)?.id ?? bookID, start: end.addingTimeInterval(-seconds), end: end,
                          at: printPosition(for: bookID))
            logReading(seconds: seconds, at: end)
        }
        if finished { setFinished(bookID, true, at: end) }
    }

    func startPrintTimer(_ bookID: UUID) {
        var copy = printCopy(bookID) ?? PrintCopy()
        copy.timerStart = Date()
        setPrint(copy, for: bookID)
    }

    /// Minutes since the timer started (at most four hours), or nil when it isn't running.
    func printTimerMinutes(_ bookID: UUID, now: Date = Date()) -> Double? {
        guard let start = printCopy(bookID)?.timerStart else { return nil }
        return min(240, max(0, now.timeIntervalSince(start) / 60))
    }
}
