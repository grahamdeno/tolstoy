import Foundation

/// Shorter forms of titles and chapter names for tight places (0.69.1). Display only; stored names never change.
enum TitleText {
    /// The part before a subtitle: "Thus Spake Zarathustra: A Book for All and None" → "Thus Spake Zarathustra".
    /// Kept whole when the part before the colon would be very short ("I: Robot" stays).
    static func main(_ title: String) -> String {
        guard let colon = title.firstIndex(of: ":") else { return title }
        let head = title[..<colon].trimmingCharacters(in: .whitespaces)
        return head.count >= 4 ? head : title
    }

    /// A chapter name without the track number in front: "00 - Zarathustra's Prologue", "03. The Gift",
    /// "Track 3: Morning" → the name. A name that is only a number is kept.
    static func chapter(_ name: String) -> String {
        let pattern = #"^\s*(?:track|chapter|part|ch\.?)?\s*\d{1,4}\s*(?:[-–—.:_)]\s*|\s+(?=\D))"#
        guard let range = name.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return name }
        let rest = name[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? name : rest
    }
}
