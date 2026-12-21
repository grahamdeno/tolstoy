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
    private(set) var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            // Strata: one sitting from play to pause or stop, saved once (not every paragraph).
            if isPlaying {
                sittingStart = Date()
            } else if let start = sittingStart, let bookID {
                library.recordSitting(bookID: bookID, start: start, end: Date(), at: position)
                sittingStart = nil
            }
            ListeningHooks.listeningChanged()
        }
    }
    private(set) var position: ReadingPosition = .start
    private(set) var notice: String?

    /// A line from elsewhere for the reader (0.57.0: a copy back from their folder that failed).
    func say(_ line: String) { notice = line }
    /// Listening reached a page still being converted; it carries on by itself when that page is ready.
    private(set) var waitingForPage: Int?
    /// Whether a book is converting or in line to convert (set by the app from the conversion queue).
    @ObservationIgnored var isBeingConverted: (UUID) -> Bool = { _ in false }
    /// The words being spoken right now, and the range of the current word within them (for read-along).
    private(set) var spokenText: String? {
        didSet { if spokenText != oldValue, spokenText != nil { ListeningHooks.listeningChanged() } }
    }
    private(set) var spokenRange: NSRange?
    /// The sleep timer, and seconds until it stops listening (updated each second while set).
    private(set) var sleepTimer: SleepTimerChoice = .off
    private(set) var sleepRemaining: TimeInterval?

    @ObservationIgnored private var sleepDeadline: Date?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var pausedAt: Date?
    @ObservationIgnored private var speakingSince: Date?
    @ObservationIgnored private var sittingStart: Date?
    @ObservationIgnored private var lastSittingSave = Date.distantPast
    @ObservationIgnored private var stoppedByTimerAt: Date?
    /// Drift: where listening was when the quiet check played. Cleared if the listener answers.
    @ObservationIgnored private var driftCandidate: ReadingPosition?
    @ObservationIgnored private var driftChecked = false
    /// Set while the Drift check waits for an answer, so Night Glass can pulse for anyone who can't hear the chime.
    private(set) var driftCheckActive = false
    @ObservationIgnored private let shakes = ShakeWatcher()
    /// Set while the sleep timer pauses, so the log shows "Sleep timer stopped" rather than a pause as well.
    @ObservationIgnored private var pausingForTimer = false

    /// Rebuilt if iOS resets its audio services (0.71.0), so a reset never leaves the voice silent until a relaunch.
    private var synthesizer = AVSpeechSynthesizer()
    /// Cloud voice audio for the current passage, when it is already on the phone.
    @ObservationIgnored private var cloudPlayer: AVAudioPlayer?
    /// Set when a saved Cloud file fails to play, so the same passage is read by the iPhone's voice instead of looping.
    @ObservationIgnored private var skipCloudOnce = false
    /// A tapped word to start from: the next time this paragraph is spoken, speech begins at this character offset.
    @ObservationIgnored private var startOffset: (position: ReadingPosition, offset: Int)?
    /// A sentence chosen while paused (Night Glass): the next resume speaks from it.
    @ObservationIgnored private var pausedStart: (position: ReadingPosition, offset: Int)?
    /// How far into the paragraph the current utterance begins, so read-along word marks line up with the paragraph.
    @ObservationIgnored private var spokenOffset = 0

    // Narrator: an audiobook's own recording, played instead of the Apple voice.
    @ObservationIgnored fileprivate var narrator: AVPlayer?
    @ObservationIgnored fileprivate var narratorTimeObserver: Any?
    @ObservationIgnored fileprivate var narratorEndObserver: NSObjectProtocol?
    @ObservationIgnored fileprivate var narratorSavedAt = Date.distantPast
    /// Set while a several-file audiobook is being joined; a newer choice (Stop, another book) replaces or clears it,
    /// so a join that finishes late never starts playing over that choice.
    @ObservationIgnored fileprivate var narratorLoadToken: UUID?
    /// The cover shown on the Lock Screen and the car's Now Playing, made once per book.
    @ObservationIgnored private var artwork: (bookID: UUID, art: MPMediaItemArtwork)?
    /// Where the narrator is, in seconds (for the scrubber and time labels).
    private(set) var audioSeconds: Double = 0
    /// The narrator's exact time now (for following word by word), not the once-a-second saved value.
    var narratorTime: Double { narrator.map { $0.currentTime().seconds }.flatMap { $0.isFinite ? $0 : nil } ?? audioSeconds }
    /// True while an audiobook's own recording is loaded.
    var isNarrating: Bool { narrator != nil }
    @ObservationIgnored private var currentUtterance: AVSpeechUtterance?
    /// 0.71.0: set when a call, Siri or directions paused the book, so it carries on when they end (if iOS says to).
    @ObservationIgnored private var interruptedWhilePlaying = false
    /// The paired ebook's place when the narrator paused (0.71.0), to tell real reading-on from a glance.
    @ObservationIgnored private var textPlaceAtPause: (textID: UUID, position: ReadingPosition)?
    @ObservationIgnored fileprivate var narratorStatusObservers: [NSKeyValueObservation] = []
    @ObservationIgnored fileprivate var narratorFailObserver: NSObjectProtocol?
    @ObservationIgnored fileprivate var narratorStallObserver: NSObjectProtocol?
    /// The next paragraph, already handed to the voice so it follows on without a gap.
    @ObservationIgnored private var queued: (utterance: AVSpeechUtterance, position: ReadingPosition, text: String)?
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
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let suspended = (note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt)
                == AVAudioSession.InterruptionReason.appWasSuspended.rawValue
            MainActor.assumeIsolated { self?.interrupted(began: raw == AVAudioSession.InterruptionType.began.rawValue,
                                                         shouldResume: options & AVAudioSession.InterruptionOptions.shouldResume.rawValue != 0,
                                                         suspended: suspended) }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let previous = (note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?
                .outputs.map(\.portType) ?? []
            let current = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
            MainActor.assumeIsolated {
                ListeningLog.shared.add("Sound moved: \(ListeningLog.ports(previous)) → \(ListeningLog.ports(current))")
                // Headphones, Bluetooth, the car or AirPlay went away: pause rather than carry on through the
                // phone's speaker. 0.69.2: decided by the outputs before and after, not only by the reason iOS
                // gives (a car or some Bluetooth devices disconnect with another reason, and the book kept going).
                if Self.shouldPauseOnRouteChange(reason: raw, previous: previous, current: current) {
                    self?.interruptedWhilePlaying = false
                    if self?.isPlaying == true { ListeningLog.shared.add("Paused: headphones or car disconnected") }
                    self?.pause()
                }
            }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.audioServicesReset() }
        }
        // 0.71.0: the place is saved the moment iOS ends the app (leaving the screen is handled by the app), not up to
        // ten seconds later.
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.savePlaceIfPlaying() }
        }
        NotificationCenter.default.addObserver(forName: .deviceDidShake, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.extendSleepTimer() }
        }
    }

    /// Outputs that are private to the listener or in a car: losing all of them means the sound would move to the
    /// phone itself.
    nonisolated static let personalOutputs: Set<AVAudioSession.Port> = [
        .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .carAudio, .airPlay, .usbAudio, .lineOut,
    ]

    /// Pause when the old route went to headphones, Bluetooth, the car or AirPlay and none of those is left, or when
    /// iOS says the old device became unavailable.
    nonisolated static func shouldPauseOnRouteChange(reason: UInt?, previous: [AVAudioSession.Port],
                                                     current: [AVAudioSession.Port]) -> Bool {
        if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { return true }
        let hadPersonal = previous.contains { personalOutputs.contains($0) }
        let hasPersonal = current.contains { personalOutputs.contains($0) }
        return hadPersonal && !hasPersonal
    }

    // MARK: Controls

    func isActive(for id: UUID) -> Bool { bookID == id }

    func play(bookID: UUID, from start: ReadingPosition? = nil) {
        // A book owned only on paper has nothing to play.
        guard !library.isPaperOnly(bookID) else { return }
        // Switching books while playing: the open sitting belongs to the book being left.
        if let current = self.bookID, current != bookID, isPlaying, let began = sittingStart {
            library.recordSitting(bookID: current, start: began, end: Date(), at: position)
            sittingStart = Date()
        }
        answeredDrift()
        pausedStart = nil
        narratorLoadToken = nil
        // An ebook with its audiobook: the narrator always reads, from the same place (a tapped word included).
        // The Apple voice is never used for a book that has a narrator.
        if library.audioInfo(for: bookID) == nil, library.pairedAudio(forText: bookID) != nil {
            let paired: (audioID: UUID, seconds: Double)?
            if let start {
                var offset = 0
                if let tapped = startOffset, tapped.position == start { offset = tapped.offset }
                library.setPosition(bookID: bookID, position: start)
                paired = library.narratorStart(forText: bookID, at: start, character: offset)
            } else {
                paired = library.narratorStart(forText: bookID)
            }
            if let paired {
                if self.bookID == bookID { stopSpeaking() }
                playNarrator(bookID: paired.audioID, atSeconds: paired.seconds)
                return
            }
        }
        library.markOpened(bookID)
        guard let book = library.book(id: bookID) else { return }
        if let info = library.audioInfo(for: bookID) {
            // The saved time when asked for the chapter it's in; otherwise the start of the chapter asked for.
            let target = start ?? book.position
            let savedChapter = info.chapter(at: info.seconds)
            startNarrator(bookID: bookID, at: target.page == savedChapter ? info.seconds : info.start(of: target.page))
            return
        }
        if narrator != nil { saveNarratorPlace(force: true) }
        tearDownNarrator()
        stopSpeaking()
        self.bookID = bookID
        position = start ?? book.position
        library.record(ListenEvent(kind: .play, position: position), for: bookID)
        notice = nil
        waitingForPage = nil
        activateAudioSession()
        speakCurrent()
        if settings.cloudVoice != nil { CloudSpeechWorker.shared.kick() }
    }

    /// Saves the narrator's place now (and a paired ebook's), such as before opening the ebook.
    /// Leaving the screen or being ended (0.71.0): saves only while playing. Paused, the place was saved at the pause,
    /// and saving again would undo reading done by eye in the ebook since then.
    func savePlaceIfPlaying() {
        guard isPlaying else { return }
        savePlaceNow()
    }

    func savePlaceNow() {
        saveNarratorPlace(force: true)
        // A book read by a voice: its paragraph (0.71.0, also when the app leaves the screen).
        if narrator == nil, let bookID, library.audioInfo(for: bookID) == nil { library.setPosition(bookID: bookID, position: position) }
    }

    /// Moves to a time in an audiobook: the narrator if it's loaded, otherwise the saved place.
    func seek(toSeconds seconds: Double, in bookID: UUID) {
        if self.bookID == bookID, narrator != nil {
            seekNarrator(to: seconds)
        } else {
            library.setAudioSeconds(seconds, for: bookID)
        }
    }

    /// Plays an audiobook's narrator from a time, such as a paired ebook's matching place.
    func playNarrator(bookID: UUID, atSeconds seconds: Double) {
        library.markOpened(bookID)
        if let text = library.pairedText(forAudio: bookID) { library.markOpened(text) }
        startNarrator(bookID: bookID, at: seconds)
    }

    /// Plays from a word the reader tapped: its paragraph, starting at that character offset.
    func play(bookID: UUID, from position: ReadingPosition, atCharacter offset: Int) {
        startOffset = offset > 0 ? (position, offset) : nil
        // Used at once or not at all: never left over for another book or a later play.
        defer { startOffset = nil }
        play(bookID: bookID, from: position)
    }

    func pause() {
        // A pause while waiting for a page cancels the wait, so speech doesn't start later on its own.
        if waitingForPage != nil {
            waitingForPage = nil
            notice = nil
        }
        guard isPlaying else { return }
        ListeningLog.shared.add("Paused")
        if !pausingForTimer { answeredDrift() }
        if let narrator {
            narrator.pause()
            saveNarratorPlace(force: true)
            if let id = bookID, let textID = library.pairedText(forAudio: id), let text = library.book(id: textID) {
                textPlaceAtPause = (textID, text.position)
            }
        } else if let cloudPlayer {
            cloudPlayer.pause()
        } else {
            synthesizer.pauseSpeaking(at: .word)
        }
        isPlaying = false
        pausedAt = Date()
        accountListening()
        if let bookID, !pausingForTimer { library.record(ListenEvent(kind: .pause, position: position), for: bookID) }
        updateNowPlaying()
    }

    func resume() {
        let afterInterruption = interruptedWhilePlaying
        interruptedWhilePlaying = false
        // 0.71.0, the most recent place wins: the ebook was read on since the narrator paused (another page or a few
        // paragraphs, not a glance), so Play starts the narrator where the reading stopped, as starting from the ebook
        // does. Never after a call or directions: nobody read in between.
        let atPause = textPlaceAtPause
        textPlaceAtPause = nil
        if !afterInterruption, narrator != nil, let id = bookID, let atPause,
           library.pairedText(forAudio: id) == atPause.textID, !library.isPaperOnly(atPause.textID),
           let text = library.book(id: atPause.textID), Self.readOn(from: atPause.position, to: text.position) {
            let textID = atPause.textID
            ListeningLog.shared.add("Play: the ebook was read on, so the narrator starts there")
            play(bookID: textID, from: text.position)
            return
        }
        // An ebook that got its audiobook while the Apple voice had it: hand over to the narrator.
        if narrator == nil, let id = bookID, library.audioInfo(for: id) == nil, let audio = library.pairedAudio(forText: id),
           library.audioInfo(for: audio) != nil {
            play(bookID: id, from: position)
            return
        }
        answeredDrift()
        if let start = pausedStart, let bookID, start.position == position {
            pausedStart = nil
            play(bookID: bookID, from: start.position, atCharacter: start.offset)
            return
        }
        pausedStart = nil
        narratorLoadToken = nil
        guard let bookID else { return }
        let longPause = pausedAt.map { Date().timeIntervalSince($0) >= Self.smartRewindAfter } ?? false
        pausedAt = nil
        if narrator != nil {
            // After a long pause, go back 30 seconds so the thread isn't lost.
            resumeNarrator(rewind: longPause && settings.smartRewind ? 30 : 0)
            return
        }
        if let cloudPlayer {
            if longPause && settings.smartRewind {
                cloudPlayer.stop()
                self.cloudPlayer = nil
                play(bookID: bookID, from: position)
            } else {
                activateAudioSession()
                cloudPlayer.volume = fadeVolume
                cloudPlayer.play()
                isPlaying = true
                speakingSince = Date()
                library.record(ListenEvent(kind: .play, position: position), for: bookID)
                updateNowPlaying()
            }
            return
        }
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
    /// Night Glass: moves by whole sentences, across paragraphs. Narrator audio has no sentence timings, so it moves
    /// 15 seconds a step. Paused, it only moves the place (to the paragraph); playing, it speaks from the sentence.
    func skipSentences(_ delta: Int) {
        guard delta != 0 else { return }
        answeredDrift()
        if narrator != nil {
            seekNarrator(to: audioSeconds + Double(delta) * Self.narratorSkip)
            return
        }
        guard let bookID, let book = library.book(id: bookID) else { return }
        // A page still being converted has no sentences yet: move by paragraph instead.
        guard library.passage(bookID: bookID, at: position) != nil else { skipParagraphs(delta); return }
        // The spoken offset belongs to this paragraph only while it is being spoken.
        let offset = currentUtterance != nil ? (spokenRange?.location ?? spokenOffset) : 0
        let target = Self.position(book: book, from: position, offset: offset, movingSentences: delta) { [library] in
            library.passage(bookID: bookID, at: $0)
        }
        // Already at the first or last sentence of the book: nothing to do.
        let currentStart = Sentences.starts(in: library.passage(bookID: bookID, at: position) ?? "").last { $0 <= offset } ?? 0
        if target.position == position, target.offset == currentStart { return }
        if isPlaying {
            play(bookID: bookID, from: target.position, atCharacter: target.offset)
        } else {
            if target.position != position { jump(to: target.position) }
            pausedStart = (target.position, target.offset)
        }
    }

    /// Where moving `delta` sentences lands, carrying the count across paragraph ends. Stops at the book's first
    /// sentence or its last.
    nonisolated static func position(book: Book, from start: ReadingPosition, offset: Int, movingSentences delta: Int,
                                     passage: (ReadingPosition) -> String?) -> (position: ReadingPosition, offset: Int) {
        func starts(_ p: ReadingPosition) -> [Int] {
            guard let text = passage(p) else { return [0] }
            // A picture's caption is one step.
            if text.hasPrefix("[Figure:") { return [0] }
            return Sentences.starts(in: text)
        }
        var here = start
        var list = starts(here)
        var goal = (list.lastIndex { $0 <= offset } ?? 0) + delta
        while goal >= list.count {
            let next = Self.position(book: book, from: here, movingParagraphs: 1)
            if next == here { return (here, list.last ?? 0) }
            goal -= list.count
            here = next
            list = starts(here)
        }
        while goal < 0 {
            let previous = Self.position(book: book, from: here, movingParagraphs: -1)
            if previous == here { return (here, 0) }
            here = previous
            list = starts(here)
            goal += list.count
        }
        return (here, list[goal])
    }

    func skipParagraphs(_ delta: Int) {
        if narrator != nil {
            seekNarrator(to: audioSeconds + Double(delta) * Self.narratorSkip)
            return
        }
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
        } else if let info = library.audioInfo(for: bookID) {
            library.setAudioSeconds(info.start(of: target.page), for: bookID)
        } else {
            library.setPosition(bookID: bookID, position: target)
        }
    }

    // MARK: Sleep timer

    func setSleepTimer(_ choice: SleepTimerChoice) {
        sleepTimer = choice
        stoppedByTimerAt = nil
        driftCandidate = nil
        driftChecked = false
        driftCheckActive = false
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

    /// Any deliberate listening action (play, pause, a skip, a move) shows the listener is awake: no drift mark.
    private func answeredDrift() {
        guard driftCheckActive else { return }
        stillHere()
    }

    /// The listener answered the Drift check (a touch in Night Glass, or a shake): ten more minutes, no drift mark.
    func stillHere() {
        guard driftCheckActive, case .minutes = sleepTimer, let deadline = sleepDeadline else { return }
        driftCandidate = nil
        driftCheckActive = false
        driftChecked = false
        sleepDeadline = max(deadline, Date()).addingTimeInterval(600)
        tick()
    }

    /// A shake adds ten minutes to a running timer, or starts listening again for ten minutes just after it stopped.
    /// Turning shake on or off takes effect at once while a timer runs.
    func refreshShakeWatcher() {
        if settings.shakeToExtend && sleepTimer != .off { shakes.start() } else if sleepTimer != .off { shakes.stop() }
    }

    func extendSleepTimer() {
        guard settings.shakeToExtend else { return }
        if driftCheckActive { stillHere(); return }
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
            // Drift: two minutes before the end, one very quiet chime while playing.
            if settings.driftCheck, !driftChecked, isPlaying, left <= 120, left > 5 {
                driftChecked = true
                driftCandidate = position
                driftCheckActive = true
                SoftChime.play()
            }
            if left <= 0 { sleepTimerFired() }
        case .endOfUnit:
            if narrator != nil, let bookID, let info = library.audioInfo(for: bookID) {
                // The narrator stops when it reaches the next chapter (see narratorTicked).
                let left = info.end(of: info.chapter(at: audioSeconds)) - audioSeconds
                sleepRemaining = max(0, left / max(settings.speedMultiplier, 0.1))
            } else if let bookID, let book = library.book(id: bookID) {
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
        if let bookID, let drift = driftCandidate {
            library.record(ListenEvent(kind: .drifted, position: drift), for: bookID)
        }
        driftCandidate = nil
        driftCheckActive = false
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
        if let since = speakingSince {
            library.logListening(seconds: Date().timeIntervalSince(since))
            // A checkpoint every few minutes, so closing the app mid-listen keeps the sitting (it joins, never doubles).
            if let began = sittingStart, let bookID, Date().timeIntervalSince(lastSittingSave) > 180 {
                library.recordSitting(bookID: bookID, start: began, end: Date(), at: position)
                lastSittingSave = Date()
            }
        }
        speakingSince = isPlaying ? Date() : nil
    }

    /// True while this book is playing or paused here, or its paired narrator is (an ebook and its audiobook are
    /// one book to listen to).
    func isListening(to id: UUID) -> Bool {
        guard let current = bookID else { return false }
        return current == id || library.pairedAudio(forText: id) == current
    }

    func toggle(bookID: UUID) {
        // The ebook of the narrator that's loaded: pause or resume the narrator, never start it again.
        if let current = self.bookID, current != bookID, library.pairedAudio(forText: bookID) == current {
            isPlaying ? pause() : resume()
            return
        }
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
        if let info = library.audioInfo(for: bookID), narrator != nil {
            let chapter = info.chapter(at: audioSeconds)
            let restart = audioSeconds - info.start(of: chapter) > 3 || chapter == 0
            jump(to: ReadingPosition(page: restart ? chapter : chapter - 1, chunk: 0))
            return
        }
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
        narratorLoadToken = nil
        waitingForPage = nil
        if narrator != nil {
            saveNarratorPlace(force: true)
            tearDownNarrator()
        }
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
        // Stopped (or the book deleted): nothing stays on the Lock Screen.
        LockScreen.endListening()
    }

    private func jump(to target: ReadingPosition) {
        guard let bookID else { return }
        answeredDrift()
        pausedStart = nil
        if target != position { library.record(ListenEvent(kind: .moved, position: target, from: position), for: bookID) }
        if narrator != nil, let info = library.audioInfo(for: bookID) {
            seekNarrator(to: info.start(of: target.page))
            return
        }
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
        queued = nil
        spokenRange = nil
        cloudPlayer?.stop()
        cloudPlayer = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// Speaks the chunk at `position`, skipping forward past empty pages.
    private func speakCurrent() {
        guard let bookID, let book = library.book(id: bookID) else { return }
        // Never the Apple voice for a book with a narrator (paired while the Apple voice was reading it).
        // Only when the narrator can actually start, so this can't loop back here.
        if library.audioInfo(for: bookID) == nil, let audio = library.pairedAudio(forText: bookID), library.audioInfo(for: audio) != nil {
            stopSpeaking()
            play(bookID: bookID, from: position)
            return
        }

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
                // A tapped word: speak this paragraph from that word, and mark words against the whole paragraph.
                if let start = startOffset, start.position == position, spoken == chunks[chunk],
                   let tail = Self.tail(of: spoken, from: start.offset) {
                    startOffset = nil
                    speak(tail.text, within: spoken, offset: tail.offset)
                    return
                }
                startOffset = nil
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

    /// The paragraph from the start of the word at (or just before) a character offset. Nil when there's nothing left.
    nonisolated static func tail(of text: String, from offset: Int) -> (text: String, offset: Int)? {
        let ns = text as NSString
        guard offset > 0, offset < ns.length else { return nil }
        // Walk back over whole characters (emoji and other surrogate pairs stay whole) to the start of the word.
        var start = ns.rangeOfComposedCharacterSequence(at: offset).location
        while start > 0 {
            let previous = ns.rangeOfComposedCharacterSequence(at: start - 1)
            let character = ns.substring(with: previous)
            if character.unicodeScalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains) { break }
            start = previous.location
        }
        let rest = ns.substring(from: start)
        guard !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return start == 0 ? nil : (rest, start)
    }

    private func makeUtterance(_ text: String) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = settings.speechRate
        utterance.preUtteranceDelay = 0
        utterance.postUtteranceDelay = Self.pause(after: text)
        utterance.volume = fadeVolume
        if let id = settings.voiceIdentifier, let voice = AVSpeechSynthesisVoice(identifier: id) {
            utterance.voice = voice
        } else {
            // No voice chosen: the best natural voice on the phone, never a robotic default.
            utterance.voice = VoiceList.preferred() ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        }
        return utterance
    }

    /// The breath after a paragraph, like a narrator's: none when a sentence runs on over a page break, short between
    /// lines of dialogue, longer at the end of an ordinary paragraph.
    nonisolated static func pause(after text: String) -> TimeInterval {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return 0.3 }
        let ends: Set<Character> = [".", "!", "?", "…", ":", ";", "\"", "”", "’", "'", ")", "]", "»"]
        if !ends.contains(last) {
            // A heading, a verse line or a list item: a clear pause. Longer text cut off mid-sentence by a page
            // break: none, so the sentence runs on.
            let heading = trimmed.count < 60 || !trimmed.contains(where: { $0.isLowercase })
            return heading ? 0.5 : 0
        }
        let first = trimmed.first ?? " "
        let dialogue: Set<Character> = ["\"", "“", "'", "‘", "—", "«"]
        if dialogue.contains(first), trimmed.count < 160 { return 0.15 }
        return 0.35
    }

    /// Hands the next paragraph to the voice now, so it starts the moment this one ends. Not with the end-of-chapter
    /// timer (that decides at each paragraph whether to stop), and only for pages already converted.
    private func queueNext() {
        queued = nil
        // While the sleep timer is fading out, each paragraph takes its volume as it starts, so don't line one up.
        let fading = settings.fadeOut && sleepTimer != .off && (sleepRemaining ?? .infinity) < 90
        guard sleepTimer != .endOfUnit, !fading, let bookID, let book = library.book(id: bookID),
              let next = Self.nextSpeakable(book: book, after: position, readsCaptions: settings.readsCaptions),
              let pageText = book.pages[safe: next.page]?.text,
              let chunk = TextChunker.chunks(from: pageText)[safe: next.chunk],
              let spoken = Self.spokenText(for: chunk, readsCaptions: settings.readsCaptions) else { return }
        let utterance = makeUtterance(spoken)
        queued = (utterance, next, spoken)
        synthesizer.speak(utterance)
    }

    private func speak(_ text: String, within paragraph: String? = nil, offset: Int = 0) {
        if offset == 0, !skipCloudOnce, playCloudIfReady(text) { return }
        skipCloudOnce = false
        if settings.cloudVoice != nil, GoogleVoice.remaining == 0, notice == nil {
            notice = "This month's Cloud voice is used up. This iPhone's voice will read until the 1st."
        }
        let utterance = makeUtterance(text)
        currentUtterance = utterance
        spokenText = paragraph ?? text
        spokenOffset = offset
        spokenRange = nil
        isPlaying = true
        if speakingSince == nil { speakingSince = Date() }
        synthesizer.speak(utterance)
        updateNowPlaying()
        if settings.cloudVoice == nil { queueNext() }
        else { CloudSpeechWorker.shared.kick() }
    }

    /// Plays saved Cloud audio for this passage. A passage that isn't saved yet is read by the iPhone's voice.
    private func playCloudIfReady(_ text: String) -> Bool {
        guard let bookID, let voice = settings.cloudVoice, narrator == nil,
              CloudSpeechCache.isCached(bookID: bookID, voice: voice.name, page: position.page, chunk: position.chunk, text: text),
              let player = try? AVAudioPlayer(contentsOf: CloudSpeechCache.fileURL(
                bookID: bookID, voice: voice.name, page: position.page, chunk: position.chunk, text: text
              ))
        else { return false }
        currentUtterance = nil
        queued = nil
        synthesizer.stopSpeaking(at: .immediate)
        player.delegate = self
        player.volume = fadeVolume
        // The reader's speed applies to the Cloud voice too.
        player.enableRate = true
        player.rate = Float(settings.speedMultiplier)
        cloudPlayer = player
        spokenText = text
        spokenOffset = 0
        spokenRange = nil
        isPlaying = true
        if speakingSince == nil { speakingSince = Date() }
        if notice?.hasPrefix("This month's Cloud voice") == true { notice = nil }
        player.play()
        updateNowPlaying()
        CloudSpeechWorker.shared.kick()
        return true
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
        continueAfterChunk()
    }

    /// The passage just finished, whether it was the iPhone's voice or saved Cloud audio.
    private func continueAfterChunk() {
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
                if queued != nil { synthesizer.stopSpeaking(at: .immediate) }
                queued = nil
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
        // The next paragraph is already playing: move the place and the read-along to it, and line up the one after.
        if let next = queued, let bookID {
            queued = nil
            currentUtterance = next.utterance
            position = next.position
            library.setPosition(bookID: bookID, position: next.position)
            spokenText = next.text
            spokenOffset = 0
            spokenRange = nil
            updateNowPlaying()
            queueNext()
            return
        }
        position = ReadingPosition(page: position.page, chunk: position.chunk + 1)
        speakCurrent()
    }

    fileprivate func willSpeak(_ range: NSRange, of utterance: AVSpeechUtterance) {
        guard utterance === currentUtterance else { return }
        spokenRange = NSRange(location: range.location + spokenOffset, length: range.length)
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
        // 0.71.0: long-form audio, as audiobook and podcast apps declare, so iOS treats Tolstoy as the Now Playing app
        // and AirPods and AirPlay route it the way they route Audible.
        do {
            try session.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio, options: [])
        } catch {
            try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        }
        do {
            try session.setActive(true)
            return true
        } catch {
            ListeningLog.shared.add("iOS refused the sound: \(error.localizedDescription)")
            return false
        }
    }

    /// The Lock Screen, Control Center, AirPods, the car and Siri (0.71.0, as Audible does them): Play starts the last
    /// book even when nothing is loaded; skip is 30 seconds back and forward (AirPods' double and triple press and the
    /// car's buttons send these), not a whole chapter; the scrubber, speed and Bookmark work.
    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.remotePlay() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                ListeningLog.shared.add("Pause from the Lock Screen, AirPods or car")
                self?.interruptedWhilePlaying = false
                self?.pause()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isPlaying {
                    ListeningLog.shared.add("Pause from the Lock Screen, AirPods or car")
                    self.interruptedWhilePlaying = false
                    self.pause()
                } else {
                    self.remotePlay()
                }
            }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.remoteSkip)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.remoteSkip)]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(seconds: Self.remoteSkip) }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(seconds: -Self.remoteSkip) }
            return .success
        }
        // Track buttons off, so the car and AirPods offer the 30-second skips; chapters are in the car's Chapters list.
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in
                guard let self, let id = self.bookID, self.narrator != nil else { return }
                self.seek(toSeconds: event.positionTime, in: id)
            }
            return .success
        }
        center.changePlaybackRateCommand.supportedPlaybackRates = Self.remoteRates.map { NSNumber(value: $0) }
        center.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.setSpeed(Double(event.playbackRate)) }
            return .success
        }
        center.bookmarkCommand.localizedTitle = "Bookmark"
        center.bookmarkCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.bookmarkHere() }
            return .success
        }
    }

    /// The remote skip, in seconds (Audible's).
    nonisolated static let remoteSkip: Double = 30
    nonisolated static let remoteRates: [Double] = [0.75, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2]

    /// Play from outside the app. With nothing loaded (iOS closed Tolstoy, then the car or AirPods asked to play),
    /// the book last listened to starts from its place, as the Keep listening widget already does.
    func remotePlay() {
        ListeningLog.shared.add("Play from the Lock Screen, AirPods, car or Siri")
        if bookID != nil { resume(); return }
        if let id = Self.lastBook(library: library) {
            ListeningLog.shared.add("Nothing was loaded: starting the last book")
            PlayerHub.markAskedAway(id)
            play(bookID: id)
        }
    }

    /// The book to start when nothing is loaded: the widget's book, else the most recently opened one that can play.
    static func lastBook(library: Library) -> UUID? {
        let candidates = [WidgetSnapshot.load()?.bookID, library.mostRecentlyOpened?.id].compactMap { $0 }
        return candidates.first { library.book(id: $0) != nil && !library.isPaperOnly($0) }
    }

    /// About `seconds` back or forward. A recording moves by time; a book read by a voice moves by sentences (about
    /// five seconds each).
    func skip(seconds: Double) {
        guard let id = bookID else { return }
        ListeningLog.shared.add(seconds > 0 ? "Skip forward \(Int(seconds)) s" : "Skip back \(Int(-seconds)) s")
        if narrator != nil {
            seek(toSeconds: audioSeconds + seconds, in: id)
        } else {
            skipSentences(Int((seconds / 5).rounded()))
        }
    }

    /// Speed from the Lock Screen or the car; the same setting as the player's Speed.
    func setSpeed(_ rate: Double) {
        guard rate > 0 else { return }
        settings.speedMultiplier = rate
        if let narrator, isPlaying { narrator.rate = Self.narratorRate(rate) }
        updateNowPlaying()
    }

    /// Bookmark from the Lock Screen or the car: a saved moment at the place, as the player's Clip saves without
    /// choosing sentences. On the ebook when the narrator has one.
    func bookmarkHere() {
        guard let id = bookID else { return }
        savePlaceNow()
        if narrator != nil, let textID = library.pairedText(forAudio: id), !library.isPaperOnly(textID),
           let text = library.book(id: textID) {
            let passage = library.passage(bookID: textID, at: text.position) ?? ""
            _ = library.addNote(ReadingNote(kind: .moment, position: text.position, text: passage), to: textID)
        } else if let info = library.audioInfo(for: id), narrator != nil {
            let chapter = info.chapter(at: audioSeconds)
            let into = Int(max(0, audioSeconds - info.start(of: chapter)))
            let name = info.chapters[safe: chapter]?.title ?? "Chapter \(chapter + 1)"
            _ = library.addNote(ReadingNote(kind: .moment, position: position,
                                        text: "\(name) · \(into / 60):\(String(format: "%02d", into % 60)) in"), to: id)
        } else {
            _ = library.addNote(ReadingNote(kind: .moment, position: position,
                                        text: library.passage(bookID: id, at: position) ?? ""), to: id)
        }
        ListeningLog.shared.add("Bookmark saved")
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// A call, Siri, directions or an alarm (0.71.0). They pause the book; when they end and iOS says the book should
    /// carry on, it does, within ten minutes. Another app taking the sound (music, a video) ends without that word,
    /// so the book stays paused. The app being suspended mid-pause isn't a real interruption and is ignored.
    func interrupted(began: Bool, shouldResume: Bool, suspended: Bool) {
        if began {
            guard !suspended else { return }
            let was = isPlaying
            if was { ListeningLog.shared.add("Paused by a call, Siri, directions or another app") }
            pause()
            interruptedWhilePlaying = was
        } else {
            ListeningLog.shared.add(shouldResume ? "Interruption ended: carry on" : "Interruption ended: stay paused")
            defer { interruptedWhilePlaying = false }
            guard Self.shouldResumeAfterInterruption(wasPlaying: interruptedWhilePlaying, shouldResume: shouldResume,
                                                     pausedFor: pausedAt.map { Date().timeIntervalSince($0) } ?? 0) else { return }
            resume()
        }
    }

    /// Reading on: another page, or at least three paragraphs further on the same page.
    nonisolated static func readOn(from: ReadingPosition, to: ReadingPosition) -> Bool {
        to.page != from.page || abs(to.chunk - from.chunk) >= 3
    }

    nonisolated static func shouldResumeAfterInterruption(wasPlaying: Bool, shouldResume: Bool, pausedFor: TimeInterval) -> Bool {
        wasPlaying && shouldResume && pausedFor < 10 * 60
    }

    /// iOS restarted its audio services: everything made before is dead. Keep the place, drop the players, and
    /// show the book as paused so the next Play builds them again.
    private func audioServicesReset() {
        ListeningLog.shared.add("iOS reset its audio: rebuilding the player")
        savePlaceNow()
        let wasPlaying = isPlaying
        let seconds = audioSeconds
        if narrator != nil, let id = bookID { library.setAudioSeconds(seconds, for: id) }
        tearDownNarrator()
        cloudPlayer = nil
        currentUtterance = nil
        queued = nil
        synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        configureRemoteCommandsAgain()
        if wasPlaying { isPlaying = false; pausedAt = Date(); accountListening() }
        updateNowPlaying()
    }

    private func configureRemoteCommandsAgain() {
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand, center.skipForwardCommand,
                        center.skipBackwardCommand, center.changePlaybackPositionCommand, center.changePlaybackRateCommand,
                        center.bookmarkCommand] as [MPRemoteCommand] {
            command.removeTarget(nil)
        }
        configureRemoteCommands()
    }

    private func updateNowPlaying() {
        guard let bookID, let book = library.book(id: bookID) else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        WidgetBridge.update(library: library, bookID: bookID, position: position, isPlaying: isPlaying)
        let sections = library.sections(for: bookID)
        let sectionIndex = BookSections.index(of: position.page, in: sections)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: book.title,
            MPMediaItemPropertyArtist: sectionIndex.map { sections[$0].title }
                ?? "\(library.unitName(for: bookID)) \(position.page + 1) of \(book.pageCount)",
            MPMediaItemPropertyMediaType: MPMediaType.audioBook.rawValue,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let author = library.author(of: bookID), !author.isEmpty { info[MPMediaItemPropertyAlbumTitle] = author }
        if let sectionIndex {
            info[MPNowPlayingInfoPropertyChapterNumber] = sectionIndex
            info[MPNowPlayingInfoPropertyChapterCount] = sections.count
        }
        if artwork?.bookID != bookID, let image = ThumbnailCache.image(for: library.pdfURL(for: bookID)) {
            artwork = (bookID, MPMediaItemArtwork(boundsSize: image.size) { _ in image })
        }
        if let artwork, artwork.bookID == bookID { info[MPMediaItemPropertyArtwork] = artwork.art }
        let center = MPRemoteCommandCenter.shared()
        if narrator != nil, let audio = library.audioInfo(for: bookID) {
            info[MPMediaItemPropertyPlaybackDuration] = audio.duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = audioSeconds
            info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? settings.speedMultiplier : 0.0
            info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = settings.speedMultiplier
            center.changePlaybackPositionCommand.isEnabled = true
        } else {
            // 0.71.0: a book read by a voice shows the chapter's progress (estimated from its words), so the Lock
            // Screen and the car aren't blank. The scrubber is off: a voice moves by sentences, not by time.
            let span = sectionIndex.map { sections[$0].pages }
            let times = ListeningTime.estimate(book: book, at: position, speed: settings.speedMultiplier, section: span)
            if times.unitDone + times.unitLeft > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = times.unitDone + times.unitLeft
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = times.unitDone
            }
            center.changePlaybackPositionCommand.isEnabled = false
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
}

