import AVFoundation

/// A very quiet two-note chime, made on the phone (no sound file), for the Drift check.
@MainActor
enum SoftChime {
    private static var player: AVAudioPlayer?
    private static let sound = wav()

    static func play(volume: Float = 0.12) {
        guard let data = sound else { return }
        player = try? AVAudioPlayer(data: data)
        player?.volume = volume
        player?.play()
    }

    /// 0.9 seconds: two soft sine notes with a gentle fade, mono 16-bit at 22,050 Hz.
    nonisolated static func wav(sampleRate: Int = 22_050) -> Data? {
        let notes: [(freq: Double, start: Double, length: Double)] = [(660, 0, 0.5), (880, 0.35, 0.55)]
        let total = Int(Double(sampleRate) * 0.9)
        var samples = [Int16](repeating: 0, count: total)
        for note in notes {
            let first = Int(note.start * Double(sampleRate)), count = Int(note.length * Double(sampleRate))
            for i in 0..<count where first + i < total {
                let t = Double(i) / Double(sampleRate)
                // Fade in, decay, and reach zero at the note's end so it never clicks.
                let envelope = min(1, t / 0.02) * exp(-t * 5) * min(1, (note.length - t) / 0.05)
                let value = sin(2 * .pi * note.freq * t) * envelope * 0.5
                samples[first + i] = Int16(clamping: Int(Double(samples[first + i]) + value * Double(Int16.max)))
            }
        }
        var data = Data()
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + bytes).littleEndian)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian); append(UInt16(1).littleEndian)
        append(UInt32(sampleRate).littleEndian); append(UInt32(sampleRate * 2).littleEndian)
        append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
        data.append(contentsOf: Array("data".utf8)); append(bytes.littleEndian)
        for s in samples { append(s.littleEndian) }
        return data
    }
}
