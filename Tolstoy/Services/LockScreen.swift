import ActivityKit
import SwiftUI
import UIKit
import UserNotifications

/// Bedside and converting progress as Live Activities, plus the "ready" notification. Everything is local: activities
/// are started and updated by the app on the phone (no push), and the notification is scheduled on the phone.
@MainActor
enum LockScreen {
    private static var listening: Activity<TolstoyActivityAttributes>?
    private static var converting: Activity<TolstoyActivityAttributes>?
    private static var lastSentence = ""

    /// Late at night: 10 pm to 6 am.
    static func isLate(_ date: Date = Date()) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        return hour >= 22 || hour < 6
    }

    // MARK: Bedside

    static func updateListening(enabled: Bool, bookID: UUID?, title: String, sentence: String?, place: String,
                                playing: Bool, timerEnd: Date?) {
        guard enabled, let bookID, ActivityAuthorizationInfo().areActivitiesEnabled else { endListening(); return }
        // One update per paragraph at most: the sentence shown is the paragraph's opening.
        let shown = sentence.map(VoiceSheet.firstSentence) ?? lastSentence
        // Stale (title only, no words) 20 minutes after the last update while playing, 15 minutes after a pause.
        // The widget hides the sentence by itself, even with the app suspended or closed.
        let stale = Date().addingTimeInterval((playing ? 20 : 15) * 60)
        let state = TolstoyActivityAttributes.ContentState(mode: .listening, sentence: shown, place: place,
                                                           playing: playing, timerEnd: timerEnd, late: isLate())
        if let current = listening, current.attributes.bookID == bookID {
            guard current.content.state != state else { return }
            lastSentence = shown
            Task { await current.update(ActivityContent(state: state, staleDate: stale)) }
        } else {
            endListening()
            // iOS starts activities only from the foreground; from CarPlay or the Lock Screen it waits for the next open.
            guard UIApplication.shared.applicationState == .active, playing else { return }
            lastSentence = shown
            listening = try? Activity.request(attributes: TolstoyActivityAttributes(bookID: bookID, title: title),
                                              content: ActivityContent(state: state, staleDate: stale), pushType: nil)
        }
    }

    static func endListening() {
        guard let current = listening else { return }
        listening = nil
        Task { await current.end(nil, dismissalPolicy: .immediate) }
    }

    // MARK: Converting

    static func updateConverting(enabled: Bool, bookID: UUID?, title: String, done: Int, total: Int) {
        guard enabled, let bookID, ActivityAuthorizationInfo().areActivitiesEnabled else { endConverting(); return }
        let state = TolstoyActivityAttributes.ContentState(mode: .converting, done: done, total: total)
        if let current = converting, current.attributes.bookID == bookID {
            guard current.content.state != state else { return }
            Task { await current.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(20 * 60))) }
        } else {
            endConverting()
            guard UIApplication.shared.applicationState == .active else { return }
            converting = try? Activity.request(attributes: TolstoyActivityAttributes(bookID: bookID, title: title),
                                               content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(20 * 60)), pushType: nil)
        }
    }

    static func endConverting() {
        guard let current = converting else { return }
        converting = nil
        Task { await current.end(nil, dismissalPolicy: .default) }
    }

    // MARK: Ready notification

    /// Asked once, when the reader turns on Lock Screen progress.
    static func askForNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// A free book that finished downloading in the background (from 0.48.0), under the same setting.
    static func notifyAdded(_ line: String, bookID: UUID) {
        let content = UNMutableNotificationContent()
        content.title = "Added to your library"
        content.body = line
        content.sound = .default
        content.userInfo = ["book": bookID.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "added-\(bookID)", content: content, trigger: nil))
    }

    static func notifyReady(title: String, bookID: UUID) {
        let content = UNMutableNotificationContent()
        content.title = "Ready to read"
        content.body = "\(title) has been turned into text."
        content.sound = .default
        content.userInfo = ["book": bookID.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ready-\(bookID)", content: content, trigger: nil))
    }
}

