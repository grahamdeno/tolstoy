import AVFoundation
import Foundation
import MediaPlayer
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
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                // A phone call or alarm stops speech; show it as paused so Play resumes from the same place.
                if raw == AVAudioSession.InterruptionType.began.rawValue { self?.pause() }
            }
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
        notice = nil
        activateAudioSession()
        speakCurrent()
    }

    func pause() {
        guard isPlaying else { return }
        synthesizer.pauseSpeaking(at: .word)
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        guard let bookID else { return }
        if synthesizer.isPaused {
            activateAudioSession()
            synthesizer.continueSpeaking()
            isPlaying = true
            updateNowPlaying()
        } else {
            play(bookID: bookID, from: position)
        }
    }

    func toggle(bookID: UUID) {
        if self.bookID == bookID {
            isPlaying ? pause() : resume()
        } else {
            play(bookID: bookID)
        }
    }

    func nextPage() {
        guard let bookID, let book = library.book(id: bookID) else { return }
        let next = min(position.page + 1, book.pageCount - 1)
        jump(to: ReadingPosition(page: next, chunk: 0))
    }

    func previousPage() {
        guard bookID != nil else { return }
        let target = position.chunk > 0 ? position.page : max(position.page - 1, 0)
        jump(to: ReadingPosition(page: target, chunk: 0))
    }

    func stop() {
        stopSpeaking()
        isPlaying = false
        bookID = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        releaseAudioSession()
    }

    private func jump(to target: ReadingPosition) {
        guard let bookID else { return }
        let wasPlaying = isPlaying
        stopSpeaking()
        position = target
        library.setPosition(bookID: bookID, position: target)
        if wasPlaying { speakCurrent() } else { updateNowPlaying() }
    }

    // MARK: Speaking

    private func stopSpeaking() {
        currentUtterance = nil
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
                // Reached a page that hasn't been converted yet.
                finishListening(at: ReadingPosition(page: page, chunk: 0),
                                message: "Page \(page + 1) isn't converted yet. Listening will pick up here once it is.")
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
        finishListening(at: .start, message: "End of book.")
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
        if let id = settings.voiceIdentifier, let voice = AVSpeechSynthesisVoice(identifier: id) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        }
        currentUtterance = utterance
        isPlaying = true
        synthesizer.speak(utterance)
        updateNowPlaying()
    }

    private func finishListening(at newPosition: ReadingPosition, message: String) {
        isPlaying = false
        position = newPosition
        notice = message
        if let bookID { library.setPosition(bookID: bookID, position: newPosition) }
        updateNowPlaying()
        releaseAudioSession()
    }

    private func advance(after utterance: AVSpeechUtterance) {
        guard utterance === currentUtterance else { return }
        position = ReadingPosition(page: position.page, chunk: position.chunk + 1)
        speakCurrent()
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

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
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
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: book.title,
            MPMediaItemPropertyArtist: "Page \(position.page + 1) of \(book.pageCount)",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }
}

extension SpeechPlayer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.advance(after: utterance) }
    }
}
