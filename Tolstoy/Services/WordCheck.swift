import Foundation
import Speech

/// Word check (0.61.7): proves an audiobook and its linked ebook are the same text. Three 20-second spots of the
/// recording (near the start, the middle and the end) are written down on the phone with Apple's speech recognizer
/// and looked for in the ebook, three words at a time. Same translation: most runs of three are found; another
/// translation or an abridgement: few are. Nothing is sent and nothing is stored (results last until the app closes).
enum WordMatch {
    /// Lowercased letters and digits only, so punctuation and capitals don't count.
    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    static func trigrams(_ w: [String]) -> Set<String> {
        guard w.count >= 3 else { return [] }
        return Set((0...(w.count - 3)).map { "\(w[$0]) \(w[$0 + 1]) \(w[$0 + 2])" })
    }

    /// Share of the spoken runs of three words that appear in the text: nil when too little was heard to judge.
    static func share(spoken: [String], in text: Set<String>) -> Double? {
        let heard = trigrams(spoken)
        guard heard.count >= 12 else { return nil }
        return Double(heard.filter(text.contains).count) / Double(heard.count)
    }

    enum Verdict: Equatable { case same, different, unsure }

    /// Speech recognition misses some words even on the same text, so about 45% or more is a match and 20% or less
    /// is a different text.
    static func verdict(_ shares: [Double?]) -> Verdict {
        let known = shares.compactMap { $0 }
        guard !known.isEmpty else { return .unsure }
        let average = known.reduce(0, +) / Double(known.count)
        if average >= 0.45 && known.allSatisfy({ $0 >= 0.25 }) { return .same }
        if average <= 0.2 { return .different }
        return .unsure
    }
}

@MainActor
@Observable
final class WordCheck {
    static let shared = WordCheck()

    struct Result: Equatable {
        var shares: [Double?]           // start, middle, end
        var verdict: WordMatch.Verdict
        var failure: String?

        var line: String {
            if let failure { return failure }
            let known = shares.compactMap { $0 }
            let pct = known.isEmpty ? 0 : Int((known.reduce(0, +) / Double(known.count) * 100).rounded())
            switch verdict {
            case .same: return "Word check: the same text · \(pct)% of the narrator's words found in the ebook."
            case .different:
                return "Word check: different text · only \(pct)% of the narrator's words are in the ebook. Another translation or an abridged recording."
            case .unsure:
                let names = ["start", "middle", "end"]
                let weak = shares.enumerated().compactMap { i, s in (s ?? 1) < 0.25 ? names[i] : nil }
                return weak.isEmpty || weak.count == 3
                    ? "Word check: can't tell · \(pct)% found. Try again, or check by ear."
                    : "Word check: the \(weak.joined(separator: " and ")) doesn't match (\(pct)% overall). Possibly cut, or not all converted yet."
            }
        }
    }

    private(set) var results: [UUID: Result] = [:]
    private(set) var running: Set<UUID> = []

    /// Checks one linked pair. `key` is the Check editions row's id.
    func check(key: UUID, audioID: UUID, textID: UUID, library: Library) {
        guard !running.contains(key) else { return }
        guard #available(iOS 26.0, *) else {
            results[key] = Result(shares: [], verdict: .unsure, failure: "The word check needs iOS 26.")
            return
        }
        guard !AudioStorage.shared.isRemoved(audioID) else {
            results[key] = Result(shares: [], verdict: .unsure, failure: "Download the audiobook again to check its words.")
            return
        }
        guard let info = library.audioInfo(for: audioID), let text = library.book(id: textID) else { return }
        let pages = text.pages.compactMap(\.text)
        guard !pages.isEmpty else {
            results[key] = Result(shares: [], verdict: .unsure, failure: "The ebook has no text yet to check against.")
            return
        }
        let folder = library.store.folder(for: audioID)
        let length = info.duration
        // Near the start (past any opening credits), the middle and near the end (before closing credits).
        let spots = [0.12, 0.5, 0.85].map { $0 * length }
        let files: [(url: URL, start: Double, duration: Double)] = info.parts.map { parts in
            parts.map { (folder.appendingPathComponent($0.fileName), $0.start, $0.duration) }
        } ?? [(folder.appendingPathComponent(info.fileName), 0, length)]
        running.insert(key)
        Task.detached(priority: .utility) {
            let textSet = WordMatch.trigrams(WordMatch.words(pages.joined(separator: " ")))
            let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
            var shares: [Double?] = []
            var failure: String?
            if status != .authorized {
                failure = "The word check needs Speech Recognition, which you can turn on for Tolstoy in Settings."
            } else {
                for at in spots {
                    guard let file = files.last(where: { $0.start <= at }) else { shares.append(nil); continue }
                    let from = at - file.start
                    let to = min(file.duration, from + 20)
                    let spoken = (try? await NarrationTranscriber.words(url: file.url, from: from, to: to)) ?? []
                    shares.append(WordMatch.share(spoken: WordMatch.words(spoken.map(\.0).joined(separator: " ")), in: textSet))
                }
                if shares.allSatisfy({ $0 == nil }) { failure = "Not enough could be heard to check. Try again." }
            }
            let result = Result(shares: shares, verdict: WordMatch.verdict(shares), failure: failure)
            await MainActor.run {
                self.results[key] = result
                self.running.remove(key)
            }
        }
    }
}
