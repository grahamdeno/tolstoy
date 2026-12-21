import AVFoundation
import SwiftUI

@main
struct TolstoyApp: App {
    /// Hands Tolstoy free-book downloads that finished in the background (from 0.48.0).
    @UIApplicationDelegateAdaptor(TolstoyAppDelegate.self) private var appDelegate
    @State private var library: Library
    @State private var settings: AppSettings
    @State private var conversion: ConversionQueue
    @State private var player: SpeechPlayer
    @State private var shelfSuggestions: ShelfSuggestionQueue
    @State private var backup = BackupRunner()
    @State private var echoes = Echoes()
    @State private var onDevice: OnDeviceQueue
    @State private var narration: NarrationSync
    @State private var filePicker = FilePicker()

    init() {
        let library = Library()
        let settings = AppSettings()
        _library = State(initialValue: library)
        _settings = State(initialValue: settings)
        let conversion = ConversionQueue(library: library, settings: settings)
        _conversion = State(initialValue: conversion)
        let player = SpeechPlayer(library: library, settings: settings)
        player.isBeingConverted = { [weak conversion] id in
            conversion.map { $0.isConverting(id) || $0.isWaiting(id) } ?? false
        }
        _player = State(initialValue: player)
        PlayerHub.player = player
        PlayerHub.library = library
        PlayerHub.settings = settings
        ListeningHooks.player = player
        ListeningHooks.library = library
        ListeningHooks.settings = settings
        ListeningHooks.conversion = conversion
        ListeningHooks.start()
        CloudSpeechWorker.shared.bind(library: library, settings: settings)
        CloudSpeechWorker.shared.register()
        JobQueue.shared.bind(library: library, settings: settings)
        Connection.start()
        AudioStorage.shared.bind(library: library, settings: settings, player: player)
        _shelfSuggestions = State(initialValue: ShelfSuggestionQueue(library: library, settings: settings))
        let onDevice = OnDeviceQueue(library: library)
        _onDevice = State(initialValue: onDevice)
        _narration = State(initialValue: NarrationSync(library: library, onDevice: onDevice))
    }

    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabs()
                .claudeAccessGate()
                // Inside the environment below, so it can read the player, library, settings and conversion.
                .modifier(ListeningExtras())
                .preferredColorScheme(settings.appearance.scheme)
                .task { PaperGrain.update() }
                .onChange(of: settings.matte) { _, _ in PaperGrain.update() }
                .onChange(of: scenePhase) { _, phase in
                    // If iOS ran out of background time mid-page, carry on converting now the app is back.
                    if phase == .active {
                        CloudSpeechWorker.shared.schedule()
                        // 0.72.0: today's share of Google voice is prepared whenever the app opens, on any network.
                        CloudSpeechWorker.shared.kickOnOpen()
                        VoiceList.refresh()
                        VoiceList.tidy(settings)
                        conversion.resumeIfPaused()
                        player.resumeIfWaiting()
                        backup.backUpIfDue(library: library)
                        AudioStorage.shared.removeFinishedIfAsked()
                        AudioStorage.shared.prepareAhead()
                        // Siri learns the library's titles for "Play <book> in Tolstoy" (0.71.0).
                        TolstoyShortcuts.updateAppShortcutParameters()
                    }
                    if phase != .active {
                        player.savePlaceIfPlaying()
                        library.flushPositions()
                    }
                }
                .environment(library)
                .environment(settings)
                .environment(conversion)
                .environment(player)
                .environment(shelfSuggestions)
                .environment(backup)
                .environment(echoes)
                .environment(onDevice)
                .environment(narration)
                .environment(filePicker)
                .onAppear { ListeningHooks.echoes = echoes }
                .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in
                    VoiceList.refresh()
                }
                .task { await library.fingerprintMissingBooks() }
                .task { AudiobookMaker.removeOldChatterbox() }
                .tint(Theme.ink)   // 0.70.0 rubrication: oxblood only where it matters
        }
    }
}
