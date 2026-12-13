import Foundation

/// A book's ISBN, read on the phone from what the book already holds: an EPUB's package identifiers, or the
/// copyright page of a scanned book's converted text. Only numbers that pass the ISBN check are kept.
enum ISBNFinder {
    /// The ISBN in an EPUB's package (dc:identifier), if any. ISBN-13 is preferred.
    static func epubISBN(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), let zip = ZipArchive(data: data),
              let container = zip.extract("META-INF/container.xml"),
              let opfPath = ContainerParser.rootfile(in: container),
              let opf = zip.extract(opfPath) else { return nil }
        return best(identifiers(inOPF: opf).compactMap(normalized))
    }

    /// The ISBN printed in a scanned book's first pages ("ISBN 978-0-14-044417-4"), if any.
    static func inText(_ pages: [String]) -> String? {
        let pattern = try! NSRegularExpression(pattern: "ISBN(?:-1[03])?[^0-9]{0,6}([0-9][0-9\\- ]{8,16}[0-9Xx])",
                                               options: .caseInsensitive)
        var found: [String] = []
        for text in pages {
            let range = NSRange(text.startIndex..., in: text)
            for match in pattern.matches(in: text, range: range) {
                if let r = Range(match.range(at: 1), in: text), let isbn = normalized(String(text[r])) { found.append(isbn) }
            }
        }
        return best(found)
    }

    /// Digits only (and a final X), if they make a valid ISBN-10 or ISBN-13.
    static func normalized(_ raw: String) -> String? {
        var s = raw.uppercased()
        if let r = s.range(of: "ISBN") { s = String(s[r.upperBound...]) }
        let kept = String(s.filter { $0.isNumber || $0 == "X" })
        return isValid(kept) ? kept : nil
    }

    static func isValid(_ s: String) -> Bool {
        let chars = Array(s)
        if chars.count == 13, chars.allSatisfy(\.isNumber), s.hasPrefix("978") || s.hasPrefix("979") {
            let sum = chars.enumerated().reduce(0) { $0 + Int(String($1.element))! * ($1.offset % 2 == 0 ? 1 : 3) }
            return sum % 10 == 0
        }
        if chars.count == 10, chars.dropLast().allSatisfy(\.isNumber), chars.last!.isNumber || chars.last == "X" {
            var sum = 0
            for (i, c) in chars.enumerated() { sum += (10 - i) * (c == "X" ? 10 : Int(String(c))!) }
            return sum % 11 == 0
        }
        return false
    }

    private static func best(_ list: [String]) -> String? {
        list.first { $0.count == 13 } ?? list.first
    }

    static func identifiers(inOPF data: Data) -> [String] {
        final class Reader: NSObject, XMLParserDelegate {
            var found: [String] = []
            var text = ""
            var inside = false
            func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                        attributes: [String: String] = [:]) {
                if name == "dc:identifier" || name.hasSuffix(":identifier") || name == "identifier" { inside = true; text = "" }
            }
            func parser(_ p: XMLParser, foundCharacters s: String) { if inside { text += s } }
            func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
                if inside, name == "dc:identifier" || name.hasSuffix(":identifier") || name == "identifier" {
                    inside = false
                    found.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        return reader.found
    }
}
