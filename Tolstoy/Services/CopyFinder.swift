import Foundation

/// Find a cheap copy: free and cheap legal places to get a book or its audiobook, found by Claude with web search.
/// The results are links the reader opens; nothing is bought and nothing is downloaded by the app.
enum CopyFinder {
    struct Offer: Decodable, Identifiable, Hashable {
        var id: String { url + store }
        let store: String
        let kind: String        // "audiobook" or "ebook"
        let price: String       // "Free", "$4.99", "Free with a library card"
        let drmFree: Bool       // plays in Tolstoy
        let url: String
        let note: String?

        var link: URL? {
            guard let u = URL(string: url), u.scheme == "https" else { return nil }
            return u
        }
    }

    static func prompt(book: String, want: String) -> String {
        """
        Find where to get \(book) as \(want), legally, free or as cheaply as possible, today. Search the web.
        Check public-domain sources (LibriVox, Project Gutenberg, Standard Ebooks), library lending (Libby / OverDrive, \
        Hoopla), stores that sell without copy protection (Libro.fm for audiobooks; some ebook stores), and the usual \
        stores (Audible, Apple Books, Google Play, Kobo, Chirp) for current prices and deals.
        Answer with only JSON: {"offers":[{"store":"Libro.fm","kind":"audiobook","price":"$14.99","drmFree":true,\
        "url":"(the https link)","note":"short note"}]}
        Up to 8 offers, cheapest first. drmFree is true only if the file comes without copy protection, so it can be \
        played or read in another app. Use real https links to the book's page. If unsure of a price, say "Check".
        """
    }

    static func parse(_ reply: String) -> [Offer] {
        struct Wrapper: Decodable { let offers: [Offer] }
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let wrapper = try? JSONDecoder().decode(Wrapper.self, from: data) else { return [] }
        return wrapper.offers.filter { $0.link != nil }
    }
}
