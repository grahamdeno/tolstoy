import Foundation

enum EPUBError: LocalizedError, Equatable {
    case notEPUB
    case copyProtected
    case noText

    var errorDescription: String? {
        switch self {
        case .notEPUB: return "That file couldn't be opened as an EPUB."
        case .copyProtected: return "That EPUB is copy-protected (DRM), so it can't be opened here."
        case .noText: return "That EPUB has no readable text."
        }
    }
}

/// Reads an EPUB into chapters of plain text, with pictures as `[[figure:id|caption]]` tokens.
/// EPUBs already contain their text, so nothing is sent to Claude and nothing costs anything.
enum EPUBReader {
    struct Content {
        var title: String?
        var chapters: [String]
        var cover: Data?
    }

    /// Font-obfuscation methods some EPUBs use for embedded fonts. These are not DRM.
    /// Matched by ending, without the scheme: they are identifiers, never fetched.
    static let allowedEncryption: [String] = [
        "www.idpf.org/2008/embedding",
        "ns.adobe.com/pdf/enc#RC",
    ]

    /// - Parameter saveImage: stores a picture and returns its figure id, or nil if it couldn't be saved.
    static func read(_ data: Data, saveImage: @escaping (Data) -> String?) throws -> Content {
        guard let zip = ZipArchive(data: data),
              let containerData = zip.extract("META-INF/container.xml"),
              let opfPath = ContainerParser.rootfile(in: containerData),
              let opfData = zip.extract(opfPath) else { throw EPUBError.notEPUB }

        if zip.contains("META-INF/rights.xml") { throw EPUBError.copyProtected }
        if let encryption = zip.extract("META-INF/encryption.xml"),
           !encryptionIsOnlyFonts(encryption) { throw EPUBError.copyProtected }

        let opf = OPFParser.parse(opfData)
        let opfDir = (opfPath as NSString).deletingLastPathComponent

        let coverHref = opf.coverHref.map { resolve($0, from: opfDir) }
        let cover = coverHref.flatMap { zip.extract($0) }

        var chapters: [String] = []
        for idref in opf.spine {
            guard let item = opf.manifest[idref], item.isDocument else { continue }
            let path = resolve(item.href, from: opfDir)
            guard let xhtml = zip.extract(path) else { continue }
            let chapterDir = (path as NSString).deletingLastPathComponent
            let text = XHTMLText.extract(xhtml) { src, alt in
                let imagePath = resolve(src, from: chapterDir)
                guard imagePath != coverHref,
                      !imagePath.lowercased().hasSuffix(".svg"),
                      let imageData = zip.extract(imagePath),
                      let id = saveImage(imageData) else { return nil }
                return "\n\n[[figure:\(id)|\(cleanCaption(alt))]]\n\n"
            }
            let tidy = text
                .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #" *\n *"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !tidy.isEmpty { chapters.append(tidy) }
        }
        guard !chapters.isEmpty else { throw EPUBError.noText }
        return Content(title: opf.title, chapters: chapters, cover: cover)
    }

