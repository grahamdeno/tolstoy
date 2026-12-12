import CoreMotion
import Foundation

/// Notices a firm shake of the phone, even with the screen locked while listening, so the sleep timer
/// can be extended without looking. Runs only while a sleep timer is set or has just stopped.
/// Raw accelerometer readings need no permission and never leave the phone.
@MainActor
final class ShakeWatcher {
    private let motion = CMMotionManager()
    private var lastShake = Date.distantPast
    /// Times of recent strong readings; a shake is several within about a second.
    private var peaks: [Date] = []
    nonisolated static let peaksNeeded = 3
    nonisolated static let window: TimeInterval = 1.2

    /// True when enough strong readings fall inside the window ending at `now`.
    nonisolated static func isShakeGesture(peaks: [Date], now: Date) -> Bool {
        peaks.filter { now.timeIntervalSince($0) <= window }.count >= peaksNeeded
    }
    private(set) var isRunning = false

    /// A reading above this many g counts as a shake.
    nonisolated static let threshold = 2.3

    nonisolated static func isShake(x: Double, y: Double, z: Double) -> Bool {
        (x * x + y * y + z * z).squareRoot() > threshold
    }

    func start() {
        guard !isRunning, motion.isAccelerometerAvailable else { return }
        isRunning = true
        motion.accelerometerUpdateInterval = 0.1
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let a = data?.acceleration else { return }
            MainActor.assumeIsolated {
                guard let self, Self.isShake(x: a.x, y: a.y, z: a.z) else { return }
                let now = Date()
                self.peaks = self.peaks.filter { now.timeIntervalSince($0) <= Self.window } + [now]
                // A jog, a bump in the car or setting the phone down gives one or two peaks, not three in a second.
                guard Self.isShakeGesture(peaks: self.peaks, now: now), now.timeIntervalSince(self.lastShake) > 2 else { return }
                self.lastShake = now
                self.peaks.removeAll()
                NotificationCenter.default.post(name: .deviceDidShake, object: nil)
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        motion.stopAccelerometerUpdates()
        isRunning = false
    }
}