// MARK: Narrator

extension SpeechPlayer {
    /// The skip buttons move the narrator by this many seconds.
    static let narratorSkip: Double = 15

    /// Narrator speed: the same setting as the voice, within what recordings sound right at.
    nonisolated static func narratorRate(_ multiplier: Double) -> Float {
        Float(min(max(multiplier, 0.5), 2.5))
    }

    /// Where the audiobook is in seconds, chosen for this position: a chapter start, or the saved place.
    fileprivate func startNarrator(bookID: UUID, at seconds: Double, item preparedItem: AVPlayerItem? = nil) {
        guard let url = library.audioFileURL(for: bookID), let info = library.audioInfo(for: bookID) else { return }
        // 0.56.0: audio removed to save space comes back first, then plays from the saved place.
        if preparedItem == nil, AudioStorage.shared.isRemoved(bookID) {
            notice = AudioStorage.shared.downloadAgain(bookID, play: true)
            return
        }
        // A book in several files is joined into one item first, which takes a moment; then this runs again with it.
        if preparedItem == nil, (self.bookID != bookID || narrator == nil), let parts = info.parts, parts.count > 1 {
            stopSpeaking()
            if let narrator {
                // The book playing now stops while the new one is joined.
                narrator.pause()
                saveNarratorPlace(force: true)
                isPlaying = false
                accountListening()
                updateNowPlaying()
            }
            let token = UUID()
            narratorLoadToken = token
            let folder = url.deletingLastPathComponent()
            Task { @MainActor [weak self] in
                let item = await AudiobookReader.playerItem(folder: folder, info: info)
                guard let self, self.narratorLoadToken == token else { return }
                self.narratorLoadToken = nil
                guard let item else {
                    self.notice = "This audiobook's files couldn't be opened. Try adding it again."
                    return
                }
                self.startNarrator(bookID: bookID, at: seconds, item: item)
            }
            return
        }
        narratorLoadToken = nil
        stopSpeaking()
        if let text = library.pairedText(forAudio: bookID) { library.markOpened(text) }
        if self.bookID != bookID || narrator == nil {
            if narrator != nil { saveNarratorPlace(force: true) }
            tearDownNarrator()
            let item = preparedItem ?? AVPlayerItem(url: url)
            item.audioTimePitchAlgorithm = .timeDomain
            let player = AVPlayer(playerItem: item)
            narrator = player
            narratorTimeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak self] time in
                MainActor.assumeIsolated { self?.narratorTicked(time.seconds) }
            }
            narratorEndObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.narratorFinished() }
            }
            watchNarrator(player, item: item)
        }
        self.bookID = bookID
        let start = seconds >= info.duration - 1 ? 0 : max(0, seconds)
        audioSeconds = start
        position = ReadingPosition(page: info.chapter(at: start), chunk: 0)
        notice = nil
        waitingForPage = nil
        spokenText = nil
        spokenRange = nil
        narrator?.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        resumeNarrator(rewind: 0)
    }

    fileprivate func resumeNarrator(rewind: Double) {
        guard let narrator, let bookID else { return }
        if rewind > 0 { seekNarrator(to: audioSeconds - rewind) }
        activateAudioSession()
        narrator.volume = fadeVolume
        narrator.playImmediately(atRate: Self.narratorRate(settings.speedMultiplier))
        isPlaying = true
        speakingSince = Date()
        library.record(ListenEvent(kind: .play, position: position), for: bookID)
        updateNowPlaying()
    }

    fileprivate func seekNarrator(to seconds: Double) {
        guard let narrator, let bookID, let info = library.audioInfo(for: bookID) else { return }
        let target = min(max(0, seconds), max(info.duration - 0.5, 0))
        audioSeconds = target
        narrator.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        let chapter = info.chapter(at: target)
        if chapter != position.page { position = ReadingPosition(page: chapter, chunk: 0) }
        saveNarratorPlace(force: true)
        updateNowPlaying()
    }

    /// Every second while loaded: keep the place, the chapter, the speed and the fade up to date.
    fileprivate func narratorTicked(_ seconds: Double) {
        guard let narrator, let bookID, let info = library.audioInfo(for: bookID), seconds.isFinite else { return }
        audioSeconds = seconds
        let chapter = info.chapter(at: seconds)
        if chapter != position.page {
            // End of chapter sleep timer: stop at the start of the next chapter, ready to carry on from there.
            if case .endOfUnit = sleepTimer, isPlaying, chapter == position.page + 1 {
                seekNarrator(to: info.start(of: chapter))
                sleepTimerFired()
                return
            }
            position = ReadingPosition(page: chapter, chunk: 0)
            updateNowPlaying()
        }
        if isPlaying {
            let rate = Self.narratorRate(settings.speedMultiplier)
            if narrator.rate != rate { narrator.rate = rate }
            narrator.volume = fadeVolume
        }
        saveNarratorPlace(force: false)
    }

    /// Saves the place every ten seconds while playing (and at once on pause, skip or stop). For a paired
    /// audiobook, the ebook's place follows: same chapter, about the same point in it.
    fileprivate func saveNarratorPlace(force: Bool) {
        guard let bookID, narrator != nil else { return }
        guard force || Date().timeIntervalSince(narratorSavedAt) >= 10 else { return }
        narratorSavedAt = Date()
        library.setAudioSeconds(audioSeconds, for: bookID)
        library.syncPairedText(fromAudio: bookID)
    }

    fileprivate func narratorFinished() {
        guard let bookID else { return }
        audioSeconds = 0
        library.setAudioSeconds(0, for: bookID)
        narrator?.pause()
        if case .endOfUnit = sleepTimer {
            sleepTimerFired()
            stoppedByTimerAt = nil
        }
        finishListening(at: .start, message: Self.endOfBook)
        // Unload, so the next Play starts the book again instead of sitting silent at its end.
        tearDownNarrator()
    }

    /// 0.71.0: notice when the recording can't play, stalls, or is stopped by iOS without telling the app, so the
    /// Play button never shows "playing" over silence.
    fileprivate func watchNarrator(_ player: AVPlayer, item: AVPlayerItem) {
        narratorStatusObservers = [
            item.observe(\.status, options: [.new]) { [weak self] item, _ in
                let failed = item.status == .failed
                let message = item.error?.localizedDescription
                Task { @MainActor in if failed { self?.narratorFailed(message) } }
            },
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
                let status = player.timeControlStatus
                let waiting = player.reasonForWaitingToPlay?.rawValue
                Task { @MainActor in self?.narratorStatusChanged(status, waiting: waiting) }
            },
        ]
        narratorFailObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] note in
            let message = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            MainActor.assumeIsolated { self?.narratorFailed(message) }
        }
        narratorStallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main
        ) { _ in
            MainActor.assumeIsolated { ListeningLog.shared.add("The recording stalled; waiting for it") }
        }
    }

    fileprivate func narratorFailed(_ message: String?) {
        ListeningLog.shared.add("The recording couldn't play: \(message ?? "no reason given")")
        guard narrator != nil else { return }
        saveNarratorPlace(force: true)
        narrator?.pause()
        if isPlaying { isPlaying = false; pausedAt = Date(); accountListening() }
        notice = "This recording stopped playing. Play tries again from the same place."
        // Drop the player so the next Play opens the file afresh at the saved place.
        let seconds = audioSeconds
        if let id = bookID { library.setAudioSeconds(seconds, for: id) }
        tearDownNarrator()
        updateNowPlaying()
    }

    /// The recording stopped without the app asking (and not at its end): show it as paused, keep the place.
    fileprivate func narratorStatusChanged(_ status: AVPlayer.TimeControlStatus, waiting: String?) {
        if status == .waitingToPlayAtSpecifiedRate, let waiting { ListeningLog.shared.add("Waiting: \(waiting)") }
        guard status == .paused, isPlaying, narrator != nil, narratorLoadToken == nil else { return }
        // Give a seek or an end-of-chapter stop a moment to settle before deciding.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, self.isPlaying, let narrator = self.narrator, narrator.timeControlStatus == .paused else { return }
            ListeningLog.shared.add("The recording stopped without being asked; showing it as paused")
            self.pause()
        }
    }

    fileprivate func tearDownNarrator() {
        narratorStatusObservers.forEach { $0.invalidate() }
        narratorStatusObservers = []
        if let observer = narratorFailObserver { NotificationCenter.default.removeObserver(observer) }
        if let observer = narratorStallObserver { NotificationCenter.default.removeObserver(observer) }
        narratorFailObserver = nil
        narratorStallObserver = nil
        if let observer = narratorTimeObserver { narrator?.removeTimeObserver(observer) }
        if let observer = narratorEndObserver { NotificationCenter.default.removeObserver(observer) }
        narratorTimeObserver = nil
        narratorEndObserver = nil
        narrator?.pause()
        narrator = nil
        audioSeconds = 0
    }
}

extension SpeechPlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard player === self.cloudPlayer else { return }
            self.cloudPlayer = nil
            self.queued = nil
            guard flag else {
                self.skipCloudOnce = true
                self.speakCurrent()
                return
            }
            self.continueAfterChunk()
        }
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
