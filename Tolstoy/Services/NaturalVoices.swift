import AVFoundation
import CoreML
import Foundation
import KokoroTTS

/// A test of natural-sounding voices that run on the iPhone (Kokoro-82M, Apache 2.0, through the speech-swift
/// package). The voice model is downloaded once, only when the reader asks; after that nothing goes online, and no
/// book text ever leaves the phone. This first version plays samples to compare by ear; the player still uses
/// Apple's voices.
@MainActor
@Observable
final class NaturalVoices {
    /// One for the app, so the loaded model survives leaving and reopening the page.
    static let shared = NaturalVoices()

    enum State: Equatable { case notDownloaded, downloading, ready, failed(String) }

    struct Voice: Identifiable, Hashable {
        let id: String
        let name: String
        let accent: String
    }

    static let voices: [Voice] = [
        Voice(id: "af_heart", name: "Heart", accent: "American"),
        Voice(id: "af_bella", name: "Bella", accent: "American"),
        Voice(id: "am_michael", name: "Michael", accent: "American"),
        Voice(id: "bf_emma", name: "Emma", accent: "British"),
        Voice(id: "bm_george", name: "George", accent: "British"),
    ]

    /// Set while Kokoro loads; still set at the next load means the last one closed the app.
    private static let loadingKey = "kokoroLoading"

    private(set) var state: State = .notDownloaded
    private(set) var speaking: String?
    private(set) var rendering: String?
    /// The chat reply being read aloud, by id (0.60.0).
    fileprivate(set) var reading: String?
    private var model: KokoroTTSModel?
    /// Set while a voice is being made; cleared only when that work returns, so two never run at once.
    private(set) var busy = false

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var attached = false

    /// Downloads (first time) and loads the voice model.
    func prepare() async {
        guard model == nil, state != .downloading else { return }
        state = .downloading
        // Core ML's graphics path aborted the app on first load (a Metal assertion, iOS 27.3 beta), and an abort
        // can't be caught. So Kokoro runs on the Neural Engine and CPU only, and if a load ever ends with the app
        // closing, the next try uses the CPU alone.
        let crashedBefore = UserDefaults.standard.bool(forKey: Self.loadingKey)
        let units: MLComputeUnits = crashedBefore ? .cpuOnly : .cpuAndNeuralEngine
        UserDefaults.standard.set(true, forKey: Self.loadingKey)
        do {
            model = try await KokoroTTSModel.fromPretrained(offlineMode: downloadedBefore, computeUnits: units)
            UserDefaults.standard.set(false, forKey: Self.loadingKey)
            UserDefaults.standard.set(true, forKey: "naturalVoicesDownloaded")
            state = .ready
        } catch {
            UserDefaults.standard.set(false, forKey: Self.loadingKey)
            if downloadedBefore {
                // iOS may have cleared the saved voices to free space: offer the download again.
                UserDefaults.standard.set(false, forKey: "naturalVoicesDownloaded")
                state = .notDownloaded
            } else {
                state = .failed("The voices couldn't be downloaded. Check your connection and try again.")
            }
        }
    }

    /// Reads the text in one Kokoro voice, replacing anything already playing.
    func play(_ text: String, voice: Voice) async {
        guard let model, !busy else { return }
        stop()
        rendering = voice.id
        busy = true
        let id = voice.id
        let samples = await Task.detached(priority: .userInitiated) {
            (try? model.synthesize(text: text, voice: id)) ?? []
        }.value
        busy = false
        guard rendering == voice.id else { return }
        rendering = nil
        speaking = voice.id
        await playSamples(samples, id: voice.id)
    }

    private func playSamples(_ samples: [Float], id: String) async {
        guard speaking == id, !samples.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
            speaking = nil
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData?[0].update(from: source.baseAddress!, count: samples.count)
        }
        if !attached {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            attached = true
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        if !engine.isRunning { try? engine.start() }
        node.scheduleBuffer(buffer) { [weak self] in
            Task { @MainActor in if self?.speaking == id { self?.speaking = nil } }
        }
        node.play()
    }

