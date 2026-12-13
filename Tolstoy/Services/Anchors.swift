import CoreGraphics
import Foundation
import PDFKit
import UIKit
import Vision

/// Anchor: where each word of the clean text sits on the original scan, so the spoken word can glow on the printed
/// page and a tap on a printed word can play from it. Found on the phone with Apple's text recognition (Vision), then
/// matched word by word to Claude's text. Stored per book in `anchors.json`. Nothing is sent anywhere.
struct PageAnchors: Codable, Equatable {
    /// For each word of the page, in reading order across its paragraphs: its box on the page, normalized 0 to 1
    /// with the origin at the top left, or nil where no printed word matched (the line around it is used then).
    var boxes: [[Float]?]
    /// Where each paragraph's words start in `boxes`.
    var chunkStarts: [Int]

    /// How many words matched, 0 to 1: under about 0.4 the page is shown by line, not by word.
    var matchRate: Double {
        boxes.isEmpty ? 0 : Double(boxes.filter { $0 != nil }.count) / Double(boxes.count)
    }

    func rect(word: Int) -> CGRect? {
        guard let b = boxes[safe: word] ?? nil, b.count == 4 else { return nil }
        return CGRect(x: CGFloat(b[0]), y: CGFloat(b[1]), width: CGFloat(b[2]), height: CGFloat(b[3]))
    }

    /// The word's own box when it matched; otherwise the line of the nearest matched word before it.
    func glow(word: Int) -> (rect: CGRect, exact: Bool)? {
        if let r = rect(word: word) { return (r, true) }
        var i = word
        while i >= 0 {
            if let r = rect(word: i) { return (CGRect(x: 0.04, y: r.minY, width: 0.92, height: r.height), false) }
            i -= 1
        }
        return nil
    }

    /// The paragraph and word nearest to a point on the page (normalized), for tap-to-play.
    func word(near point: CGPoint) -> (chunk: Int, word: Int)? {
        var best: (Int, CGFloat)?
        for i in boxes.indices {
            guard let r = rect(word: i) else { continue }
            let dx = max(r.minX - point.x, 0, point.x - r.maxX), dy = max(r.minY - point.y, 0, point.y - r.maxY)
            let d = dx * dx + dy * dy * 4
            if best == nil || d < best!.1 { best = (i, d) }
        }
        guard let (index, distance) = best, distance < 0.004 else { return nil }
        let chunk = (chunkStarts.lastIndex { $0 <= index }) ?? 0
        return (chunk, index - chunkStarts[chunk])
    }
}

enum Anchoring {
    /// The words of a paragraph with their UTF-16 start offsets.
    static func words(in text: String) -> [(word: String, offset: Int)] {
        var result: [(word: String, offset: Int)] = []
        let ns = text as NSString
        var i = 0
        while i < ns.length {
            while i < ns.length, CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(ns.character(at: i)) ?? " ") { i += 1 }
            let start = i
            while i < ns.length, !CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(ns.character(at: i)) ?? " ") { i += 1 }
            if i > start { result.append((word: ns.substring(with: NSRange(location: start, length: i - start)), offset: start)) }
        }
        return result
    }

    static func normalize(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Which word of a paragraph holds a character offset.
    static func wordIndex(in text: String, at offset: Int) -> Int {
        (words(in: text).lastIndex { $0.offset <= offset }) ?? 0
    }

    /// Matches the clean text's words to the recognized words in order (longest common subsequence on normalized
    /// words). Returns, for each text word, the index of its recognized word or nil.
    static func align(text: [String], printed: [String]) -> [Int?] {
        let a = text.map(normalize), b = printed.map(normalize)
        let n = a.count, m = b.count
        guard n > 0, m > 0, n * m <= 4_000_000 else { return Array(repeating: nil, count: n) }
        var table = [[UInt16]](repeating: [UInt16](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i][j] = (!a[i].isEmpty && a[i] == b[j]) ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var result = [Int?](repeating: nil, count: n)
        var i = 0, j = 0
        while i < n, j < m {
            if !a[i].isEmpty, a[i] == b[j] { result[i] = j; i += 1; j += 1 }
            else if table[i + 1][j] >= table[i][j + 1] { i += 1 }
            else { j += 1 }
        }
        return result
    }

    /// Recognizes the printed words on a page image and matches them to the page's paragraphs.
    static func anchors(image: CGImage, chunks: [String]) -> PageAnchors {
        var printed: [(String, CGRect)] = []
        let request = VNRecognizeTextRequest { request, _ in
            for case let line as VNRecognizedTextObservation in request.results ?? [] {
                guard let candidate = line.topCandidates(1).first else { continue }
                let string = candidate.string
                for (word, offset) in words(in: string) {
                    let start = String.Index(utf16Offset: offset, in: string)
                    let end = String.Index(utf16Offset: offset + (word as NSString).length, in: string)
                    guard let box = try? candidate.boundingBox(for: start..<end)?.boundingBox else { continue }
                    // Vision's origin is bottom left; flip to top left.
                    printed.append((word, CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)))
                }
            }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])

        var textWords: [String] = []
        var starts: [Int] = []
        for chunk in chunks {
            starts.append(textWords.count)
            textWords += FigureMarkup.token(in: chunk) == nil ? words(in: chunk).map(\.word) : []
        }
        let matches = align(text: textWords, printed: printed.map(\.0))
        let boxes: [[Float]?] = matches.map { m in
            m.map { let r = printed[$0].1; return [Float(r.minX), Float(r.minY), Float(r.width), Float(r.height)] }
        }
        return PageAnchors(boxes: boxes, chunkStarts: starts)
    }
}

/// Page images of a scanned PDF, rendered off the main thread, one at a time, with one open document per book.
/// A render asked for by a view that has gone away (a fast flick through the filmstrip) is skipped.
actor ScanRenderer {
    static let shared = ScanRenderer()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        // Large pages are a few MB each; small filmstrip frames almost nothing.
        c.totalCostLimit = 60_000_000
        return c
    }()
    private var documents: [URL: PDFDocument] = [:]

    func image(url: URL, page: Int, maxDimension: CGFloat = 1400) -> UIImage? {
        let key = "\(url.path)#\(page)#\(Int(maxDimension))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard !Task.isCancelled else { return nil }
        if documents[url] == nil {
            if documents.count > 2 { documents.removeAll() }
            documents[url] = PDFDocument(url: url)
        }
        guard let pdfPage = documents[url]?.page(at: page),
              let image = PDFPageRenderer.image(for: pdfPage, maxDimension: maxDimension) else { return nil }
        cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
        return image
    }
}
