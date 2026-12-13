import CoreGraphics
import Foundation
import Observation
import UIKit
import Vision

/// Reading a scanned page on the iPhone itself (Apple's Vision), free and private: the text, each word's place on the
/// page (so the spoken word can glow on the print), and how sure it was. Running page headers and page numbers are
/// dropped and words split across lines are joined. Claude stays the upgrade for old or messy scans.
enum OnDeviceReader {
    struct Line {
        var words: [(String, CGRect)]
        var box: CGRect
        var confidence: Float
    }

    struct Page {
        var text: String
        var anchors: PageAnchors
        var confidence: Double
        /// Short lines at the very top and bottom, kept to spot running heads on the next pages.
        var edges: [String]
    }

    /// Recognizes the lines on a page, top to bottom, with each word's box (origin top left, 0 to 1).
    static func lines(in image: CGImage) -> [Line]? {
        var found: [Line] = []
        let request = VNRecognizeTextRequest { request, _ in
            for case let observation as VNRecognizedTextObservation in request.results ?? [] {
                guard let candidate = observation.topCandidates(1).first else { continue }
                let string = candidate.string
                var words: [(String, CGRect)] = []
                for (word, offset) in Anchoring.words(in: string) {
                    let start = String.Index(utf16Offset: offset, in: string)
                    let end = String.Index(utf16Offset: offset + (word as NSString).length, in: string)
                    guard let box = try? candidate.boundingBox(for: start..<end)?.boundingBox else { continue }
                    words.append((word, CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)))
                }
                let b = observation.boundingBox
                found.append(Line(words: words, box: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height),
                                  confidence: candidate.confidence))
            }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        // A failed read is nil, never an empty page (an empty page would be saved as read).
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) } catch { return nil }
        return found.sorted { $0.box.minY < $1.box.minY }
    }

    static func normalizedEdge(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter }
    }

    /// A running head or page number: a short line in the top or bottom 8 percent that is only a number, or that
    /// repeats one of the last pages' edge lines (ignoring numbers).
    static func isRunningEdge(_ line: Line, recentEdges: Set<String>) -> Bool {
        guard line.box.minY < 0.08 || line.box.maxY > 0.92 else { return false }
        let text = line.words.map(\.0).joined(separator: " ")
        guard text.count <= 60 else { return false }
        let letters = normalizedEdge(text)
        if letters.isEmpty { return true }   // a page number
        if ["i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x", "xi", "xii"].contains(letters) { return true }
        return recentEdges.contains(letters)
    }

    /// Builds the page's text: paragraphs where there's a gap or a short line ending a sentence; words split by a
    /// line-end hyphen joined. Every word keeps its box, in the same order as the text.
    static func page(from lines: [Line], recentEdges: Set<String>) -> Page {
        let edges = lines.filter { $0.box.minY < 0.08 || $0.box.maxY > 0.92 }
            .map { normalizedEdge($0.words.map(\.0).joined(separator: " ")) }.filter { !$0.isEmpty }
        let body = lines.filter { !isRunningEdge($0, recentEdges: recentEdges) && !$0.words.isEmpty }
        // No body text (a blank page, or one the iPhone couldn't make out): flagged as hard to read, so Claude is offered.
        // A truly blank page (nothing found at all) is fine; one with only a header or number is flagged.
        guard !body.isEmpty else { return Page(text: "", anchors: PageAnchors(boxes: [], chunkStarts: []), confidence: lines.isEmpty ? 1 : 0, edges: edges) }
        let heights = body.map(\.box.height).sorted()
        let lineHeight = heights[heights.count / 2]
        let widest = body.map(\.box.maxX).max() ?? 1
        let leftmost = body.map(\.box.minX).min() ?? 0

        var paragraphs: [[(String, CGRect)]] = [[]]
        var previous: Line?
        for line in body {
            if let prev = previous {
                let gap = line.box.minY - prev.box.maxY
                let lastWord = prev.words.last?.0 ?? ""
                let endsSentence = [".", "!", "?", "”", "\"", ":", "’"].contains(where: lastWord.hasSuffix)
                let shortLine = prev.box.maxX < widest - 0.12
                let indented = line.box.minX > leftmost + 0.03
                if gap > lineHeight * 0.9 || (endsSentence && (shortLine || indented)) { paragraphs.append([]) }
            }
            var words = line.words
            // "con-" at a line end followed by "versation": one word.
            if var last = paragraphs[paragraphs.count - 1].last, last.0.hasSuffix("-"), last.0.count > 2,
               let first = words.first, first.0.first?.isLowercase == true {
                last.0 = String(last.0.dropLast()) + first.0
                last.1 = last.1.union(first.1)
                paragraphs[paragraphs.count - 1][paragraphs[paragraphs.count - 1].count - 1] = last
                words.removeFirst()
            }
            paragraphs[paragraphs.count - 1].append(contentsOf: words)
            previous = line
        }
        let kept = paragraphs.filter { !$0.isEmpty }
        let text = kept.map { $0.map(\.0).joined(separator: " ") }.joined(separator: "\n\n")
        let all = kept.flatMap { $0 }
        let boxes: [[Float]?] = all.map { [Float($0.1.minX), Float($0.1.minY), Float($0.1.width), Float($0.1.height)] }
        var starts: [Int] = []
        var count = 0
        for chunk in TextChunker.chunks(from: text) {
            starts.append(count)
            count += Anchoring.words(in: chunk).count
        }
        let confidence = Double(body.map(\.confidence).reduce(0, +)) / Double(body.count)
        return Page(text: text, anchors: PageAnchors(boxes: boxes, chunkStarts: starts), confidence: confidence, edges: edges)
    }

    /// Below this, a page is flagged as hard to read (worth converting with Claude).
    static let unsureBelow = 0.6
}

