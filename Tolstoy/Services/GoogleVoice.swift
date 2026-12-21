import Foundation

/// Google's Chirp 3 HD voices (Cloud Text-to-Speech), with the reader's own key. Book text goes to Google only
/// to make an audiobook, play a sample, or read ahead with a Cloud voice, and only to `texttospeech.googleapis.com`.
/// A running count of characters this month, kept on the phone, stops at 950,000 so the free million is not crossed.
enum GoogleVoice {
    struct Voice: Identifiable, Hashable {
        var id: String { name }
        let name: String      // "en-US-Chirp3-HD-Charon"
        let label: String     // "Charon"
        let accent: String
        var languageCode: String { String(name.prefix(5)) }
    }

    static let voices: [Voice] = [
        Voice(name: "en-US-Chirp3-HD-Charon", label: "Charon", accent: "American, deep"),
        Voice(name: "en-US-Chirp3-HD-Aoede", label: "Aoede", accent: "American, warm"),
        Voice(name: "en-US-Chirp3-HD-Orus", label: "Orus", accent: "American, steady"),
        Voice(name: "en-US-Chirp3-HD-Kore", label: "Kore", accent: "American, clear"),
        Voice(name: "en-US-Chirp3-HD-Puck", label: "Puck", accent: "American, bright"),
        Voice(name: "en-US-Chirp3-HD-Zephyr", label: "Zephyr", accent: "American, light"),
        Voice(name: "en-GB-Chirp3-HD-Charon", label: "Charon", accent: "British"),
        Voice(name: "en-GB-Chirp3-HD-Aoede", label: "Aoede", accent: "British"),
    ]

    static let freeCharacters = 1_000_000

    enum Failure: LocalizedError {
        case noKey, overLimit, refused(String), rejected(String), network
        var errorDescription: String? {
            switch self {
            case .noKey: return "Add your Google key in Settings › Voice › Google voices."
            case .overLimit: return "That would go past this month's Cloud voice allowance. It resets on the 1st."
            case .refused(let why), .rejected(let why): return "Google refused: \(why)"
            case .network: return "Couldn't reach Google. Check your connection and try again."
            }
        }
    }

    // MARK: Monthly count (on the phone)
    //
    // Tolstoy's own count, on this phone. It stops work at the reader's limit; Google's budget alert on the project
    // is the backstop (a reinstall, another phone or another use of the key isn't counted here).

    private static let usageKey = "googleVoiceUsage"
    private static let limitKey = "googleVoiceLimit"

    private static let dayKey = "googleVoiceDay"

