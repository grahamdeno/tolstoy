import CoreGraphics
import Foundation

/// Pictures in page text.
///
/// Claude marks each picture in its transcription like this, on its own line:
///   [[FIGURE x=0.10 y=0.20 w=0.80 h=0.35 | Map of Moscow, 1812]]
/// (x, y = top-left corner; w, h = size; all fractions of the page image.)
///
/// After the app crops and saves the picture, the stored page text holds a token instead:
///   [[figure:<id>|Map of Moscow, 1812]]
/// The picture itself is a JPEG in the book's `figures` folder. Page text stays a plain string,
/// so books converted before pictures existed load unchanged.
enum FigureMarkup {
    struct Spec: Equatable {
        var rect: CGRect   // normalized, 0...1
        var caption: String
    }

    enum Segment: Equatable {
        case text(String)
        case figure(Spec)
    }

    private static let markerRegex = try! NSRegularExpression(
        pattern: #"\[\[FIGURE\s+x=([0-9]*\.?[0-9]+)\s+y=([0-9]*\.?[0-9]+)\s+w=([0-9]*\.?[0-9]+)\s+h=([0-9]*\.?[0-9]+)\s*(?:\|\s*(.*?))?\s*\]\]"#,
        options: [.caseInsensitive]
    )

    private static let tokenRegex = try! NSRegularExpression(
        pattern: #"^\[\[figure:([A-Za-z0-9-]+)\|(.*)\]\]$"#
    )

    private static let anyTokenRegex = try! NSRegularExpression(
        pattern: #"\[\[figure:[A-Za-z0-9-]+\|(.*?)\]\]"#
    )

    /// Splits Claude's raw transcription into text and picture markers, in reading order.
    static func parse(_ raw: String) -> [Segment] {
        let ns = raw as NSString
        var segments: [Segment] = []
        var cursor = 0
        for match in markerRegex.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            if match.range.location > cursor {
                segments.append(.text(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))))
            }
            func number(_ i: Int) -> CGFloat {
                CGFloat(Double(ns.substring(with: match.range(at: i))) ?? 0)
            }
            let captionRange = match.range(at: 5)
            let caption = captionRange.location == NSNotFound ? "" : ns.substring(with: captionRange)
            let rect = CGRect(x: number(1), y: number(2), width: number(3), height: number(4))
            segments.append(.figure(Spec(rect: rect, caption: clean(caption))))
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            segments.append(.text(ns.substring(from: cursor)))
        }
        return segments
    }

    /// Builds the stored page text. `ids[i]` is the saved picture's id for the i-th figure, or nil if it couldn't be saved.
    static func assemble(_ segments: [Segment], ids: [String?]) -> String {
        var out = ""
        var figureIndex = 0
        for segment in segments {
            switch segment {
            case .text(let t):
                out += t
            case .figure(let spec):
                let id = figureIndex < ids.count ? ids[figureIndex] : nil
                figureIndex += 1
                if let id {
                    out += "\n\n[[figure:\(id)|\(spec.caption)]]\n\n"
                } else if !spec.caption.isEmpty {
                    out += "\n\n[Figure: \(spec.caption)]\n\n"
                }
            }
        }
        return out
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The picture in a reading chunk, if the chunk is a picture.
    static func token(in chunk: String) -> (id: String, caption: String)? {
        let ns = chunk as NSString
        guard let m = tokenRegex.firstMatch(in: chunk, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)))
    }

    /// Ids of every picture token in a page's text.
    static func figureIDs(in text: String) -> [String] {
        let ns = text as NSString
        return idTokenRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
    }

    private static let idTokenRegex = try! NSRegularExpression(pattern: #"\[\[figure:([A-Za-z0-9-]+)\|"#)

    /// Text for sharing: pictures become "[Figure: caption]".
    static func plainText(_ text: String) -> String {
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for m in anyTokenRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let caption = ns.substring(with: m.range(at: 1))
            out += caption.isEmpty ? "[Figure]" : "[Figure: \(caption)]"
            cursor = m.range.location + m.range.length
        }
        out += ns.substring(from: cursor)
        return out
    }

    /// Pixel rectangle to crop, padded a little because Claude's positions are close but not exact.
    /// Returns nil for a box too small or outside the page.
    static func cropRect(normalized r: CGRect, imageSize: CGSize, padding: CGFloat = 0.02) -> CGRect? {
        let x0 = max(0, min(1, r.minX - padding))
        let y0 = max(0, min(1, r.minY - padding))
        let x1 = max(0, min(1, r.maxX + padding))
        let y1 = max(0, min(1, r.maxY + padding))
        guard x1 - x0 >= 0.05, y1 - y0 >= 0.05 else { return nil }
        return CGRect(
            x: (x0 * imageSize.width).rounded(.down),
            y: (y0 * imageSize.height).rounded(.down),
            width: ((x1 - x0) * imageSize.width).rounded(.down),
            height: ((y1 - y0) * imageSize.height).rounded(.down)
        )
    }

    private static func clean(_ caption: String) -> String {
        caption
            .replacingOccurrences(of: "]]", with: "")
            .replacingOccurrences(of: "|", with: "/")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