/// Which pages were read on the iPhone, and which of those it was unsure of. Stored per book in `onphone.json`.
struct OnPhonePages: Codable, Equatable {
    var read: Set<Int> = []
    var unsure: Set<Int> = []
}

/// Reads books' scanned pages on the iPhone, one page at a time, in the background, a book at a time in order.
/// Pages that already have text (from Claude) are never touched.
@MainActor
@Observable
final class OnDeviceQueue {
    private struct Job {
        var bookID: UUID
        var pages: ClosedRange<Int>?
        var then: (@MainActor () -> Void)?
    }

    private(set) var activeBookID: UUID?
    private(set) var done = 0
    private(set) var total = 0
    private var jobs: [Job] = []
    private var task: Task<Void, Never>?
    private let library: Library

    init(library: Library) { self.library = library }

    func isReading(_ bookID: UUID) -> Bool { activeBookID == bookID || jobs.contains { $0.bookID == bookID } }

    /// Reads every page without text, or only `pages` (a chapter the narrator is about to read). A chapter asked
    /// for while another book is reading goes to the front of the line.
    func read(bookID: UUID, pages: ClosedRange<Int>? = nil, then: (@MainActor () -> Void)? = nil) {
        guard library.book(id: bookID) != nil, !library.isEPUB(bookID), library.audioInfo(for: bookID) == nil else { return }
        let job = Job(bookID: bookID, pages: pages, then: then)
        if pages != nil { jobs.insert(job, at: 0) } else if !isReading(bookID) { jobs.append(job) } else { return }
        if task == nil { next() }
    }

    func stop(bookID: UUID) {
        let dropped = jobs.filter { $0.bookID == bookID }
        jobs.removeAll { $0.bookID == bookID }
        dropped.forEach { $0.then?() }
        if activeBookID == bookID { task?.cancel() }
    }

    private func next() {
        guard !jobs.isEmpty else { activeBookID = nil; task = nil; return }
        let job = jobs.removeFirst()
        guard let book = library.book(id: job.bookID) else { next(); return }
        let todo = book.pages.filter { $0.text == nil && (job.pages?.contains($0.index) ?? true) }.map(\.index)
        guard !todo.isEmpty else { job.then?(); next(); return }
        activeBookID = job.bookID
        done = 0
        total = todo.count
        let url = library.pdfURL(for: job.bookID)
        task = Task { [weak self] in
            var recent: [Set<String>] = []
            for index in todo {
                if Task.isCancelled { break }
                let edges = recent.suffix(3).reduce(into: Set<String>()) { $0.formUnion($1) }
                let image = await ScanRenderer.shared.image(url: url, page: index, maxDimension: 2000)
                let result = await Task.detached(priority: .utility) {
                    image?.cgImage.flatMap { OnDeviceReader.lines(in: $0) }.map { OnDeviceReader.page(from: $0, recentEdges: edges) }
                }.value
                guard let self else { return }
                guard let result else { continue }
                recent.append(Set(result.edges))
                self.library.savePageReadOnPhone(bookID: job.bookID, index: index, page: result)
                self.done += 1
            }
            guard let self else { return }
            self.task = nil
            job.then?()   // also when stopped, so whoever is waiting can say what happened
            self.next()
        }
    }
}
