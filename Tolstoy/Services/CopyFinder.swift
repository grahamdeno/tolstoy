import Foundation

/// Find a cheap copy: free and cheap legal places to get a book or its audiobook, found by Claude with web search.
/// The results are links the reader opens; nothing is bought and nothing is downloaded by the app.
enum CopyFinder {
    struct SearchOff: LocalizedError {
        var errorDescription: String? {
            "Web search is turned off for this Anthropic account. Turn it on in the Anthropic Console, under Privacy controls."
        }
    }

    struct Offer: Decodable, Identifiable, Hashable {
        var id: String { url + store }
        let store: String
        let kind: String        // "audiobook" or "ebook"
        let price: String       // "Free", "$4.99", "Free with a library card"
        let drmFree: Bool       // should play in Tolstoy (Claude's reading of the store)
        let url: String
        let note: String?

        enum CodingKeys: String, CodingKey { case store, kind, price, drmFree, url, note }

        /// Lenient: a missing price reads "Check", a missing flag reads "store's app only".
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            store = try c.decode(String.self, forKey: .store)
            url = try c.decode(String.self, forKey: .url)
            kind = (try? c.decode(String.self, forKey: .kind)) ?? "ebook"
            price = (try? c.decode(String.self, forKey: .price)) ?? "Check"
            drmFree = (try? c.decode(Bool.self, forKey: .drmFree)) ?? false
            note = try? c.decode(String.self, forKey: .note)
        }

        var link: URL? {
            guard let u = URL(string: url), u.scheme == "https", u.host != nil else { return nil }
            return u
        }

        var host: String { link?.host?.replacingOccurrences(of: "www.", with: "") ?? "" }
    }

    static func prompt(book: String, want: String) -> String {
        """
        Find where to get \(book) as \(want), legally, free or as cheaply as possible, today, as a file WITHOUT copy \
        protection (DRM-free), so it can be downloaded and played or read in another app. Search the web.
        Check public-domain sources (LibriVox, Project Gutenberg, Standard Ebooks, Internet Archive public-domain \
        recordings), and stores that sell DRM-free files (Libro.fm and Downpour for audiobooks; for ebooks, stores or \
        publishers that sell DRM-free EPUBs, such as Kobo's DRM-free titles, Smashwords, or the publisher's own shop).
        Leave out anything that only plays in its own app or is copy-protected: Audible, Apple Books, Google Play, \
        Chirp, library lending (Libby, Hoopla), and subscriptions.
        Answer with only JSON: {"offers":[{"store":"Libro.fm","kind":"audiobook","price":"$14.99","drmFree":true,\
        "url":"(the https link)","note":"short note"}]}
        Up to 8 offers, cheapest first, DRM-free only (drmFree true). Use real https links to the book's page. If \
        unsure of a price, say "Check". If there is no DRM-free copy, return {"offers":[]}.
        """
    }

    /// Offers one by one: a bad entry is dropped, not the whole answer. Empty when there are none.
    static func parse(_ reply: String) -> [Offer] { read(reply) ?? [] }

    /// Nil only when the reply holds no readable answer; an empty list means Claude found no DRM-free copy (0.61.1).
    /// The JSON is looked for from `{"offers"` on, so braces in any words before it don't get in the way.
    static func read(_ reply: String) -> [Offer]? {
        struct Loose: Decodable { let offers: [Item] }
        struct Item: Decodable {
            let offer: Offer?
            init(from decoder: Decoder) throws { offer = try? Offer(from: decoder) }
        }
        let marker = reply.range(of: #"\{\s*"offers""#, options: .regularExpression)?.lowerBound
        guard let start = marker ?? reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let loose = try? JSONDecoder().decode(Loose.self, from: data) else { return nil }
        // Only copies that would play in Tolstoy: copy-protected ones are left out.
        return loose.offers.compactMap(\.offer).filter { $0.link != nil && $0.drmFree }
    }
}