    private static var pacific: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        return calendar
    }

    private static var day: String {
        let c = pacific.dateComponents([.year, .month, .day], from: Date())
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    /// Days left in Google's month, today included (0.72.0, for the daily share).
    static var daysLeftInMonth: Int { CloudPacing.daysLeft(on: Date(), calendar: pacific) }

    /// Characters sent today, Pacific time (0.72.0).
    @MainActor static var usedToday: Int {
        guard let saved = UserDefaults.standard.dictionary(forKey: dayKey), saved["day"] as? String == day else { return 0 }
        return saved["chars"] as? Int ?? 0
    }

    private static var month: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let c = calendar.dateComponents([.year, .month], from: Date())
        return "\(c.year ?? 0)-\(c.month ?? 0)"
    }

    /// Characters sent this month (Google's month runs on Pacific time).
    @MainActor static var usedThisMonth: Int {
        guard let saved = UserDefaults.standard.dictionary(forKey: usageKey), saved["month"] as? String == month else { return 0 }
        return saved["chars"] as? Int ?? 0
    }

    @MainActor private static func addUsage(_ n: Int) {
        let total: Int = usedThisMonth + n
        UserDefaults.standard.set(["month": month, "chars": total], forKey: usageKey)
        UserDefaults.standard.set(["day": day, "chars": max(0, usedToday + n)], forKey: dayKey)
    }

    /// The most to send in a month. Never above the hard stop under the free million.
    @MainActor static var monthlyLimit: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: limitKey)
            return CloudAllowance.ceiling(chosen: v > 0 ? v : CloudAllowance.hardStop)
        }
        set { UserDefaults.standard.set(CloudAllowance.ceiling(chosen: max(10_000, newValue)), forKey: limitKey) }
    }

    @MainActor static var remaining: Int { max(0, monthlyLimit - usedThisMonth) }

    /// Counted the way Google counts: every character sent, spaces and line breaks included.
    static func size(_ text: String) -> Int { text.unicodeScalars.count }

    // MARK: Speaking

    /// Pieces of at most `maxBytes` UTF-8 bytes, split at sentence ends, then at spaces, then anywhere
    /// (Google takes up to 5,000 bytes a request). Always moves forward.
    static func pieces(_ text: String, maxBytes: Int = 4_000) -> [String] {
        var out: [String] = []
        var current = ""
        func flush() { if !current.isEmpty { out.append(current); current = "" } }
        // The enclosing range takes the spaces between sentences too, so nothing is dropped.
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .substringNotRequired]) { _, _, range, _ in
            let sentence = String(text[range])
            if current.utf8.count + sentence.utf8.count > maxBytes { flush() }
            if sentence.utf8.count <= maxBytes { current += sentence; return }
            var rest = Substring(sentence)
            while rest.utf8.count > maxBytes {
                let cut = cutIndex(in: rest, maxBytes: maxBytes)
                out.append(String(rest[..<cut]))
                rest = rest[cut...]
            }
            current = String(rest)
        }
        flush()
        // Text with no sentence ends at all still gets cut.
        if out.isEmpty, !text.isEmpty, text.utf8.count <= maxBytes { return [text] }
        return out
    }

    /// Where to cut so the piece is at most `maxBytes`: the last space within it, or the last character that fits.
    private static func cutIndex(in rest: Substring, maxBytes: Int) -> Substring.Index {
        var bytes = 0
        var limit = rest.startIndex
        for i in rest.indices {
            let size = rest[i].utf8.count
            if bytes + size > maxBytes { break }
            bytes += size
            limit = rest.index(after: i)
        }
        if limit == rest.startIndex { return rest.index(after: rest.startIndex) }
        if let space = rest[..<limit].lastIndex(of: " "), space > rest.startIndex { return rest.index(after: space) }
        return limit
    }

    /// MP3 audio for one piece (at most about 4,000 bytes). Checks and counts on the main actor before sending, so
    /// two requests can't both slip under the limit, and a reply lost in transit is still counted.
    @MainActor
    static func speakPiece(_ text: String, voice: Voice) async throws -> Data {
        guard let key = Keychain.readGoogleKey() else { throw Failure.noKey }
        let n = size(text)
        guard n <= remaining else { throw Failure.overLimit }
        addUsage(n)
        do {
            return try await request(text, voice: voice, key: key)
        } catch Failure.rejected(let why) {
            // Google turned the request away (a wrong key, say): nothing was voiced, so it isn't counted.
            addUsage(-n)
            throw Failure.rejected(why)
        }
    }

    /// A short text in one go (samples).
    @MainActor
    static func speak(_ text: String, voice: Voice) async throws -> Data {
        var audio = Data()
        for piece in pieces(text) { audio.append(try await speakPiece(piece, voice: voice)) }
        return audio
    }

    private struct Reply: Decodable { var audioContent: String }
    private struct Problem: Decodable { struct Inner: Decodable { var message: String? }; var error: Inner? }

    /// Its own session: nothing cached or stored, and no redirect anywhere else (the key rides in a header).
    private static let session: URLSession = URLSession(configuration: .ephemeral, delegate: StayOnHost(), delegateQueue: nil)

    private final class StayOnHost: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            request.url?.host == "texttospeech.googleapis.com" && request.url?.scheme == "https" ? request : nil
        }
    }

    private static func request(_ text: String, voice: Voice, key: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://texttospeech.googleapis.com/v1/text:synthesize")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        // Lets a key restricted to this app be used from it.
        request.setValue(Bundle.main.bundleIdentifier ?? "com.grahamdeno.tolstoy", forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        let body: [String: Any] = [
            "input": ["text": text],
            "voice": ["languageCode": voice.languageCode, "name": voice.name],
            "audioConfig": ["audioEncoding": "MP3"],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw Failure.network }
        let status: Int = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message: String? = (try? JSONDecoder().decode(Problem.self, from: data))?.error?.message
            let why: String = message ?? "error \(status)"
            if (400..<500).contains(status), status != 429 { throw Failure.rejected(why) }
            throw Failure.refused(why)
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), let audio = Data(base64Encoded: reply.audioContent) else {
            throw Failure.refused("no audio came back")
        }
        return audio
    }
}
