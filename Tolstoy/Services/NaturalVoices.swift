import AVFoundation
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

    private(set) var state: State = .notDownloaded
    private(set) var speaking: String?
    private var model: KokoroTTSModel?
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var attached = false

    /// Downloads (first time) and loads the voice model.
    func prepare() async {
        guard model == nil, state != .downloading else { return }
        state = .downloading
        do {
            model = try await KokoroTTSModel.fromPretrained()
            UserDefaults.standard.set(true, forKey: "naturalVoicesDownloaded")
            state = .ready
        } catch {
            state = .failed("The voices couldn't be downloaded. Check your connection and try again.")
        }
    }

    /// Reads the text in one voice, replacing anything already playing.
    func play(_ text: String, voice: Voice) async {
        guard let model else { return }
        stop()
        speaking = voice.id
        let samples: [Float]
        do {
            samples = try await model.synthesize(text: text, voice: voice.id)
        } catch {
            speaking = nil
            return
        }
        guard speaking == voice.id, !samples.isEmpty,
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
            Task { @MainActor in if self?.speaking == voice.id { self?.speaking = nil } }
        }
        node.play()
    }

    func stop() {
        node.stop()
        speaking = nil
    }

    /// Leaving the page: stop, and let other apps' audio carry on.
    func finish() {
        stop()
        if engine.isRunning { engine.stop() }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    var downloadedBefore: Bool { UserDefaults.standard.bool(forKey: "naturalVoicesDownloaded") }
}
