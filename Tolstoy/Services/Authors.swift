import AVFoundation
import Foundation
import PDFKit

/// Who wrote each book, read on the phone from the book's own file (an EPUB's package, an audiobook's tags, a PDF's
/// document info) or typed by the reader. Kept in `Books/authors.json`; "" means looked and found none.
enum AuthorFinder {
    /// The author named inside a book's stored file, if any. Runs off the main thread.
    static func find(folder: URL) async -> String? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        if let epub = files.first(where: { $0.lastPathComponent == "source.epub" }) { return epubAuthor(epub) }
        if let audio = files.first(where: { $0.lastPathComponent.hasPrefix("source.") || $0.lastPathComponent.hasPrefix("part-") }),
           AudiobookReader.extensions.contains(audio.pathExtension.lowercased()) {
            return await audioAuthor(audio)
        }
        if let pdf = files.first(where: { $0.lastPathComponent == "source.pdf" }) {
            return clean(PDFDocument(url: pdf)?.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String)
        }
        return nil
    }

    static func epubAuthor(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), let zip = ZipArchive(data: data),
              let container = zip.extract("META-INF/container.xml"),
              let opfPath = ContainerParser.rootfile(in: container),
              let opf = zip.extract(opfPath) else { return nil }
        return creators(inOPF: opf)
    }

    /// The book's author from an EPUB package's dc:creator entries (translators and editors skipped).
    static func creators(inOPF data: Data) -> String? {
        final class Reader: NSObject, XMLParserDelegate {
            var found: [(name: String, author: Bool)] = []
            var text = ""
            var inCreator = false
            var role: String?
            func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                        attributes: [String: String] = [:]) {
                if name == "dc:creator" || name.hasSuffix(":creator") || name == "creator" {
                    inCreator = true; text = ""
                    role = attributes.first { $0.key.hasSuffix("role") }?.value
                }
            }
            func parser(_ p: XMLParser, foundCharacters s: String) { if inCreator { text += s } }
            func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
                if inCreator, name == "dc:creator" || name.hasSuffix(":creator") || name == "creator" {
                    inCreator = false
                    if let c = AuthorFinder.clean(text) { found.append((c, role == nil || role == "aut")) }
                }
            }
        }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        // The author, not a translator or editor: the first entry marked as author, else the first entry.
        return (reader.found.first { $0.author } ?? reader.found.first)?.name
    }

    static func audioAuthor(_ url: URL) async -> String? {
        let asset = AVURLAsset(url: url)
        let common = (try? await asset.load(.commonMetadata)) ?? []
        for id in [AVMetadataIdentifier.commonIdentifierAuthor, .commonIdentifierArtist, .commonIdentifierCreator] {
            if let item = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: id).first,
               let value = clean(try? await item.load(.stringValue)) { return value }
        }
        return nil
    }

    /// Trimmed, one line, not too long; "Unknown" and the like count as none. A "Surname, First" form is turned round.
    static func clean(_ raw: String?) -> String? {
        guard var s = raw?.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces), !s.isEmpty
        else { return nil }
        if ["unknown", "anonymous", "author", "various"].contains(s.lowercased()) { return nil }
        let parts = s.components(separatedBy: ", ")
        if parts.count == 2, !parts[1].contains(" "), !parts[0].contains(" ") { s = parts[1] + " " + parts[0] }
        return String(s.prefix(80))
    }
}
