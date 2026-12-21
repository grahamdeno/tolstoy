import AVFoundation
import Foundation
import Observation

/// A private record of what happened to the sound (0.71.0): plays and pauses and where they came from, calls,
/// directions, headphones and the car coming and going, stalls and failures. Kept on the phone only, the last 400
/// events, in `Application Support/listening-log.json`; never sent. The reader can share it from Settings when
/// something goes wrong on a drive, so it can be looked into instead of guessed at.
@MainActor
@Observable
final class ListeningLog {
    static let shared = ListeningLog()
    nonisolated static let limit = 400

    struct Entry: Codable, Equatable {
        var at: Date
        var text: String
    }

    private(set) var entries: [Entry] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("listening-log.json")
    }

    init() {
        if let url = Self.fileURL, let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = saved
        }
    }

    func add(_ text: String, at date: Date = Date()) {
        entries = Self.appending(Entry(at: date, text: text), to: entries)
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.save()
        }
    }

    nonisolated static func appending(_ entry: Entry, to list: [Entry]) -> [Entry] {
        Array((list + [entry]).suffix(limit))
    }

    func clear() {
        entries = []
        save()
    }

    private func save() {
        guard let url = Self.fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic])
    }

    /// The log as plain text, newest last, for the share sheet.
    var text: String {
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return entries.map { "\(format.string(from: $0.at))  \($0.text)" }.joined(separator: "\n")
    }

    /// Outputs in plain words ("AirPods or Bluetooth", "Car", "iPhone speaker").
    nonisolated static func ports(_ ports: [AVAudioSession.Port]) -> String {
        guard !ports.isEmpty else { return "nothing" }
        return ports.map { port -> String in
            switch port {
            case .carAudio: return "car"
            case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return "Bluetooth"
            case .headphones: return "headphones"
            case .builtInSpeaker: return "iPhone speaker"
            case .builtInReceiver: return "iPhone earpiece"
            case .airPlay: return "AirPlay"
            case .usbAudio: return "USB"
            default: return port.rawValue
            }
        }.joined(separator: " + ")
    }
}
