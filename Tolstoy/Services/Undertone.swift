import AVFoundation
import UIKit

/// Undertone: a barely audible room tone under the voice, made on the phone, warmer or darker with the passage's
/// mood. Off by default. Never with narrator audio, and off when Mono Audio is on.
@MainActor
final class Undertone {
    static let shared = Undertone()

    private let engine = AVAudioEngine()
    private let filter = AVAudioUnitEQ(numberOfBands: 1)
    private var source: AVAudioSourceNode?
    private var running = false
    /// Shared with the audio thread: the brown-noise state and a tiny random generator (real-time safe, no locks).
    private nonisolated(unsafe) static var last: Float = 0
    private nonisolated(unsafe) static var seed: UInt32 = 0x9E3779B9
    private var routeObserver: NSObjectProtocol?

    /// Keeps it far below the voice: the reader's slider goes up to this.
    static let ceiling: Float = 0.06

    func update(playing: Bool, narrator: Bool, enabled: Bool, volume: Double, mood: Double?) {
        let wanted = enabled && playing && !narrator && !UIAccessibility.isMonoAudioEnabled
        guard wanted else { stop(); return }
        start()
        engine.mainMixerNode.outputVolume = Float(min(max(volume, 0), 1)) * Self.ceiling
        // Warm passages open up a little; tense ones close in.
        let s = Float(min(max((mood ?? 0) * 2.5, -1), 1))
        filter.bands[0].frequency = 550 + 350 * s
    }

    private func start() {
        guard !running else { return }
        if source == nil {
            let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
            let node = AVAudioSourceNode(format: format) { _, _, frameCount, buffers -> OSStatus in
                let list = UnsafeMutableAudioBufferListPointer(buffers)
                for buffer in list {
                    let out = buffer.mData!.assumingMemoryBound(to: Float.self)
                    for i in 0..<Int(frameCount) {
                        // Brown noise: soft and low, like a quiet room.
                        // xorshift32: no allocation or locking on the audio thread.
                        Undertone.seed ^= Undertone.seed << 13
                        Undertone.seed ^= Undertone.seed >> 17
                        Undertone.seed ^= Undertone.seed << 5
                        let white = Float(Undertone.seed) / Float(UInt32.max) * 2 - 1
                        Undertone.last = (Undertone.last + 0.02 * white) / 1.02
                        out[i] = Undertone.last * 3.5
                    }
                }
                return noErr
            }
            let band = filter.bands[0]
            band.filterType = .lowPass
            band.frequency = 550
            band.bypass = false
            engine.attach(node)
            engine.attach(filter)
            engine.connect(node, to: filter, format: format)
            engine.connect(filter, to: engine.mainMixerNode, format: format)
            source = node
            // Headphones in or out stop the engine; start it again so the tone doesn't go silent.
            routeObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                   object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.running else { return }
                    self.running = false
                    self.start()
                }
            }
        }
        engine.mainMixerNode.outputVolume = 0
        do { try engine.start(); running = true } catch { running = false }
    }

    func stop() {
        guard running else { return }
        engine.pause()
        running = false
    }
}
