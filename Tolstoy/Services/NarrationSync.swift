import AVFoundation
import Foundation
import Observation
import Speech

/// Follow the narrator on the printed page, with no Claude: the iPhone writes down what the narrator says and when
/// (Apple's speech recognizer, on the phone), reads the printed page (Apple's Vision, on the phone), and matches the
/// two word by word. Worked out a chapter at a time, ahead of listening, and stored with the audiobook in
/// `narration/<chapter>.json`. Needs iOS 26; earlier, pairing follows along by chapter as before.
struct NarrationMap: Codable, Equatable {
    var version = 1
    /// [seconds into the book, page, word on that page], in time order.
    var entries: [[Double]]

    /// The printed word being spoken at a time: the last matched word at or before it.
    func word(at time: Double) -> (page: Int, word: Int)? {
        var lo = 0, hi = entries.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if entries[mid][0] <= time { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard found >= 0 else { return nil }
        return (Int(entries[found][1]), Int(entries[found][2]))
    }
}

enum NarrationAligner {
    /// Matches spoken words to printed words in order, looking a little way ahead for each one (narrators skip front
    /// matter and footnotes; recognizers mishear). Returns [time, page, word] for every match.
    /// Below this share of spoken words matched, the pages aren't the ones being read.
    static let minimumShare = 0.5

    static func align(spoken: [(String, Double)], printed: [(String, Int, Int)], lookahead: Int = 40) -> [[Double]] {
        let p = printed.map { Anchoring.normalize($0.0) }
        var j = 0
        var out: [[Double]] = []
        var missed = 0
        for (word, time) in spoken {
            let w = Anchoring.normalize(word)
            guard !w.isEmpty, j < p.count else { continue }
            // After a run of misses (the narrator skipped a passage), look further ahead, but only for a longer
            // word, so a common short word far ahead can't pull the place off.
            let wide = missed >= 12
            var k = j
            let limit = min(p.count, j + (wide ? lookahead * 10 : lookahead))
            while k < limit, p[k] != w { k += 1 }
            if k < limit, wide, k >= j + lookahead, w.count < 5 { k = limit }
            if k < limit {
                out.append([time, Double(printed[k].1), Double(printed[k].2)])
                j = k + 1
                missed = 0
            } else {
                missed += 1
            }
        }
        return out
    }
}

@MainActor
@Observable
final class NarrationSync {
    enum State: Equatable { case idle, readingPages, listening, ready, unavailable(String) }

    private(set) var state: [String: State] = [:]
    private var maps: [String: NarrationMap] = [:]
    private var misses: Set<String> = []
    private var pageTries: [String: Int] = [:]
    private let library: Library
    private let onDevice: OnDeviceQueue

    /// Posted when an audiobook's follow-along files are set aside because its timing moved (0.61.0).
    nonisolated static let setAside = Notification.Name("NarrationSync.setAside")

    init(library: Library, onDevice: OnDeviceQueue) {
        self.library = library
        self.onDevice = onDevice
        NotificationCenter.default.addObserver(forName: Self.setAside, object: nil, queue: .main) { [weak self] note in
            guard let id = note.userInfo?["audioID"] as? UUID else { return }
            MainActor.assumeIsolated { self?.forget(id) }
        }
    }

    /// Forgets everything held in memory for one audiobook, so its chapters are worked out again from the new timing.
    func forget(_ audioID: UUID) {
        let prefix = "\(audioID)#"
        maps = maps.filter { !$0.key.hasPrefix(prefix) }
        misses = misses.filter { !$0.hasPrefix(prefix) }
        pageTries = pageTries.filter { !$0.key.hasPrefix(prefix) }
        state = state.filter { !$0.key.hasPrefix(prefix) }
    }

    private func key(_ audioID: UUID, _ chapter: Int) -> String { "\(audioID)#\(chapter)" }

    /// Opening Follow on the page again gives chapters that couldn't be read another go.
    func retryUnavailable() {
        pageTries = [:]
        for (k, s) in state { if case .unavailable = s { state[k] = .idle } }
    }

    func status(audioID: UUID, chapter: Int) -> State { state[key(audioID, chapter)] ?? .idle }

    func map(audioID: UUID, chapter: Int) -> NarrationMap? {
        let k = key(audioID, chapter)
        if let hit = maps[k] { return hit }
        if misses.contains(k) { return nil }
        guard let loaded = library.store.loadNarration(for: audioID, chapter: chapter) else { misses.insert(k); return nil }
        maps[k] = loaded
        return loaded
    }

