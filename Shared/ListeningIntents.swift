import AppIntents

/// Play or pause the book you were last listening to, from Control Center, the Lock Screen or a widget button.
/// As an audio playback intent it runs inside the app, which does the playing.
struct ToggleListeningIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Keep listening"
    static let description = IntentDescription("Plays or pauses the book you were listening to in Tolstoy.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        PlayerHub.toggleLast()
        #endif
        return .result()
    }
}