/// Drives Undertone and the Lock Screen from the player and the conversion queue themselves (not from a view), so
/// they keep up with the screen locked, from CarPlay and from the Lock Screen controls.
@MainActor
enum ListeningHooks {
    static weak var player: SpeechPlayer?
    static weak var library: Library?
    static weak var settings: AppSettings?
    static weak var conversion: ConversionQueue?
    static weak var echoes: Echoes?
    private static var pausedEnd: Task<Void, Never>?
    private static var lastConvertUpdate = Date.distantPast
    private static var lastPercent = -1

    /// At launch: activities left by a previous run (a crash, or the app being closed) are ended.
    static func start() {
        for activity in Activity<TolstoyActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Called by the player when playing starts or stops, or a new paragraph begins.
    static func listeningChanged() {
        guard let player, let library, let settings else { return }
        let mood = player.bookID.flatMap { library.mood(for: $0)?.score(at: player.position) }
        Undertone.shared.update(playing: player.isPlaying, narrator: player.isNarrating, enabled: settings.undertone,
                                volume: settings.undertoneVolume, mood: mood)
        refreshBedside()
        if settings.echoes { echoes?.update(passage: player.spokenText, bookID: player.bookID, library: library) }
    }

    static func refreshBedside() {
        guard let player, let library, let settings else { return }
        let id = player.bookID
        let book = id.flatMap { library.book(id: $0) }
        let place: String = {
            guard let id, let book else { return "" }
            if library.hasChapters(id), let found = library.section(for: id, page: player.position.page) { return found.section.title }
            return "\(library.unitName(for: id)) \(player.position.page + 1) of \(book.pageCount)"
        }()
        LockScreen.updateListening(enabled: settings.lockScreenSentence && !player.isNarrating, bookID: id,
                                   title: book?.title ?? "", sentence: player.spokenText, place: place,
                                   playing: player.isPlaying,
                                   // The timer only counts while playing, so paused shows no countdown.
                                   timerEnd: player.isPlaying ? player.sleepRemaining.map { Date().addingTimeInterval($0) } : nil)
        // Paused for 15 minutes with the app running: take it off the Lock Screen (the stale date covers a suspended app).
        pausedEnd?.cancel()
        if !player.isPlaying {
            pausedEnd = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
                guard !Task.isCancelled, ListeningHooks.player?.isPlaying == false else { return }
                LockScreen.endListening()
            }
        }
    }

    /// Called by the conversion queue after each page and when a book is done. Lock Screen progress updates at most
    /// every 20 seconds or each whole percent.
    static func conversionChanged(finished: UUID? = nil) {
        guard let library, let settings, let conversion else { return }
        if let finished, let book = library.book(id: finished) {
            if settings.moodColours || settings.undertone { library.refreshMood(for: finished) }
            if settings.lockScreenProgress, book.isFullyConverted { LockScreen.notifyReady(title: book.title, bookID: finished) }
        }
        let id = conversion.activeBookID
        let book = id.flatMap { library.book(id: $0) }
        let percent = book.map { $0.convertedCount * 100 / max($0.pageCount, 1) } ?? -1
        guard id == nil || percent != lastPercent || Date().timeIntervalSince(lastConvertUpdate) > 20 else { return }
        lastPercent = percent
        lastConvertUpdate = Date()
        LockScreen.updateConverting(enabled: settings.lockScreenProgress, bookID: id, title: book?.title ?? "",
                                    done: book?.convertedCount ?? 0, total: book?.pageCount ?? 0)
    }
}

/// Settings changes (made with the app open) take effect at once.
struct ListeningExtras: ViewModifier {
    @Environment(SpeechPlayer.self) private var player
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings

    func body(content: Content) -> some View {
        content
            .onChange(of: settings.undertone) { _, on in
                if on, let id = player.bookID { library.refreshMood(for: id) }
                ListeningHooks.listeningChanged()
            }
            .onChange(of: settings.undertoneVolume) { _, _ in ListeningHooks.listeningChanged() }
            .onChange(of: settings.lockScreenSentence) { _, _ in ListeningHooks.refreshBedside() }
            .onChange(of: settings.lockScreenProgress) { _, on in
                if on { LockScreen.askForNotifications() }
                ListeningHooks.conversionChanged()
            }
    }
}