    static func encryptionIsOnlyFonts(_ xml: Data) -> Bool {
        let text = String(decoding: xml, as: UTF8.self)
        let regex = try! NSRegularExpression(pattern: #"Algorithm\s*=\s*"([^"]+)""#)
        let ns = text as NSString
        let algorithms = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
        // EncryptionMethod algorithms other than font obfuscation mean the content itself is locked.
        let methods = algorithms.filter { !$0.contains("xmldsig") }
        return methods.allSatisfy { method in allowedEncryption.contains { method.hasSuffix($0) } }
    }

    /// Joins an href to the folder it is relative to, dropping any #fragment and resolving "..".
    static func resolve(_ href: String, from base: String) -> String {
        var path = href.components(separatedBy: "#")[0]
        path = path.removingPercentEncoding ?? path
        var parts: [String] = path.hasPrefix("/") ? [] : base.split(separator: "/").map(String.init)
        for part in path.split(separator: "/").map(String.init) {
            switch part {
            case ".", "": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return parts.joined(separator: "/")
    }

    static func cleanCaption(_ text: String) -> String {
        text.replacingOccurrences(of: "]]", with: "")
            .replacingOccurrences(of: "|", with: "/")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: container.xml

private final class ContainerParser: NSObject, XMLParserDelegate {
    private var path: String?

    static func rootfile(in data: Data) -> String? {
        let delegate = ContainerParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        parser.parse()
        return delegate.path
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if path == nil, localName(name) == "rootfile", let p = attributes["full-path"] { path = p }
    }
}

private func localName(_ name: String) -> String {
    name.split(separator: ":").last.map(String.init)?.lowercased() ?? name.lowercased()
}

// MARK: package (.opf)

struct OPFParser {
    struct Item {
        var href: String
        var mediaType: String
        var properties: String

        var isDocument: Bool {
            mediaType.contains("xhtml") || mediaType.contains("html") || mediaType.contains("dtbook")
        }
    }

    var title: String?
    var manifest: [String: Item] = [:]
    var spine: [String] = []
    var coverID: String?

    var coverHref: String? {
        if let item = manifest.values.first(where: { $0.properties.split(separator: " ").contains("cover-image") }) {
            return item.href
        }
        if let coverID, let item = manifest[coverID], item.mediaType.hasPrefix("image/") { return item.href }
        return nil
    }

    static func parse(_ data: Data) -> OPFParser {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        parser.parse()
        return delegate.result
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var result = OPFParser()
        private var inTitle = false
        private var titleText = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            switch localName(name) {
            case "title" where result.title == nil:
                inTitle = true
                titleText = ""
            case "item":
                if let id = attributes["id"], let href = attributes["href"] {
                    result.manifest[id] = Item(href: href, mediaType: attributes["media-type"] ?? "",
                                               properties: attributes["properties"] ?? "")
                }
            case "itemref":
                if let idref = attributes["idref"], attributes["linear"] != "no" { result.spine.append(idref) }
            case "meta":
                if attributes["name"] == "cover", let content = attributes["content"] { result.coverID = content }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inTitle { titleText += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if inTitle, localName(name) == "title" {
                inTitle = false
                let t = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { result.title = t }
            }
        }
    }
}

// MARK: chapter XHTML → text

enum XHTMLText {
    static let blocks: Set<String> = [
        "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "section", "article",
        "header", "footer", "figcaption", "pre", "dt", "dd", "tr", "table", "ul", "ol", "aside", "hr",
    ]
    static let skipped: Set<String> = ["head", "script", "style", "title", "nav"]

    /// `image(src, alt)` returns the text to put where a picture was, or nil to leave it out.
    static func extract(_ data: Data, image: @escaping (String, String) -> String?) -> String {
        let prepared = prepare(String(decoding: data, as: UTF8.self))
        let delegate = Delegate(image: image)
        let parser = XMLParser(data: Data(prepared.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        if parser.parse() { return delegate.output }
        return fallback(prepared, image: image)
    }

    /// Drops the DOCTYPE and turns HTML-only named entities into characters, so XMLParser accepts the file.
    static func prepare(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"<!DOCTYPE[^>]*>"#, with: "", options: [.regularExpression, .caseInsensitive])
        let entities: [String: String] = [
            "nbsp": " ", "ensp": " ", "emsp": " ", "thinsp": " ", "shy": "", "mdash": "—", "ndash": "–",
            "hellip": "…", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»",
            "copy": "©", "reg": "®", "trade": "™", "deg": "°", "middot": "·", "bull": "•", "eacute": "é",
            "egrave": "è", "aacute": "á", "agrave": "à", "iacute": "í", "oacute": "ó", "uacute": "ú", "ntilde": "ñ",
            "ccedil": "ç", "uuml": "ü", "ouml": "ö", "auml": "ä", "szlig": "ß", "aelig": "æ", "oelig": "œ",
            "dagger": "†", "sect": "§", "para": "¶", "times": "×", "frac12": "½", "frac14": "¼", "frac34": "¾",
        ]
        let regex = try! NSRegularExpression(pattern: "&([a-zA-Z][a-zA-Z0-9]*);")
        let ns = s as NSString
        var out = ""
        var cursor = 0
        for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let name = ns.substring(with: m.range(at: 1))
            if ["amp", "lt", "gt", "quot", "apos"].contains(name) {
                out += ns.substring(with: m.range)
            } else {
                out += entities[name] ?? ""
            }
            cursor = m.range.location + m.range.length
        }
        out += ns.substring(from: cursor)
        s = out
        return s
    }

    /// For files XMLParser still refuses: a plain tag strip that keeps paragraph breaks.
    static func fallback(_ html: String, image: (String, String) -> String?) -> String {
        var s = html.replacingOccurrences(of: #"(?is)<(head|script|style)[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
        let imgRegex = try! NSRegularExpression(pattern: #"(?i)<img\b[^>]*>"#)
        let ns = s as NSString
        var out = ""
        var cursor = 0
        for m in imgRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let tag = ns.substring(with: m.range)
            if let src = attribute("src", in: tag) {
                out += image(src, attribute("alt", in: tag) ?? "") ?? ""
            }
            cursor = m.range.location + m.range.length
        }
        out += ns.substring(from: cursor)
        s = out
        s = s.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)</(p|div|h[1-6]|li|blockquote|tr)>"#, with: "\n\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let regex = try! NSRegularExpression(pattern: "(?i)\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']")
        let ns = tag as NSString
        guard let m = regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        let image: (String, String) -> String?
        var output = ""
        private var skipDepth = 0

        init(image: @escaping (String, String) -> String?) { self.image = image }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            let tag = localName(name)
            if XHTMLText.skipped.contains(tag) { skipDepth += 1; return }
            guard skipDepth == 0 else { return }
            if XHTMLText.blocks.contains(tag) { output += "\n\n" }
            switch tag {
            case "br":
                output += "\n"
            case "img":
                if let src = attributes["src"], let text = image(src, attributes["alt"] ?? "") { output += text }
            case "image":
                if let src = attributes["xlink:href"] ?? attributes["href"], let text = image(src, "") { output += text }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let tag = localName(name)
            if XHTMLText.skipped.contains(tag) { skipDepth = max(0, skipDepth - 1); return }
            guard skipDepth == 0 else { return }
            if XHTMLText.blocks.contains(tag) { output += "\n\n" }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard skipDepth == 0 else { return }
            output += string.replacingOccurrences(of: "\n", with: " ")
        }
    }
}
