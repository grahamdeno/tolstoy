import SwiftUI

/// Rubrication (0.70.0, Graham chose it 2026-12-20): oxblood only where a printer would use red ink. In the reader
/// that's a chapter's heading, the raised initial of its first paragraph and the sentence being read (oxblood with a
/// gold underline, in place of a coloured box).
enum Rubric: Equatable {
    case none, heading, initial
}

enum Rubrication {
    /// A chunk that reads as a heading: short, with a letter or numeral, and not ending like a sentence.
    static func isHeading(_ chunk: String) -> Bool {
        let text = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 80, !text.contains("\n") else { return false }
        guard text.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { return false }
        if text.hasSuffix("...") || text.hasSuffix("…") { return false }
        if let last = text.last, ".,;:!?\"”’".contains(last), text.split(separator: " ").count > 4 { return false }
        return true
    }

    /// For the first page of a chapter: its leading headings (at most two) and the first prose paragraph after them,
    /// which takes the raised initial when it opens with a letter.
    static func marks(for chunks: [String], isFigure: (String) -> Bool = { _ in false }) -> [Int: Rubric] {
        var result: [Int: Rubric] = [:]
        var i = 0
        while i < chunks.count, i < 2, !isFigure(chunks[i]), isHeading(chunks[i]) {
            result[i] = .heading
            i += 1
        }
        while i < chunks.count, isFigure(chunks[i]) { i += 1 }
        if i < chunks.count, chunks[i].count >= 60,
           let first = chunks[i].trimmingCharacters(in: .whitespacesAndNewlines).first, first.isLetter {
            result[i] = .initial
        }
        return result
    }
}

extension ReadAlong {
    /// The reader's paragraph text: the raised initial (when given a size) and the sentence being read, in the
    /// rubric colour with a gold underline.
    static func rubricated(_ text: String, current: NSRange?, red: Color, gold: Color,
                           initialSize: CGFloat? = nil) -> AttributedString {
        var result = AttributedString(text)
        if let initialSize {
            let chars = result.characters
            if let start = chars.indices.first(where: { !chars[$0].isWhitespace }) {
                let end = chars.index(after: start)
                result[start..<end].font = .system(size: initialSize, weight: .semibold, design: .serif)
                result[start..<end].foregroundColor = red
            }
        }
        guard let current, let range = Range(current, in: text),
              let lower = AttributedString.Index(range.lowerBound, within: result),
              let upper = AttributedString.Index(range.upperBound, within: result) else { return result }
        result[lower..<upper].foregroundColor = red
        result[lower..<upper].underlineStyle = Text.LineStyle(pattern: .solid, color: gold)
        return result
    }
}
