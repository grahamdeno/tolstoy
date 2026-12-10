import SwiftUI

@main
struct TolstoyApp: App {
    @State private var library: Library
    @State private var settings: AppSettings
    @State private var conversion: ConversionQueue
    @State private var player: SpeechPlayer

    init() {
        let library = Library()
        let settings = AppSettings()
        _library = State(initialValue: library)
        _settings = State(initialValue: settings)
        _conversion = State(initialValue: ConversionQueue(library: library, settings: settings))
        _player = State(initialValue: SpeechPlayer(library: library, settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(library)
                .environment(settings)
                .environment(conversion)
                .environment(player)
                .tint(Theme.accent)
        }
    }
}

enum Theme {
    /// Warm ink brown: reads as "book", passes AA on white and on the dark background.
    static let accent = Color("AccentColor")
}
