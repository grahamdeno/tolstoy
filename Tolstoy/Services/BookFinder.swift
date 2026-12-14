import Foundation
import UIKit

/// Finds free, public-domain editions of a book: an EPUB from Project Gutenberg, or an audiobook from LibriVox.
/// Only when the reader taps Search, and only the words in the search box are sent, to those two sites. No Claude
/// key, no account, nothing about the reader's library. Downloads come straight from them.
/// The second file (after ClaudeTranscriber.swift) allowed to touch the network; the privacy guard checks its hosts.
enum BookFinder {
    struct Found: Identifiable, Hashable {
        enum Kind: Hashable { case epub, audiobook }
        var id: String
        var kind: Kind
        var title: String
        var author: String
        var seconds: Int?
        var download: URL
    }

    enum FinderError: LocalizedError {
        case unreachable, badReply
        var errorDescription: String? {
            switch self {
            case .unreachable: return "Couldn't reach the site. Check your connection and try again."
            case .badReply: return "The site sent back something Tolstoy couldn't read."
            }
        }
    }

    private static let agent = "Tolstoy (iPhone app; a reader's own search)"

    /// Keeps nothing: no cookies, no cache, no stored credentials from these sites.
    private static let session = URLSession(configuration: .ephemeral)

    /// Downloads come only from these sites (and their own subdomains, such as the Internet Archive's storage
    /// servers that LibriVox's zips are on), over https, including after a redirect.
    static func isAllowedDownload(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return ["gutenberg.org", "archive.org"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request) else { throw FinderError.unreachable }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FinderError.badReply }
        return data
    }

    // MARK: Project Gutenberg (OPDS search; its XML feeds are due to be retired in 2027)

    static func gutenberg(_ query: String) async throws -> [Found] {
        var parts = URLComponents(string: "https://www.gutenberg.org/ebooks/search.opds/")!
        parts.queryItems = [URLQueryItem(name: "query", value: query)]
        let data = try await get(parts.url!)
        return OPDSEntries.parse(data).compactMap { entry -> Found? in
            guard let number = entry.links.lazy.compactMap(Self.gutenbergNumber).first else { return nil }
            return Found(id: "pg\(number)", kind: .epub, title: entry.title, author: entry.author, seconds: nil,
                         download: URL(string: "https://www.gutenberg.org/ebooks/\(number).epub3.images")!)
        }
        .reduce(into: [Found]()) { list, item in if !list.contains(where: { $0.id == item.id }) { list.append(item) } }
    }

    static func gutenbergNumber(in link: String) -> Int? {
        guard let range = link.range(of: #"/ebooks/(\d+)"#, options: .regularExpression) else { return nil }
        return Int(link[range].dropFirst("/ebooks/".count))
    }

    // MARK: LibriVox (its own API; each book's audio is one zip, hosted at the Internet Archive)

    private struct LibriVoxReply: Decodable {
        struct Book: Decodable {
            struct Author: Decodable { var first_name: String?; var last_name: String? }
            var id: String
            var title: String
            var authors: [Author]?
            var url_zip_file: String?
            var totaltimesecs: Int?
        }
        var books: [Book]?
    }

    static func librivox(_ query: String) async throws -> [Found] {
        var parts = URLComponents(string: "https://librivox.org/api/feed/audiobooks/")!
        parts.queryItems = [URLQueryItem(name: "title", value: query), URLQueryItem(name: "format", value: "json"),
                            URLQueryItem(name: "limit", value: "20"),
                            URLQueryItem(name: "fields", value: "{id,title,authors,url_zip_file,totaltimesecs}")]
        let data = try await get(parts.url!)
        // No match comes back as {"error": ...}, which is simply no results.
        let reply = (try? JSONDecoder().decode(LibriVoxReply.self, from: data))?.books ?? []
        return reply.compactMap { book in
            guard let zip = book.url_zip_file.flatMap(URL.init(string:)), zip.scheme == "https" || zip.scheme == "http" else { return nil }
            let author = (book.authors ?? []).map { [$0.first_name, $0.last_name].compactMap { $0 }.joined(separator: " ") }
                .joined(separator: ", ")
            var secure = URLComponents(url: zip, resolvingAgainstBaseURL: false)
            secure?.scheme = "https"
            return Found(id: "lv\(book.id)", kind: .audiobook, title: book.title, author: author,
                         seconds: book.totaltimesecs, download: secure?.url ?? zip)
        }
    }

    // MARK: Download

    /// Downloads a found edition into its own temporary folder, named by its title so the importer titles it well.
    /// Cancelling the calling task cancels the download.
    static func download(_ found: Found, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        guard isAllowedDownload(found.download) else { throw FinderError.badReply }
        var request = URLRequest(url: found.download)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await session.download(for: request, delegate: Watcher(progress))
        guard (response as? HTTPURLResponse)?.statusCode == 200, isAllowedDownload(response.url) else {
            try? FileManager.default.removeItem(at: temp)
            throw FinderError.badReply
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("found-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let named = folder.appendingPathComponent("\(FileNames.safe(found.title)).\(found.kind == .epub ? "epub" : "zip")")
        try FileManager.default.moveItem(at: temp, to: named)
        return named
    }

    /// Removes a download's own temporary folder, and never anything else.
    static func removeDownload(_ file: URL) {
        let folder = file.deletingLastPathComponent().standardizedFileURL
        guard folder.lastPathComponent.hasPrefix("found-"),
              folder.deletingLastPathComponent().standardizedFileURL.path
                == FileManager.default.temporaryDirectory.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Reports bytes as they arrive, and refuses a redirect to any other site.
    private final class Watcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let report: @Sendable (Int64, Int64) -> Void
        init(_ report: @escaping @Sendable (Int64, Int64) -> Void) { self.report = report }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            report(totalBytesWritten, totalBytesExpectedToWrite)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            BookFinder.isAllowedDownload(request.url) ? request : nil
        }
    }
}

// MARK: Covers

/// Looks up a paper book by its ISBN at Open Library: title, author, pages and a cover. Only the ISBN is sent, and
/// only when the reader scans or types one.
enum ISBNLookup {
    struct Found: Equatable {
        var title: String
        var author: String?
        var pages: Int?
        var cover: CoverFinder.Candidate?
    }

    private struct Reply: Decodable {
        struct Author: Decodable { var name: String }
        struct Cover: Decodable { var large: String?; var medium: String? }
        var title: String
        var subtitle: String?
        var authors: [Author]?
        var number_of_pages: Int?
        var cover: Cover?
    }

    static func find(isbn: String) async -> Found? {
        guard let clean = ISBNFinder.normalized(isbn) else { return nil }
        var parts = URLComponents(string: "https://openlibrary.org/api/books")!
        parts.queryItems = [URLQueryItem(name: "bibkeys", value: "ISBN:" + clean), URLQueryItem(name: "format", value: "json"),
                            URLQueryItem(name: "jscmd", value: "data")]
        guard let data = await CoverFinder.fetch(parts.url!),
              let reply = try? JSONDecoder().decode([String: Reply].self, from: data).values.first else { return nil }
        let picture = (reply.cover?.large ?? reply.cover?.medium).flatMap(URL.init(string:)).flatMap { CoverFinder.isAllowedImage($0) ? $0 : nil }
        return Found(title: reply.title, author: reply.authors?.first?.name, pages: reply.number_of_pages,
                     cover: picture.map { CoverFinder.Candidate(image: $0, source: "Open Library") })
    }
}

/// Finds a cover for a book that has none: Open Library (printed books) and Apple's book and audiobook search.
/// Only when the reader asks, and only the title and author are sent. The chosen picture is kept on the phone.
enum CoverFinder {
    struct Candidate: Identifiable, Hashable {
        var id: URL { image }
        var image: URL
        var source: String
    }

    /// Pictures come only from these sites and their own servers (Open Library's covers are kept at the Internet
    /// Archive; Apple's at mzstatic.com), over https, including after a redirect.
    static func isAllowedImage(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return ["openlibrary.org", "archive.org", "mzstatic.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static let session = URLSession(configuration: .ephemeral)

    /// For the ISBN lookup, which uses the same sites and rules.
    static func fetch(_ url: URL) async -> Data? { await get(url) }

    private static func get(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Tolstoy (iPhone app; a reader's own search)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request, delegate: RedirectGuard()),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Up to six likely covers, Open Library's first.
    static func search(title: String, author: String?, audiobook: Bool) async -> [Candidate] {
        async let open = openLibrary(title: title, author: author)
        async let apple = appleBooks(title: title, author: author, audiobook: audiobook)
        let (a, b) = await (open, apple)
        var seen = Set<URL>()
        return (audiobook ? b + a : a + b).filter { seen.insert($0.image).inserted }.prefix(6).map { $0 }
    }

    private struct OpenLibraryReply: Decodable {
        struct Doc: Decodable { var cover_i: Int? }
        var docs: [Doc]
    }

    static func openLibrary(title: String, author: String?) async -> [Candidate] {
        var parts = URLComponents(string: "https://openlibrary.org/search.json")!
        parts.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "limit", value: "8"),
                            URLQueryItem(name: "fields", value: "cover_i")]
        if let author, !author.isEmpty { parts.queryItems?.append(URLQueryItem(name: "author", value: author)) }
        guard let data = await get(parts.url!), let reply = try? JSONDecoder().decode(OpenLibraryReply.self, from: data)
        else { return [] }
        return reply.docs.compactMap(\.cover_i).prefix(4).compactMap {
            URL(string: "https://covers.openlibrary.org/b/id/\($0)-L.jpg").map { Candidate(image: $0, source: "Open Library") }
        }
    }

    private struct AppleReply: Decodable {
        struct Item: Decodable { var artworkUrl100: String? }
        var results: [Item]
    }

    static func appleBooks(title: String, author: String?, audiobook: Bool) async -> [Candidate] {
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [URLQueryItem(name: "term", value: [title, author ?? ""].joined(separator: " ")),
                            URLQueryItem(name: "media", value: audiobook ? "audiobook" : "ebook"),
                            URLQueryItem(name: "limit", value: "4")]
        guard let data = await get(parts.url!), let reply = try? JSONDecoder().decode(AppleReply.self, from: data)
        else { return [] }
        return reply.results.compactMap(\.artworkUrl100).compactMap { raw in
            URL(string: raw.replacingOccurrences(of: "100x100", with: "600x600"))
        }
        .filter(isAllowedImage)
        .map { Candidate(image: $0, source: "Apple Books") }
    }

    /// A picture to show while choosing (fetched here, so nothing else in the app touches the network).
    static func preview(_ candidate: Candidate) async -> UIImage? {
        guard isAllowedImage(candidate.image), let data = await get(candidate.image) else { return nil }
        return UIImage(data: data)
    }

    /// The picture, as a JPEG no taller than 600 pixels (never enlarged).
    static func download(_ candidate: Candidate) async -> Data? {
        guard isAllowedImage(candidate.image), let data = await get(candidate.image), let image = UIImage(data: data),
              image.size.width > 40 else { return nil }
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let shrink = min(1, 600 / pixels.height)
        let size = CGSize(width: (pixels.width * shrink).rounded(), height: (pixels.height * shrink).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1   // pixels, not points: a 3x screen would otherwise triple it
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.85)
    }

    /// Refuses a redirect to any other site.
    private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let host = request.url?.host?.lowercased(), request.url?.scheme == "https" else { return nil }
            let api = ["openlibrary.org", "itunes.apple.com"].contains { host == $0 || host.hasSuffix("." + $0) }
            return api || CoverFinder.isAllowedImage(request.url) ? request : nil
        }
    }
}

enum FileNames {
    /// Letters, digits, spaces and . _ - only.
    static func safe(_ s: String) -> String {
        let kept = s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0) }
        let name = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
        return String((name.isEmpty ? "Book" : name).prefix(60))
    }
}

/// Reads the entries of an OPDS (Atom) feed: title, author and every link.
final class OPDSEntries: NSObject, XMLParserDelegate {
    struct Entry { var title = ""; var author = ""; var links: [String] = [] }
    private var entries: [Entry] = []
    private var current: Entry?
    private var text = ""
    private var inAuthor = false

    static func parse(_ data: Data) -> [Entry] {
        let reader = OPDSEntries()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        parser.parse()
        return reader.entries.filter { !$0.title.isEmpty }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        text = ""
        switch name {
        case "entry": current = Entry()
        case "author": inAuthor = true
        case "link": if let href = attributes["href"] { current?.links.append(href) }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "title": if current != nil, current?.title.isEmpty == true { current?.title = value }
        case "name": if inAuthor, current != nil { current?.author = value }
        case "content": if current?.author.isEmpty == true, !value.isEmpty { current?.author = value }
        case "id": if !value.isEmpty { current?.links.append(value) }
        case "author": inAuthor = false
        case "entry": if let entry = current { entries.append(entry) }; current = nil
        default: break
        }
        text = ""
    }
}
