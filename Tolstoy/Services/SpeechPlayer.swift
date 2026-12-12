import AVFoundation
import Foundation
import MediaPlayer
import UIKit
import Observation

/// Reads a book aloud with Apple's on-device voices, paragraph by paragraph.
/// Saves the position after every paragraph so listening resumes where it stopped.
@MainActor
@Observable
final class SpeechPlayer: NSObject {
    private(set) var bookID: UUID?
    private(set) var isPlaying = false
    private(set) var position: ReadingPosition = .start
    private(set) var notice: String?
    /// Listening reached a page still being converted; it carries on by itself when that page is ready.
    private(set) var waitingForPage: Int?
    /// Whether a book is converting or in line to convert (set by the app from the conversion queue).
    @ObservationIgnored var isBeingConverted: (UUID) -> Bool = { _ in false }
    /// The words being spoken right now, and the range of the current word within them (for read-along).
    private(set) var spokenText: String?
    private(set) var spokenRange: NSRange?
    /// The sleep timer, and seconds until it stops listening (updated each second while set).
    private(set) var sleepTimer: SleepTimerChoice = .off
    private(set) var sleepRemaining: TimeInterval?

    @ObservationIgnored private var sleepDeadline: Date?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var pausedAt: Date?
    @ObservationIgnored private var speakingSince: Date?
    @ObservationIgnored private var stoppedByTimerAt: Date?
    @ObservationIgnored private let shakes = ShakeWatcher()
    /// Set while the sleep timer pauses, so the log shows "Sleep timer stopped" rather than a pause as well.
    @ObservationIgnored private var pausingForTimer = false

    private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var currentUtterance: AVSpeechUtterance?
    private let library: Library
    private let settings: AppSettings