    func stop() {
        node.stop()
        speaking = nil
        rendering = nil
    }

    /// Leaving the page: stop, and let other apps' audio carry on.
    func finish() {
        stop()
        if engine.isRunning { engine.stop() }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    var downloadedBefore: Bool { UserDefaults.standard.bool(forKey: "naturalVoicesDownloaded") }
}

// MARK: - Reading chat replies aloud (0.60.0)
//
// Added beside the samples above, which are unchanged: a reply is read sentence by sentence (Kokoro takes short
// pieces), each made while the one before plays, so there's no pause between them. Runs on the phone; no text is sent.

extension NaturalVoices {
    /// The Kokoro voice chosen for chat replies (kept in UserDefaults; Heart unless changed).
    static var chatVoice: Voice {
        get {
            let id = UserDefaults.standard.string(forKey: "chatVoice") ?? "af_heart"
            return voices.first { $0.id == id } ?? voices[0]
        }
        set { UserDefaults.standard.set(newValue.id, forKey: "chatVoice") }
    }

    /// Plain words to read: Markdown marks, figure tokens and bare links taken out.
    nonisolated static func spokenText(_ text: String) -> String {
        var t = FigureMarkup.plainText(text)
        // [label](link) → label
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        // Heading marks, list bullets and emphasis.
        t = t.replacingOccurrences(of: #"(?m)^\s{0,3}#{1,6}\s*"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?m)^\s*[-*•]\s+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[*_`~]+"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Short pieces for Kokoro: whole sentences, joined up to about 220 characters; a longer sentence is cut at
    /// commas, then at spaces.
    nonisolated static func pieces(_ text: String, limit: Int = 220) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
            if let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { sentences.append(s) }
        }
        var out: [String] = []
        var current = ""
        func flush() { if !current.isEmpty { out.append(current); current = "" } }
        for sentence in sentences {
            if sentence.count > limit {
                flush()
                var piece = ""
                for word in sentence.split(separator: " ") {
                    if piece.count + word.count + 1 > limit { out.append(piece); piece = "" }
                    piece += (piece.isEmpty ? "" : " ") + word
                }
                if !piece.isEmpty { out.append(piece) }
            } else if current.count + sentence.count + 1 > limit {
                flush()
                current = sentence
            } else {
                current += (current.isEmpty ? "" : " ") + sentence
            }
        }
        flush()
        return out
    }

    /// Reads a whole reply in a voice, replacing anything already playing. `id` names what's being read, so a
    /// button can show Stop for its own reply.
    func read(_ text: String, id: String, voice: Voice) async {
        guard let model else { return }
        stop()
        let pieces = Self.pieces(Self.spokenText(text))
        guard !pieces.isEmpty else { return }
        reading = id
        rendering = voice.id
        let voiceID = voice.id
        var next: Task<[Float], Never>? = Task.detached(priority: .userInitiated) {
            (try? model.synthesize(text: pieces[0], voice: voiceID)) ?? []
        }
        for i in pieces.indices {
            guard reading == id, let task = next else { return }
            let samples = await task.value
            // Start making the next piece while this one plays.
            next = i + 1 < pieces.count ? Task.detached(priority: .userInitiated) {
                (try? model.synthesize(text: pieces[i + 1], voice: voiceID)) ?? []
            } : nil
            guard reading == id else { return }
            rendering = nil
            await playAndWait(samples)
        }
        if reading == id { reading = nil }
    }

    /// Stops a reply being read (and anything else this plays).
    func stopReading() {
        reading = nil
        stop()
    }

    private func playAndWait(_ samples: [Float]) async {
        guard !samples.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData?[0].update(from: source.baseAddress!, count: samples.count)
        }
        if !attached {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            attached = true
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        if !engine.isRunning { try? engine.start() }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in done.resume() }
            node.play()
        }
    }
}
