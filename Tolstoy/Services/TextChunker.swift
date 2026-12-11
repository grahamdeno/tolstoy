import Foundation

/// Splits page text into paragraph-sized chunks for reading and speaking.
enum TextChunker {
    static let maxChunkLength = 1200

    static func chunks(from text: String) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let paragraphs = normalized
            .components(separatedBy: "\n\n")
            .map { $0.replacingOccurrences(of: "\n", with: " ") }
            .map { collapseSpaces($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        // A picture token is always one chunk, however long its caption.
        return paragraphs.flatMap { FigureMarkup.token(in: $0) != nil ? [$0] : split($0) }
    }

    private static func collapseSpaces(_ s: String) -> String {
        s.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// Splits a long paragraph at sentence ends so each chunk stays under the limit.
    static func split(_ paragraph: String) -> [String] {
        guard paragraph.count > maxChunkLength else { return [paragraph] }

        // Split after . ! ? (optionally followed by a closing quote or bracket) and whitespace.
        // Any single sentence still over the limit is split at word boundaries.
        let sentences = sentenceSplit(paragraph).flatMap { wordSplit($0) }

        var result: [String] = []
        var current = ""
        for sentence in sentences {
            if current.isEmpty {
                current = sentence
            } else if current.count + 1 + sentence.count <= maxChunkLength {
                current += " " + sentence
            } else {
                result.append(current)
                current = sentence
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static let sentenceEnd = try! NSRegularExpression(pattern: #"(?<=[.!?]["'”’)\]]?)\s+"#)

    static func sentenceSplit(_ text: String) -> [String] {
        let ns = text as NSString
        var pieces: [String] = []
        var start = 0
        for match in sentenceEnd.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            pieces.append(ns.substring(with: NSRange(location: start, length: match.range.location - start)))
            start = match.range.location + match.range.length
        }
        pieces.append(ns.substring(from: start))
        return pieces.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func wordSplit(_ sentence: String) -> [String] {
        guard sentence.count > maxChunkLength else { return [sentence] }
        var result: [String] = []
        var current = ""
        for word in sentence.split(separator: " ") {
            if current.isEmpty {
                current = String(word)
            } else if current.count + 1 + word.count <= maxChunkLength {
                current += " " + word
            } else {
                result.append(current)
                current = String(word)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
