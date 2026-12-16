import AVFoundation
import Foundation
import Network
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
        /// LibriVox's count of sections (one file each in its zip), for matching an imported copy (0.56.0).
        var sections: Int? = nil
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

    static let agent = "Tolstoy (iPhone app; a reader's own search)"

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
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // 0.69.1: LibriVox says "none found" with a 404; that's no results, read as an empty answer.
        if status == 404 { return Data() }
        guard status == 200 else { throw FinderError.badReply }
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
            var num_sections: LooseInt?
        }
        /// A number LibriVox may send as text ("12") or as a number; anything else reads as none.
        struct LooseInt: Decodable {
            var value: Int?
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let n = try? c.decode(Int.self) { value = n } else { value = (try? c.decode(String.self)).flatMap { Int($0) } }
            }
        }
        var books: [Book]?
    }

    static func librivox(_ query: String) async throws -> [Found] {
        var parts = URLComponents(string: "https://librivox.org/api/feed/audiobooks/")!
        parts.queryItems = [URLQueryItem(name: "title", value: query), URLQueryItem(name: "format", value: "json"),
                            URLQueryItem(name: "limit", value: "20"),
                            URLQueryItem(name: "fields", value: "{id,title,authors,url_zip_file,totaltimesecs,num_sections}")]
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
                         seconds: book.totaltimesecs, download: secure?.url ?? zip,
                         sections: book.num_sections?.value)
        }
    }

    // MARK: Other recordings of a book (0.69.0, Find another narrator)

    /// One LibriVox recording of a title, with who reads it and where a sample can be heard.
    struct Recording: Identifiable, Hashable {
        var found: Found
        /// Every reader named on its sections, in order of first appearance.
        var readers: [String]
        /// The first section's MP3 at the Internet Archive, for a sample.
        var sample: URL?
        /// 0.69.1: an Internet Archive item (not LibriVox); its sample is found when Play is tapped.
        var archiveID: String? = nil
        var id: String { found.id }
        /// "Mark Smith", or "Group reading · 11 readers".
        var narratorLine: String {
            if readers.isEmpty { return archiveID == nil ? "Reader not listed" : "Internet Archive recording" }
            if readers.count == 1 { return readers[0] }
            if readers.count <= 3 { return readers.joined(separator: ", ") }
            return "Group reading · \(readers.count) readers"
        }
    }

    private struct LibriVoxSectionsReply: Decodable {
        struct Book: Decodable {
            struct Author: Decodable { var first_name: String?; var last_name: String? }
            struct Section: Decodable {
                struct Reader: Decodable { var display_name: String? }
                var listen_url: String?
                var readers: [Reader]?
            }
            var id: String
            var title: String
            var authors: [Author]?
            var url_zip_file: String?
            var totaltimesecs: Int?
            var num_sections: LibriVoxReply.LooseInt?
            var sections: [Section]?
        }
        var books: [Book]?
    }

    /// Every LibriVox recording of a title, with its readers. Only the title is sent, to LibriVox.
    static func librivoxRecordings(title: String) async throws -> [Recording] {
        var parts = URLComponents(string: "https://librivox.org/api/feed/audiobooks/")!
        parts.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "format", value: "json"),
                            URLQueryItem(name: "extended", value: "1"), URLQueryItem(name: "limit", value: "20"),
                            URLQueryItem(name: "fields", value: "{id,title,authors,url_zip_file,totaltimesecs,num_sections,sections}")]
        // LibriVox answers "none found" with a 404 and an error body: that is no results, not a fault (0.69.1).
        var request = URLRequest(url: parts.url!, timeoutInterval: 30)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request) else { throw FinderError.unreachable }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return [] }
        guard status == 200 else { throw FinderError.badReply }
        let books = (try? JSONDecoder().decode(LibriVoxSectionsReply.self, from: data))?.books ?? []
        return books.compactMap { book in
            guard let zip = book.url_zip_file.flatMap(URL.init(string:)), zip.scheme == "https" || zip.scheme == "http" else { return nil }
            var secure = URLComponents(url: zip, resolvingAgainstBaseURL: false)
            secure?.scheme = "https"
            let author = (book.authors ?? []).map { [$0.first_name, $0.last_name].compactMap { $0 }.joined(separator: " ") }
                .joined(separator: ", ")
            var readers: [String] = []
            for section in book.sections ?? [] {
                for name in (section.readers ?? []).compactMap(\.display_name) where !name.isEmpty && !readers.contains(name) {
                    readers.append(name)
                }
            }
            var sample = book.sections?.first?.listen_url.flatMap(URL.init(string:))
            if var c = sample.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) { c.scheme = "https"; sample = c.url }
            if !isAllowedDownload(sample) { sample = nil }
            return Recording(found: Found(id: "lv\(book.id)", kind: .audiobook, title: book.title, author: author,
                                          seconds: book.totaltimesecs, download: secure?.url ?? zip,
                                          sections: book.num_sections?.value),
                             readers: readers, sample: sample)
        }
    }

    // MARK: Internet Archive recordings (0.69.1): public-domain readings beyond LibriVox's own

    private struct ArchiveSearchReply: Decodable {
        struct Response: Decodable { var docs: [Doc] }
        struct Doc: Decodable {
            var identifier: String
            var title: Loose?
            var creator: Loose?
            var runtime: Loose?
        }
        /// A field the Archive sends as text or a list of texts.
        struct Loose: Decodable {
            var text: String?
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let s = try? c.decode(String.self) { text = s } else { text = (try? c.decode([String].self))?.first }
            }
        }
        var response: Response
    }

    /// Audiobook recordings of a title at the Internet Archive that aren't LibriVox's (those are listed from LibriVox).
    /// Only the title is sent. Each downloads as the Archive's zip of its MP3s.
    static func archiveRecordings(title: String) async throws -> [Recording] {
        let cleaned = title.replacingOccurrences(of: "\"", with: " ")
        var parts = URLComponents(string: "https://archive.org/advancedsearch.php")!
        parts.queryItems = [
            URLQueryItem(name: "q", value: "title:(\"\(cleaned)\") AND mediatype:(audio) AND -collection:(librivoxaudio)"),
            URLQueryItem(name: "fl[]", value: "identifier"), URLQueryItem(name: "fl[]", value: "title"),
            URLQueryItem(name: "fl[]", value: "creator"), URLQueryItem(name: "fl[]", value: "runtime"),
            URLQueryItem(name: "rows", value: "20"), URLQueryItem(name: "output", value: "json"),
        ]
        let data = try await get(parts.url!)
        guard !data.isEmpty, let reply = try? JSONDecoder().decode(ArchiveSearchReply.self, from: data) else { return [] }
        return reply.response.docs.compactMap { doc in
            let id = doc.identifier
            guard !id.lowercased().contains("librivox"),
                  let safe = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let zip = URL(string: "https://archive.org/compress/\(safe)/formats=VBR%20MP3&file=/\(safe).zip"),
                  isAllowedDownload(zip) else { return nil }
            return Recording(found: Found(id: "ia\(id)", kind: .audiobook, title: doc.title?.text ?? title,
                                          author: doc.creator?.text ?? "", seconds: doc.runtime?.text.flatMap(runtimeSeconds),
                                          download: zip, sections: nil),
                             readers: [], sample: nil, archiveID: id)
        }
    }

    /// "12:34:56", "34:56" or "754" (seconds) → seconds.
    static func runtimeSeconds(_ text: String) -> Int? {
        let parts = text.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    /// The first MP3 of an Archive item, for a sample: read from its file list (one small request when Play is tapped).
    static func archiveSample(_ id: String) async -> URL? {
        guard let safe = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://archive.org/metadata/\(safe)/files"),
              let data = try? await get(url) else { return nil }
        struct Files: Decodable { struct File: Decodable { var name: String }; var result: [File] }
        guard let files = try? JSONDecoder().decode(Files.self, from: data),
              let first = files.result.map(\.name).filter({ $0.lowercased().hasSuffix(".mp3") }).sorted().first,
              let name = first.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        let sample = URL(string: "https://archive.org/download/\(safe)/\(name)")
        return isAllowedDownload(sample) ? sample : nil
    }

    /// Plays the first half minute of a LibriVox recording, streamed from the Internet Archive. Nothing is kept.
    @MainActor
    @Observable
    final class SamplePlayer {
        static let shared = SamplePlayer()
        private(set) var playing: String?
        private var player: AVPlayer?
        private var stopTask: Task<Void, Never>?

        func toggle(_ recording: Recording) {
            if playing == recording.id { stop(); return }
            stop()
            if recording.sample == nil, let id = recording.archiveID {
                playing = recording.id
                Task {
                    let url = await BookFinder.archiveSample(id)
                    guard playing == recording.id else { return }
                    var found = recording
                    found.sample = url
                    playing = nil
                    if url != nil { toggle(found) }
                }
                return
            }
            guard let url = recording.sample, BookFinder.isAllowedDownload(url) else { return }
            let player = AVPlayer(url: url)
            self.player = player
            playing = recording.id
            player.play()
            stopTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if !Task.isCancelled { self?.stop() }
            }
        }

        func stop() {
            stopTask?.cancel()
            player?.pause()
            player = nil
            playing = nil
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

    /// Open Library first; when it doesn't know the ISBN, its search, then Google Books, then Apple's book store
    /// (from 0.51.2). Only the ISBN is sent to each, and only until one answers.
    static func find(isbn: String) async -> Found? {
        guard let clean = ISBNFinder.normalized(isbn) else { return nil }
        if let found = await openLibrary(clean) { return found }
        if let found = await openLibrarySearch(clean) { return found }
        if let found = await googleBooks(clean) { return found }
        return await apple(clean)
    }

    private static func openLibrary(_ clean: String) async -> Found? {
        var parts = URLComponents(string: "https://openlibrary.org/api/books")!
        parts.queryItems = [URLQueryItem(name: "bibkeys", value: "ISBN:" + clean), URLQueryItem(name: "format", value: "json"),
                            URLQueryItem(name: "jscmd", value: "data")]
        guard let data = await CoverFinder.fetch(parts.url!),
              let reply = try? JSONDecoder().decode([String: Reply].self, from: data).values.first else { return nil }
        let picture = (reply.cover?.large ?? reply.cover?.medium).flatMap(URL.init(string:)).flatMap { CoverFinder.isAllowedImage($0) ? $0 : nil }
        return Found(title: reply.title, author: reply.authors?.first?.name, pages: reply.number_of_pages,
                     cover: picture.map { CoverFinder.Candidate(image: $0, source: "Open Library") })
    }

    private struct SearchReply: Decodable {
        struct Doc: Decodable { var title: String?; var author_name: [String]?; var number_of_pages_median: Int?; var cover_i: Int? }
        var docs: [Doc]
    }

    private static func openLibrarySearch(_ clean: String) async -> Found? {
        var parts = URLComponents(string: "https://openlibrary.org/search.json")!
        parts.queryItems = [URLQueryItem(name: "isbn", value: clean), URLQueryItem(name: "limit", value: "1"),
                            URLQueryItem(name: "fields", value: "title,author_name,number_of_pages_median,cover_i")]
        guard let data = await CoverFinder.fetch(parts.url!),
              let doc = (try? JSONDecoder().decode(SearchReply.self, from: data))?.docs.first,
              let title = doc.title, !title.isEmpty else { return nil }
        let picture = doc.cover_i.flatMap { URL(string: "https://covers.openlibrary.org/b/id/\($0)-L.jpg") }
        return Found(title: title, author: doc.author_name?.first, pages: doc.number_of_pages_median,
                     cover: picture.map { CoverFinder.Candidate(image: $0, source: "Open Library") })
    }

    private struct GoogleReply: Decodable {
        struct Item: Decodable {
            struct Info: Decodable {
                struct Links: Decodable { var thumbnail: String? }
                var title: String?
                var subtitle: String?
                var authors: [String]?
                var pageCount: Int?
                var imageLinks: Links?
            }
            var volumeInfo: Info
        }
        var items: [Item]?
    }

    private static func googleBooks(_ clean: String) async -> Found? {
        var parts = URLComponents(string: "https://www.googleapis.com/books/v1/volumes")!
        parts.queryItems = [URLQueryItem(name: "q", value: "isbn:" + clean), URLQueryItem(name: "maxResults", value: "1")]
        guard let data = await CoverFinder.fetch(parts.url!),
              let info = (try? JSONDecoder().decode(GoogleReply.self, from: data))?.items?.first?.volumeInfo,
              let title = info.title, !title.isEmpty else { return nil }
        // Google gives its thumbnails over http; the same address works over https.
        let picture = info.imageLinks?.thumbnail
            .map { $0.replacingOccurrences(of: "http://", with: "https://") }
            .flatMap(URL.init(string:))
            .flatMap { CoverFinder.isAllowedImage($0) ? $0 : nil }
        return Found(title: title, author: info.authors?.first, pages: info.pageCount,
                     cover: picture.map { CoverFinder.Candidate(image: $0, source: "Google Books") })
    }

    private struct AppleReply: Decodable {
        struct Result: Decodable { var trackName: String?; var artistName: String?; var artworkUrl100: String? }
        var results: [Result]
    }

    private static func apple(_ clean: String) async -> Found? {
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")!
        parts.queryItems = [URLQueryItem(name: "isbn", value: clean)]
        guard let data = await CoverFinder.fetch(parts.url!),
              let result = (try? JSONDecoder().decode(AppleReply.self, from: data))?.results.first,
              let title = result.trackName, !title.isEmpty else { return nil }
        let picture = result.artworkUrl100
            .map { $0.replacingOccurrences(of: "100x100", with: "600x600") }
            .flatMap(URL.init(string:))
            .flatMap { CoverFinder.isAllowedImage($0) ? $0 : nil }
        return Found(title: title, author: result.artistName, pages: nil,
                     cover: picture.map { CoverFinder.Candidate(image: $0, source: "Apple Books") })
    }
}

/// Edition details from Open Library for the edition check (from 0.49.0's Check editions, 0.50.0): which work an
/// ISBN belongs to, its publishers and translator. Only the ISBNs are sent, to Open Library.
enum EditionLookup {
    struct Edition: Sendable, Equatable {
        var works: [String]
        var publishers: [String]
        var translators: [String]
        var pages: Int?
    }

    private struct Reply: Decodable {
        struct Details: Decodable {
            struct Key: Decodable { var key: String }
            var works: [Key]?
            var publishers: [String]?
            var contributions: [String]?
            var translators: [Name]?
            var number_of_pages: Int?
        }
        struct Name: Decodable { var name: String? }
        var details: Details?
    }

    /// Looks up several ISBNs in one request. Missing ones are left out.
    static func editions(_ isbns: [String]) async -> [String: Edition] {
        let clean = Array(Set(isbns.compactMap(ISBNFinder.normalized))).sorted()
        guard !clean.isEmpty else { return [:] }
        var parts = URLComponents(string: "https://openlibrary.org/api/books")!
        parts.queryItems = [URLQueryItem(name: "bibkeys", value: clean.map { "ISBN:" + $0 }.joined(separator: ",")),
                            URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "jscmd", value: "details")]
        guard let data = await CoverFinder.fetch(parts.url!),
              let reply = try? JSONDecoder().decode([String: Reply].self, from: data) else { return [:] }
        var out: [String: Edition] = [:]
        for (key, value) in reply {
            guard let d = value.details else { continue }
            let named = (d.translators ?? []).compactMap(\.name)
            let fromContributions = (d.contributions ?? []).filter { $0.lowercased().contains("transl") }
            out[String(key.dropFirst("ISBN:".count))] = Edition(works: (d.works ?? []).map(\.key), publishers: d.publishers ?? [],
                                                              translators: named + fromContributions, pages: d.number_of_pages)
        }
        return out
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
        return ["openlibrary.org", "archive.org", "mzstatic.com", "books.google.com"].contains { host == $0 || host.hasSuffix("." + $0) }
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
            let api = ["openlibrary.org", "itunes.apple.com", "googleapis.com"].contains { host == $0 || host.hasSuffix("." + $0) }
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

// MARK: Downloads that keep going in the background (from 0.48.0)

/// One free book on its way: what it is and which book it's for. Kept on the download task itself
/// (`taskDescription`), so a download that finishes while Tolstoy is closed still knows where it goes.
struct DownloadTicket: Codable, Hashable, Sendable {
    var jobID: String
    var title: String
    var author: String
    var isAudio: Bool
    var forBook: UUID?
    var seconds: Int?
    /// 0.56.0: where a free recording came from, kept so its audio can be removed and downloaded again.
    var sourceID: String? = nil
    var download: URL? = nil
    /// 0.56.0: downloading again the audio of a book already in the library, not adding a new one.
    var restoreFor: UUID? = nil
    /// 0.69.0: another recording found with Find another narrator; Switch is offered for this audiobook when it's in.
    var replaces: UUID? = nil
}

/// Free-book downloads in a background session: iOS carries on with them when the reader leaves the screen,
/// switches app or closes Tolstoy, and wakes Tolstoy to finish. Only Project Gutenberg and the Internet Archive,
/// checked before starting and again on the final address after any redirect.
final class BackgroundDownloads: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = BackgroundDownloads()
    static let identifier = "com.grahamdeno.tolstoy.downloads"

    enum Event: Sendable {
        case progress(String, Int64, Int64)
        case finished(DownloadTicket, URL)
        case failed(DownloadTicket, String)
    }

    private let lock = NSLock()
    private var _onEvent: (@Sendable (Event) -> Void)?
    private var _systemCompletion: (() -> Void)?

    /// Where events go. Set once at launch by the job queue.
    var onEvent: (@Sendable (Event) -> Void)? {
        get { lock.withLock { _onEvent } }
        set { lock.withLock { _onEvent = newValue } }
    }

    /// Handed over by iOS when it wakes Tolstoy for downloads that finished in the background.
    var systemCompletion: (() -> Void)? {
        get { lock.withLock { _systemCompletion } }
        set { lock.withLock { _systemCompletion = newValue } }
    }

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.allowsCellularAccess = true
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /// Opens the session so iOS can deliver what finished while Tolstoy was away.
    func wake() { _ = session }

    /// Reconnects to downloads iOS kept going while Tolstoy was closed.
    func reconnect() async -> [DownloadTicket] {
        let tasks = await session.allTasks
        return tasks.compactMap { Self.ticket(of: $0) }
    }

    func start(_ found: BookFinder.Found, ticket: DownloadTicket, cellular: Bool) -> Bool {
        guard BookFinder.isAllowedDownload(found.download),
              let description = try? String(data: JSONEncoder().encode(ticket), encoding: .utf8) else { return false }
        var request = URLRequest(url: found.download)
        request.setValue(BookFinder.agent, forHTTPHeaderField: "User-Agent")
        request.allowsCellularAccess = cellular
        let task = session.downloadTask(with: request)
        task.taskDescription = description
        task.resume()
        return true
    }

    func cancel(jobID: String) {
        session.getAllTasks { tasks in
            for task in tasks where Self.ticket(of: task)?.jobID == jobID { task.cancel() }
        }
    }

    private static func ticket(of task: URLSessionTask) -> DownloadTicket? {
        guard let text = task.taskDescription, let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(DownloadTicket.self, from: data)
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let ticket = Self.ticket(of: downloadTask) else { return }
        onEvent?(.progress(ticket.jobID, totalBytesWritten, totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let ticket = Self.ticket(of: downloadTask) else { return }
        let response = downloadTask.response as? HTTPURLResponse
        guard response?.statusCode == 200, BookFinder.isAllowedDownload(response?.url) else {
            onEvent?(.failed(ticket, "The download didn't come from Project Gutenberg or the Internet Archive."))
            return
        }
        // The file must be moved before this returns. Same place and name as a download from the screen.
        do {
            let fm = FileManager.default
            let folder = fm.temporaryDirectory.appendingPathComponent("found-\(ticket.jobID)", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let named = folder.appendingPathComponent("\(FileNames.safe(ticket.title)).\(ticket.isAudio ? "zip" : "epub")")
            try? fm.removeItem(at: named)
            try fm.moveItem(at: location, to: named)
            onEvent?(.finished(ticket, named))
        } catch {
            onEvent?(.failed(ticket, "Couldn't keep the download. Try again."))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let ticket = Self.ticket(of: task) else { return }
        if (error as? URLError)?.code == .cancelled { return }
        onEvent?(.failed(ticket, (error as? URLError)?.code == .notConnectedToInternet
                         ? "No connection. It'll need starting again." : "The download stopped. Try again."))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let done = systemCompletion
        systemCompletion = nil
        DispatchQueue.main.async { done?() }
    }
}

/// Lets iOS hand Tolstoy the downloads that finished while it was in the background. Here, beside the
/// downloads, because it names the background session.
final class TolstoyAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundDownloads.identifier else { completionHandler(); return }
        BackgroundDownloads.shared.systemCompletion = completionHandler
        BackgroundDownloads.shared.wake()
    }
}

/// Whether the phone has a connection right now (0.56.0), so a removed audiobook can say "Connect to download it"
/// instead of waiting silently. Watches the path only; sends nothing.
enum Connection {
    private final class Watch: @unchecked Sendable {
        let monitor = NWPathMonitor()
        private let lock = NSLock()
        private var _online = true
        private var _expensive = false
        var online: Bool { lock.withLock { _online } }
        var expensive: Bool { lock.withLock { _expensive } }
        init() {
            monitor.pathUpdateHandler = { [weak self] path in
                guard let self else { return }
                self.lock.withLock {
                    self._online = path.status == .satisfied
                    // Cellular only: a personal hotspot is expensive but a Wi-Fi-only download still uses it.
                    self._expensive = path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi)
                }
            }
            monitor.start(queue: DispatchQueue(label: "com.grahamdeno.tolstoy.connection"))
        }
    }

    private static let watch = Watch()

    static var isOnline: Bool { watch.online }

    /// Cellular or a hotspot: a Wi-Fi-only download waits.
    static var isExpensive: Bool { watch.expensive }

    /// Starts watching early, so the first answer is a real one.
    static func start() { _ = watch }
}
