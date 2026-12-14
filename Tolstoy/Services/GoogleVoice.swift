import Foundation

/// Google's Chirp 3 HD voices (Cloud Text-to-Speech), with the reader's own key. Book text goes to Google only
/// when the reader makes an audiobook or plays a sample, and only to `texttospeech.googleapis.com`. A running
/// count of characters this month, kept on the phone, stops work at the reader's limit (by default the free
/// million), so nothing is charged unless the reader raises it.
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
        case noKey, overLimit, refused(String), network
        var errorDescription: String? {
            switch self {
            case .noKey: return "Add your Google key in Settings › Voice › Google voices."
            case .overLimit: return "That would go past this month's limit. Raise it in Google voices, or wait for next month."
            case .refused(let why): return "Google refused: \(why)"
            case .network: return "Couldn't reach Google. Check your connection and try again."
            }
        }
    }

    // MARK: Monthly count (on the phone)

    private static let usageKey = "googleVoiceUsage"
    private static let limitKey = "googleVoiceLimit"

    private static var month: String {
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "America/Los_Angeles")!, from: Date())
        return "\(c.year ?? 0)-\(c.month ?? 0)"
    }

    /// Characters sent this month (Google counts by its own month, in Pacific time).
    static var usedThisMonth: Int {
        guard let saved = UserDefaults.standard.dictionary(forKey: usageKey), saved["month"] as? String == month else { return 0 }
        return saved["chars"] as? Int ?? 0
    }

    private static func addUsage(_ n: Int) {
        UserDefaults.standard.set(["month": month, "chars": usedThisMonth + n], forKey: usageKey)
    }

    /// The most to send in a month. The free million unless the reader raises it.
    static var monthlyLimit: Int {
        get { let v = UserDefaults.standard.integer(forKey: limitKey); return v > 0 ? v : freeCharacters }
        set { UserDefaults.standard.set(max(10_000, newValue), forKey: limitKey) }
    }

    static var remaining: Int { max(0, monthlyLimit - usedThisMonth) }

    // MARK: Speaking

    /// Pieces of at most about 4,000 bytes, split at sentence ends (Google takes up to 5,000 per request).
    static func pieces(_ text: String, maxBytes: Int = 4_000) -> [String] {
        var out: [String] = []
        var current = ""
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences]) { sentence, _, _, _ in
            guard let sentence else { return }
            if current.utf8.count + sentence.utf8.count > maxBytes, !current.isEmpty {
                out.append(current)
                current = ""
            }
            if sentence.utf8.count > maxBytes {
                // A very long "sentence" (a list, a table): cut at spaces.
                var rest = Substring(sentence)
                while rest.utf8.count > maxBytes {
                    var cut = rest.index(rest.startIndex, offsetBy: min(rest.count, maxBytes / 2))
                    if let space = rest[..<cut].lastIndex(of: " ") { cut = space }
                    out.append(String(rest[..<cut]))
                    rest = rest[cut...]
                }
                current = String(rest)
            } else {
                current += sentence
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { out.append(current) }
        return out
    }

    /// MP3 audio for the text in one voice. Checks the monthly limit first and counts what was sent.
    static func speak(_ text: String, voice: Voice) async throws -> Data {
        guard let key = Keychain.readGoogleKey() else { throw Failure.noKey }
        let parts = pieces(text)
        let total = parts.reduce(0) { $0 + $1.count }
        guard total <= remaining else { throw Failure.overLimit }
        var audio = Data()
        for part in parts {
            audio.append(try await request(part, voice: voice, key: key))
            addUsage(part.count)
        }
        return audio
    }

    private struct Reply: Decodable { var audioContent: String }
    private struct Problem: Decodable { struct Inner: Decodable { var message: String? }; var error: Inner? }

    private static func request(_ text: String, voice: Voice, key: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://texttospeech.googleapis.com/v1/text:synthesize")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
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
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw Failure.network }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let why = (try? JSONDecoder().decode(Problem.self, from: data))?.error?.message ?? "error \((response as? HTTPURLResponse)?.statusCode ?? 0)"
            throw Failure.refused(why)
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), let audio = Data(base64Encoded: reply.audioContent) else {
            throw Failure.refused("no audio came back")
        }
        return audio
    }
}
