import AVFoundation
import CoreML
import Foundation
import ChatterboxTTS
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
    /// Chatterbox: bigger and slower, better emphasis. It speaks in the voice of a short reference clip, made here
    /// by a Kokoro voice, so no real person's voice is copied.
    private(set) var chatterboxState: State = .notDownloaded
    private(set) var speaking: String?
    private(set) var rendering: String?
    private var model: KokoroTTSModel?
    private var chatterbox: ChatterboxTTSModel?
    /// Set while a voice is being made; cleared only when that work returns, so two never run at once.
    private(set) var busy = false

    /// Chatterbox needs a phone with 8 GB of memory or more (the iPhone 15 Pro and later); on smaller phones iOS
    /// would close the app while it loads.
    static var chatterboxFits: Bool { ProcessInfo.processInfo.physicalMemory >= 7_000_000_000 }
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

    var chatterboxDownloadedBefore: Bool { UserDefaults.standard.bool(forKey: "chatterboxDownloaded") }

    /// Downloads (first time, about 1.3 GB) and loads Chatterbox.
    func prepareChatterbox() async {
        guard Self.chatterboxFits, chatterbox == nil, chatterboxState != .downloading else { return }
        chatterboxState = .downloading
        do {
            chatterbox = try await ChatterboxTTSModel.fromPretrained(offlineMode: chatterboxDownloadedBefore)
            UserDefaults.standard.set(true, forKey: "chatterboxDownloaded")
            chatterboxState = .ready
        } catch {
            if chatterboxDownloadedBefore {
                UserDefaults.standard.set(false, forKey: "chatterboxDownloaded")
                chatterboxState = .notDownloaded
            } else {
                chatterboxState = .failed("Chatterbox couldn't be downloaded. Check your connection and try again.")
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

    /// Reads the text with Chatterbox in the given Kokoro voice's character (that voice reads a reference line,
    /// and Chatterbox takes on its voice with its own, more expressive delivery).
    func playChatterbox(_ text: String, like voice: Voice) async {
        guard let model, let chatterbox, !busy else { return }
        stop()
        let key = "chatterbox:" + voice.id
        rendering = key
        busy = true
        let id = voice.id
        let samples = await Task.detached(priority: .userInitiated) { () -> [Float] in
            let reference = (try? model.synthesize(
                text: "It was a quiet evening, and the house was full of books, letters and old photographs.", voice: id)) ?? []
            guard !reference.isEmpty else { return [] }
            return (try? chatterbox.clone(referenceSamples: reference, sampleRate: 24_000, text: text,
                                          languageId: "en", exaggeration: 0.6)) ?? []
        }.value
        busy = false
        guard rendering == key else { return }
        rendering = nil
        speaking = key
        await playSamples(samples, id: key)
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
