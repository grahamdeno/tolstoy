import Foundation
import NaturalLanguage

/// Sentence boundaries in a paragraph, found on the phone. Offsets are UTF-16, like the read-along ranges.
enum Sentences {
    enum Target: Equatable {
        case within(Int)
        case nextParagraph
        case previousParagraph
    }

    static func starts(in text: String) -> [Int] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var starts: [Int] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            starts.append(NSRange(range, in: text).location)
            return true
        }
        return starts.isEmpty ? [0] : starts
    }

    /// Where moving `delta` sentences from `offset` lands: a sentence in this paragraph, or past either end.
    static func target(in text: String, at offset: Int, moving delta: Int) -> Target {
        let starts = starts(in: text)
        let current = starts.lastIndex { $0 <= offset } ?? 0
        let goal = current + delta
        if goal >= starts.count { return .nextParagraph }
        if goal < 0 { return .previousParagraph }
        return .within(starts[goal])
    }
}