    /// Works out one chapter (reading its printed pages on the phone first if they have no text yet).
    func prepare(audioID: UUID, chapter: Int) {
        let k = key(audioID, chapter)
        guard map(audioID: audioID, chapter: chapter) == nil, state[k] == nil || state[k] == .idle else { return }
        guard #available(iOS 26.0, *) else {
            state[k] = .unavailable("Following the narrator word by word needs iOS 26. The chapter still follows along.")
            return
        }
        guard let textID = library.pairedText(forAudio: audioID), let text = library.book(id: textID),
              let info = library.audioInfo(for: audioID), info.chapters.indices.contains(chapter) else { return }
        let sections = library.sections(for: textID)
        guard !sections.isEmpty else { return }
        let pages = sections[min(chapter, sections.count - 1)].pages
        if pages.contains(where: { text.pages[safe: $0]?.text == nil }) {
            // One go at reading the pages; if some still can't be read, say so rather than trying for ever.
            guard pageTries[k, default: 0] < 1 else {
                state[k] = .unavailable("Some of this chapter's pages couldn't be read on the iPhone. The chapter still follows along.")
                return
            }
            pageTries[k, default: 0] += 1
            state[k] = .readingPages
            onDevice.read(bookID: textID, pages: pages) { [weak self] in
                self?.state[k] = .idle
                self?.prepare(audioID: audioID, chapter: chapter)
            }
            return
        }
        // The printed words, in reading order, with their page and their place among that page's words.
        var printed: [(String, Int, Int)] = []
        for page in pages {
            guard let pageText = library.book(id: textID)?.pages[safe: page]?.text else { continue }
            var n = 0
            for chunk in TextChunker.chunks(from: pageText) where FigureMarkup.token(in: chunk) == nil {
                for (word, _) in Anchoring.words(in: chunk) { printed.append((word, page, n)); n += 1 }
            }
        }
        // 0.56.0: nothing to listen to while the audio is removed to save space.
        guard !AudioStorage.shared.isRemoved(audioID) else { return }
        let start = info.start(of: chapter), end = info.end(of: chapter)
        let folder = library.store.folder(for: audioID)
        let files: [(URL, Double)] = info.parts.map { parts in
            parts.filter { $0.start < end && $0.start + $0.duration > start }.map { (folder.appendingPathComponent($0.fileName), $0.start) }
        } ?? [(folder.appendingPathComponent(info.fileName), 0)]
        state[k] = .listening
        let store = library.store
        Task.detached(priority: .utility) {
            var spoken: [(String, Double)] = []
            var failure: String?
            // Speech recognition asks the reader once; it runs on the phone.
            let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
            do {
                guard status == .authorized else { throw CancellationError() }
                for (url, offset) in files {
                    let from = max(0, start - offset), to = end - offset
                    spoken += try await NarrationTranscriber.words(url: url, from: from, to: to).map { ($0.0, $0.1 + offset) }
                }
            } catch {
                failure = status == .authorized ? "The narration couldn't be worked out on this iPhone."
                    : "Following the narrator needs Speech Recognition, which you can turn on for Tolstoy in Settings."
            }
            var map = NarrationMap(entries: NarrationAligner.align(spoken: spoken, printed: printed))
            // A weak match means the wrong pages (another edition, or chapters that don't line up): don't follow it.
            if Double(map.entries.count) < Double(spoken.count) * NarrationAligner.minimumShare { map.entries = [] }
            if failure == nil, !map.entries.isEmpty { try? store.saveNarration(map, for: audioID, chapter: chapter) }
            await MainActor.run {
                if let failure { self.state[k] = .unavailable(failure); return }
                if map.entries.isEmpty {
                    self.state[k] = .unavailable("The narration doesn't match these pages (a different edition or translation?). The chapter still follows along.")
                    return
                }
                self.maps[k] = map
                self.misses.remove(k)
                self.state[k] = .ready
            }
        }
    }
}

/// The narrator's words with their times, written down on the phone.
enum NarrationTranscriber {
    static func words(url: URL, from start: Double, to end: Double) async throws -> [(String, Double)] {
        guard #available(iOS 26.0, *) else { return [] }
        return try await transcribe(url: url, from: start, to: end)
    }

    @available(iOS 26.0, *)
    private static func transcribe(url: URL, from start: Double, to end: Double) async throws -> [(String, Double)] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { return [] }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        // Apple's speech model is installed by iOS itself the first time (the app sends nothing).
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await install.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return [] }
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let first = AVAudioFramePosition(max(0, start) * rate)
        let last = min(file.length, AVAudioFramePosition(end * rate))
        guard last > first, let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return [] }
        file.framePosition = first

        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let collector = Task { () -> [(String, Double)] in
            var words: [(String, Double)] = []
            for try await result in transcriber.results {
                for run in result.text.runs {
                    guard let range = run.audioTimeRange else { continue }
                    let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty else { continue }
                    for word in text.split(separator: " ") { words.append((String(word), range.start.seconds + start)) }
                }
            }
            return words
        }
        try await analyzer.start(inputSequence: stream)
        let chunk = AVAudioFrameCount(rate)   // a second at a time
        while file.framePosition < last {
            let count = min(chunk, AVAudioFrameCount(last - file.framePosition))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else { break }
            try file.read(into: buffer, frameCount: count)
            guard buffer.frameLength > 0 else { break }
            let ratio = format.sampleRate / rate
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32) else { break }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            if error != nil { break }
            input.yield(AnalyzerInput(buffer: out))
        }
        input.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await collector.value
    }
}
