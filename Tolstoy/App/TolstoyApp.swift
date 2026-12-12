import SwiftUI

@main
struct TolstoyApp: App {
    @State private var library: Library
    @State private var settings: AppSettings
    @State private var conversion: ConversionQueue
    @State private var player: SpeechPlayer
    @State private var shelfSuggestions: ShelfSuggestionQueue

    init() {
        let library = Library()
        let settings = AppSettings()
        _library = State(initialValue: library)
        _settings = State(initialValue: settings)
        _conversion = State(initialValue: ConversionQueue(library: library, settings: settings))
        let player = SpeechPlayer(library: library, settings: settings)
        _player = State(initialValue: player)
        PlayerHub.player = player
        PlayerHub.library = library
        _shelfSuggestions = State(initialValue: ShelfSuggestionQueue(library: library, settings: settings))
    }

    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .claudeAccessGate()
                .onChange(of: scenePhase) { _, phase in
                    // If iOS ran out of background time mid-page, carry on converting now the app is back.
                    if phase == .active { conversion.resumeIfPaused() }
                    if phase != .active { library.flushPositions() }
                }
                .environment(library)
                .environment(settings)
                .environment(conversion)
                .environment(player)
                .environment(shelfSuggestions)
                .tint(Theme.accent)
        }
    }
}
