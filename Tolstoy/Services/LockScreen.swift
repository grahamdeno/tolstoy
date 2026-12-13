import ActivityKit
import SwiftUI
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
        let state = TolstoyActivityAttributes.ContentState(mode: .listening, sentence: shown, place: place,
                                                           playing: playing, timerEnd: timerEnd, late: isLate())
        if let current = listening, current.attributes.bookID == bookID {
            guard current.content.state != state else { return }
            lastSentence = shown
            Task { await current.update(ActivityContent(state: state, staleDate: nil)) }
        } else {
            endListening()
            lastSentence = shown
            listening = try? Activity.request(attributes: TolstoyActivityAttributes(bookID: bookID, title: title),
                                              content: ActivityContent(state: state, staleDate: nil), pushType: nil)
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
            Task { await current.update(ActivityContent(state: state, staleDate: nil)) }
        } else {
            endConverting()
            converting = try? Activity.request(attributes: TolstoyActivityAttributes(bookID: bookID, title: title),
                                               content: ActivityContent(state: state, staleDate: nil), pushType: nil)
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

    static func notifyReady(title: String, bookID: UUID) {
        let content = UNMutableNotificationContent()
        content.title = "Ready to read"
        content.body = "\(title) has been turned into text."
        content.sound = .default
        content.userInfo = ["book": bookID.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ready-\(bookID)", content: content, trigger: nil))
    }
}

/// Watches listening and converting, and drives Undertone and the Lock Screen from it. Applied once, at the root.
struct ListeningExtras: ViewModifier {
    @Environment(SpeechPlayer.self) private var player
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(ConversionQueue.self) private var conversion

    private var mood: Double? {
        guard let id = player.bookID else { return nil }
        return library.mood(for: id)?.score(at: player.position)
    }

    private var convertingDone: Int {
        conversion.activeBookID.flatMap { library.book(id: $0)?.convertedCount } ?? 0
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: player.isPlaying) { _, _ in refreshSound(); refreshBedside() }
            .onChange(of: player.spokenText) { _, _ in refreshSound(); refreshBedside() }
            .onChange(of: player.sleepRemaining == nil) { _, _ in refreshBedside() }
            .onChange(of: settings.undertone) { _, on in if on, let id = player.bookID { library.refreshMood(for: id) }; refreshSound() }
            .onChange(of: settings.undertoneVolume) { _, _ in refreshSound() }
            .onChange(of: settings.lockScreenSentence) { _, _ in refreshBedside() }
            .onChange(of: settings.lockScreenProgress) { _, on in if on { LockScreen.askForNotifications() }; refreshConverting() }
            .onChange(of: convertingDone) { _, _ in refreshConverting() }
            .onChange(of: conversion.activeBookID) { old, _ in
                // A book that just finished converting: tell the reader it's ready.
                if settings.lockScreenProgress, let old, let book = library.book(id: old), book.isFullyConverted {
                    LockScreen.notifyReady(title: book.title, bookID: old)
                    library.refreshMood(for: old)
                }
                refreshConverting()
            }
    }

    private func refreshSound() {
        Undertone.shared.update(playing: player.isPlaying, narrator: player.isNarrating, enabled: settings.undertone,
                                volume: settings.undertoneVolume, mood: mood)
    }

    private func refreshBedside() {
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
                                   timerEnd: player.sleepRemaining.map { Date().addingTimeInterval($0) })
    }

    private func refreshConverting() {
        let id = conversion.activeBookID
        let book = id.flatMap { library.book(id: $0) }
        LockScreen.updateConverting(enabled: settings.lockScreenProgress, bookID: id, title: book?.title ?? "",
                                    done: book?.convertedCount ?? 0, total: book?.pageCount ?? 0)
    }
}