    init(library: Library, settings: AppSettings) {
        self.library = library
        self.settings = settings
        super.init()
        synthesizer.delegate = self
        configureRemoteCommands()
        library.onPageConverted = { [weak self] bookID, index in self?.pageConverted(bookID: bookID, index: index) }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                // A phone call or alarm stops speech; show it as paused so Play resumes from the same place.
                if raw == AVAudioSession.InterruptionType.began.rawValue { self?.pause() }
            }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                // Headphones unplugged or disconnected: pause rather than carry on through the speaker.
                if raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
            }
        }
        NotificationCenter.default.addObserver(forName: .deviceDidShake, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.extendSleepTimer() }
        }
    }

    // MARK: Controls

    func isActive(for id: UUID) -> Bool { bookID == id }

    func play(bookID: UUID, from start: ReadingPosition? = nil) {
        library.markOpened(bookID)
        guard let book = library.book(id: bookID) else { return }
        stopSpeaking()
        self.bookID = bookID
        position = start ?? book.position
        library.record(ListenEvent(kind: .play, position: position), for: bookID)
        notice = nil
        waitingForPage = nil
        activateAudioSession()
        speakCurrent()
    }

    func pause() {
        // A pause while waiting for a page cancels the wait, so speech doesn't start later on its own.
        if waitingForPage != nil {
            waitingForPage = nil
            notice = nil
        }
        guard isPlaying else { return }
        synthesizer.pauseSpeaking(at: .word)
        isPlaying = false
        pausedAt = Date()
        accountListening()
        if let bookID, !pausingForTimer { library.record(ListenEvent(kind: .pause, position: position), for: bookID) }
        updateNowPlaying()
    }

    func resume() {
        guard let bookID else { return }
        let longPause = pausedAt.map { Date().timeIntervalSince($0) >= Self.smartRewindAfter } ?? false
        pausedAt = nil
        if synthesizer.isPaused && !(longPause && settings.smartRewind) {
            activateAudioSession()
            synthesizer.continueSpeaking()
            isPlaying = true
            speakingSince = Date()
            library.record(ListenEvent(kind: .play, position: position), for: bookID)
            updateNowPlaying()
        } else {
            // After a long pause, start the paragraph again so the thread isn't lost mid-sentence.
            play(bookID: bookID, from: position)
        }
    }

    /// Pauses of this many seconds or more start the paragraph again on resume (when smart rewind is on).
    static let smartRewindAfter: TimeInterval = 120

    /// Moves back or forward by paragraphs, crossing into the previous or next page or chapter.
    func skipParagraphs(_ delta: Int) {
        guard let bookID, let book = library.book(id: bookID) else { return }
        jump(to: Self.position(book: book, from: position, movingParagraphs: delta))
    }

    nonisolated static func position(book: Book, from start: ReadingPosition, movingParagraphs delta: Int) -> ReadingPosition {
        func count(_ page: Int) -> Int { book.pages[safe: page]?.text.map { TextChunker.chunks(from: $0).count } ?? 0 }
        var page = start.page
        var chunk = start.chunk + delta
        while chunk < 0 {
            guard page > 0 else { return ReadingPosition(page: 0, chunk: 0) }
            page -= 1
            chunk += max(count(page), 1)
        }
        while chunk >= max(count(page), 1) {
            guard page + 1 < book.pageCount else { return ReadingPosition(page: page, chunk: max(count(page) - 1, 0)) }
            chunk -= max(count(page), 1)
            page += 1
        }
        return ReadingPosition(page: page, chunk: chunk)
    }

    /// Goes to a spot in the book, playing from there if this book is already playing.
    func go(to target: ReadingPosition, in bookID: UUID) {
        if self.bookID == bookID {
            jump(to: target)
        } else {
            library.setPosition(bookID: bookID, position: target)
        }
    }

    // MARK: Sleep timer

    func setSleepTimer(_ choice: SleepTimerChoice) {
        sleepTimer = choice
        stoppedByTimerAt = nil
        if case .minutes(let m) = choice { sleepDeadline = Date().addingTimeInterval(TimeInterval(m * 60)) } else { sleepDeadline = nil }
        timerTask?.cancel()
        guard choice != .off else { sleepRemaining = nil; shakes.stop(); return }
        if settings.shakeToExtend { shakes.start() }
        tick()
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.tick()
            }
        }
    }

    /// A shake adds ten minutes to a running timer, or starts listening again for ten minutes just after it stopped.
    /// Turning shake on or off takes effect at once while a timer runs.
    func refreshShakeWatcher() {
        if settings.shakeToExtend && sleepTimer != .off { shakes.start() } else if sleepTimer != .off { shakes.stop() }
    }

    func extendSleepTimer() {
        guard settings.shakeToExtend else { return }
        if case .minutes = sleepTimer, let deadline = sleepDeadline {
            sleepDeadline = deadline.addingTimeInterval(600)
            tick()
        } else if let stopped = stoppedByTimerAt, Date().timeIntervalSince(stopped) < 300 {
            setSleepTimer(.minutes(10))
            resume()
        }
    }

    private func tick() {
        switch sleepTimer {
        case .off:
            sleepRemaining = nil
        case .minutes:
            guard var deadline = sleepDeadline else { return }
            if !isPlaying {
                deadline = deadline.addingTimeInterval(1)   // the timer only runs while listening
                sleepDeadline = deadline
            }
            let left = deadline.timeIntervalSinceNow
            sleepRemaining = max(0, left)
            if left <= 0 { sleepTimerFired() }
        case .endOfUnit:
            if let bookID, let book = library.book(id: bookID) {
                let span = library.section(for: bookID, page: position.page)?.section.pages
                sleepRemaining = ListeningTime.estimate(book: book, at: position, speed: settings.speedMultiplier, section: span).unitLeft
            }
        }
    }

    private func sleepTimerFired() {
        sleepTimer = .off
        sleepDeadline = nil
        sleepRemaining = nil
        timerTask?.cancel()
        stoppedByTimerAt = Date()
        pausingForTimer = true
        pause()
        pausingForTimer = false
        if let bookID { library.record(ListenEvent(kind: .timerStopped, position: position), for: bookID) }
        notice = "The sleep timer stopped listening."
        // Keep listening for a shake for five minutes, then rest the sensor.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000_000)
            guard let self, self.sleepTimer == .off else { return }
            self.shakes.stop()
        }
    }

    /// Volume for the next paragraph: quieter in the sleep timer's last minute when fading is on.
    private var fadeVolume: Float {
        guard settings.fadeOut, let left = sleepRemaining, sleepTimer != .off else { return 1 }
        if left <= 30 { return 0.45 }
        if left <= 60 { return 0.7 }
        return 1
    }

    // MARK: Time spent listening

    private func accountListening() {
        if let since = speakingSince { library.logListening(seconds: Date().timeIntervalSince(since)) }
        speakingSince = isPlaying ? Date() : nil
    }

    func toggle(bookID: UUID) {
        if self.bookID == bookID {
            isPlaying ? pause() : resume()
        } else {
            play(bookID: bookID)
        }
    }

    /// Next chapter (or page, when the book has no chapters).
    func nextPage() {
        guard let bookID else { return }
        if let target = Self.nextSectionStart(in: library.sections(for: bookID), from: position) { jump(to: target) }
    }

    /// Back to the start of this chapter, or to the previous one if already at the start.
    func previousPage() {
        guard let bookID else { return }
        jump(to: Self.previousSectionStart(in: library.sections(for: bookID), from: position))
    }

    /// The next paragraph that would actually be spoken after `position`, skipping blank pages, pages that
    /// couldn't be converted and pictures with nothing to say. Nil at the end of the book or at a page not converted yet.
    nonisolated static func nextSpeakable(book: Book, after position: ReadingPosition, readsCaptions: Bool) -> ReadingPosition? {
        var page = position.page
        var chunk = position.chunk + 1
        while page < book.pageCount {
            let entry = book.pages[page]
            if entry.text == nil {
                guard entry.failedAttempts >= ConversionQueue.maxFailuresPerPage else { return nil }
            } else if let text = entry.text {
                let chunks = TextChunker.chunks(from: text)
                while chunk < chunks.count {
                    if spokenText(for: chunks[chunk], readsCaptions: readsCaptions) != nil {
                        return ReadingPosition(page: page, chunk: chunk)
                    }
                    chunk += 1
                }
            }
            page += 1
            chunk = 0
        }
        return nil
    }

    nonisolated static func nextSectionStart(in sections: [BookSection], from position: ReadingPosition) -> ReadingPosition? {
        guard let i = BookSections.index(of: position.page, in: sections), i + 1 < sections.count else { return nil }
        return ReadingPosition(page: sections[i + 1].pages.lowerBound, chunk: 0)
    }

    nonisolated static func previousSectionStart(in sections: [BookSection], from position: ReadingPosition) -> ReadingPosition {
        guard let i = BookSections.index(of: position.page, in: sections) else { return .start }
        let start = sections[i].pages.lowerBound
        if position.page > start || position.chunk > 0 { return ReadingPosition(page: start, chunk: 0) }
        return ReadingPosition(page: i > 0 ? sections[i - 1].pages.lowerBound : 0, chunk: 0)
    }

    func stop() {
        waitingForPage = nil
        if let bookID { WidgetBridge.update(library: library, bookID: bookID, position: position, isPlaying: false) }
        setSleepTimer(.off)
        stopSpeaking()
        isPlaying = false
        accountListening()
        spokenText = nil
        spokenRange = nil
        bookID = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        releaseAudioSession()
    }

    private func jump(to target: ReadingPosition) {
        guard let bookID else { return }
        if target != position { library.record(ListenEvent(kind: .moved, position: target, from: position), for: bookID) }
        let wasPlaying = isPlaying
        stopSpeaking()
        waitingForPage = nil
        position = target
        library.setPosition(bookID: bookID, position: target)
        if wasPlaying { speakCurrent() } else { updateNowPlaying() }
    }

    // MARK: Speaking

    private func stopSpeaking() {
        currentUtterance = nil
        spokenRange = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// Speaks the chunk at `position`, skipping forward past empty pages.
    private func speakCurrent() {
        guard let bookID, let book = library.book(id: bookID) else { return }

        var page = position.page
        var chunk = position.chunk
        while page < book.pageCount {
            if book.pages[page].text == nil, book.pages[page].failedAttempts >= ConversionQueue.maxFailuresPerPage {
                // A page that couldn't be converted: skip it rather than stopping.
                page += 1
                chunk = 0
                continue
            }
            guard let text = book.pages[page].text else {
                // Reached a page that hasn't been converted yet. If it's on its way, wait and carry on when it arrives.
                let coming = isBeingConverted(bookID)
                finishListening(at: ReadingPosition(page: page, chunk: 0),
                                message: coming ? Self.waitingMessage(page: page) : Self.notConvertedMessage(page: page))
                waitingForPage = coming ? page : nil
                return
            }
            let chunks = TextChunker.chunks(from: text)
            while chunk < chunks.count {
                guard let spoken = SpeechPlayer.spokenText(for: chunks[chunk], readsCaptions: settings.readsCaptions) else {
                    chunk += 1   // a picture with nothing to say: skip it
                    continue
                }
                position = ReadingPosition(page: page, chunk: chunk)
                library.setPosition(bookID: bookID, position: position)
                speak(spoken)
                return
            }
            page += 1
            chunk = 0
        }
        finishListening(at: .start, message: Self.endOfBook)
    }

    /// What to say for a reading chunk. Pictures say "Figure." plus the caption, or nothing.
    nonisolated static func spokenText(for chunk: String, readsCaptions: Bool) -> String? {
        guard let figure = FigureMarkup.token(in: chunk) else { return chunk }
        guard readsCaptions, !figure.caption.isEmpty else { return nil }
        return "Figure. \(figure.caption)"
    }

    private func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = settings.speechRate
        utterance.postUtteranceDelay = 0.25
        utterance.volume = fadeVolume
        if let id = settings.voiceIdentifier, let voice = AVSpeechSynthesisVoice(identifier: id) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        }
        currentUtterance = utterance
        spokenText = text
        spokenRange = nil
        isPlaying = true
        if speakingSince == nil { speakingSince = Date() }
        synthesizer.speak(utterance)
        updateNowPlaying()
    }

    private func finishListening(at newPosition: ReadingPosition, message: String) {
        isPlaying = false
        accountListening()
        if message == Self.endOfBook, let bookID {
            if !library.isFinished(bookID) { library.setFinished(bookID, true) }
            library.record(ListenEvent(kind: .finished, position: position), for: bookID)
        }
        position = newPosition
        notice = message
        if let bookID { library.setPosition(bookID: bookID, position: newPosition) }
        updateNowPlaying()
        releaseAudioSession()
    }

    static let endOfBook = "End of book."

    nonisolated static func notConvertedMessage(page: Int) -> String {
        "Page \(page + 1) isn't converted yet. Tap Continue converting on the book's page, then play again."
    }

    nonisolated static func waitingMessage(page: Int) -> String {
        "Waiting for page \(page + 1) to convert. Listening carries on when it's ready. Converting pauses when your iPhone locks, so open Tolstoy to keep it going."
    }

    /// A page finished converting. If listening was waiting for it, carry on from there.
    private func pageConverted(bookID converted: UUID, index: Int) {
        guard converted == bookID, let waiting = waitingForPage, index == waiting, position.page == waiting else { return }
        resumeIfWaiting()
    }

    /// Carries on after a wait, once the page is ready (or given up on). In the background the audio may not be
    /// allowed to start, so it stays waiting and tries again when Tolstoy is opened.
    func resumeIfWaiting() {
        guard let waiting = waitingForPage, let bookID, let book = library.book(id: bookID),
              let page = book.pages[safe: waiting] else { return }
        let ready = page.text != nil || page.failedAttempts >= ConversionQueue.maxFailuresPerPage
        guard ready, UIApplication.shared.applicationState == .active, activateAudioSession() else { return }
        waitingForPage = nil
        notice = nil
        speakCurrent()
    }

    private func advance(after utterance: AVSpeechUtterance) {
        guard utterance === currentUtterance else { return }
        accountListening()
        if case .endOfUnit = sleepTimer, let bookID, let book = library.book(id: bookID) {
            let sections = library.sections(for: bookID)
            let here = BookSections.index(of: position.page, in: sections)
            let next = Self.nextSpeakable(book: book, after: position, readsCaptions: settings.readsCaptions)
            // Stop when the next thing to be spoken is in another chapter (blank pages in between are skipped).
            let crosses = next.map { BookSections.index(of: $0.page, in: sections) != here } ?? true
            if crosses {
                // Nothing left to speak and no page still waiting to convert: the end of the book.
                let waiting = book.pages.contains { $0.index > position.page && $0.text == nil
                    && $0.failedAttempts < ConversionQueue.maxFailuresPerPage }
                if next == nil && !waiting {
                    // The timer ran to the very end: finish the book as usual.
                    sleepTimerFired()
                    stoppedByTimerAt = nil   // a shake shouldn't restart the book from the beginning
                    finishListening(at: .start, message: Self.endOfBook)
                    return
                }
                // End of this chapter: stop here, ready to start the next one.
                let start = next.flatMap { n in BookSections.index(of: n.page, in: sections).map { sections[$0].pages.lowerBound } }
                let target = ReadingPosition(page: start ?? min(position.page + 1, max(book.pageCount - 1, 0)), chunk: 0)
                currentUtterance = nil
                position = target
                library.setPosition(bookID: bookID, position: target)
                sleepTimerFired()
                isPlaying = false
                updateNowPlaying()
                releaseAudioSession()
                return
            }
        }
        position = ReadingPosition(page: position.page, chunk: position.chunk + 1)
        speakCurrent()
    }

    fileprivate func willSpeak(_ range: NSRange, of utterance: AVSpeechUtterance) {
        guard utterance === currentUtterance else { return }
        spokenRange = range
    }

    // MARK: Audio session and lock screen

    /// Lets other audio (the reader's music or podcast) resume after listening stops.
    private func releaseAudioSession() {
        // Give the synthesizer a moment to wind down; iOS refuses to deactivate while audio is still playing.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !self.isPlaying else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    @discardableResult
    private func activateAudioSession() -> Bool {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        do {
            try session.setActive(true)
            return true
        } catch {
            return false
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, let id = self.bookID else { return }
                self.toggle(bookID: id)
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextPage() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousPage() }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let bookID, let book = library.book(id: bookID) else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        WidgetBridge.update(library: library, bookID: bookID, position: position, isPlaying: isPlaying)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: book.title,
            MPMediaItemPropertyArtist: "\(library.unitName(for: bookID)) \(position.page + 1) of \(book.pageCount)",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }
}

extension SpeechPlayer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.advance(after: utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        Task { @MainActor in self.willSpeak(characterRange, of: utterance) }
    }
}

extension Notification.Name {
    /// Posted when the phone is shaken (see ShakeDetector).
    static let deviceDidShake = Notification.Name("TolstoyDeviceDidShake")
}
