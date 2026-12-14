import SwiftUI

/// The app's places, named and always in the same spot at the bottom: Home, Library, Notes, Discover, You (your reading,
/// with Settings at its top right).
/// Replaces the row of unlabeled icons that used to sit at the top of the home screen.
struct RootTabs: View {
    enum Place: Hashable { case home, library, notes, discover, profile }

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(BackupRunner.self) private var backup
    @Environment(SpeechPlayer.self) private var player
    @Environment(FilePicker.self) private var filePicker
    @State private var place: Place = .home
    @State private var fullPlayer: BookPageView.PlayerTarget?
    @State private var opening: UUID?
    @State private var readerOpening: UUID?
    @State private var started = false

    var body: some View {
        TabView(selection: $place) {
            // Home (0.51.0): what you need at a glance, with Talk on it.
            Tab("Home", systemImage: "house", value: Place.home) {
                HomeView(openYou: { place = .profile }).safeAreaInset(edge: .bottom) { miniPlayer }.claudeAccessGate()
            }
            Tab("Library", systemImage: "books.vertical", value: Place.library) {
                LibraryView(opening: $opening, readerOpening: $readerOpening)
            }
            Tab("Notes", systemImage: "highlighter", value: Place.notes) {
                AllNotesView().safeAreaInset(edge: .bottom) { miniPlayer }
            }
            Tab("Discover", systemImage: "safari", value: Place.discover) {
                DiscoverView().safeAreaInset(edge: .bottom) { miniPlayer }.claudeAccessGate()
            }
            // Your reading, with Settings one tap away at the top right.
            Tab("You", systemImage: "person.crop.circle", value: Place.profile) {
                ReadingInsightsView(inTab: true).claudeAccessGate()
            }
        }
        .tint(Theme.accent)
        .filePickerHost(filePicker)
        // Restoring replaces the whole library: nothing else can be touched until it's done.
        .overlay {
            if backup.isRestoring {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text("Restoring your library…").foregroundStyle(Theme.ink)
                    }
                    .padding(24)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
                .accessibilityAddTraits(.isModal)
            }
        }
        .fullScreenCover(item: $fullPlayer) { target in
            PlayerView(bookID: target.id, onReadAlong: {
                // Opens the reader on the Library tab: the ebook of a narrator, or the book itself.
                place = .library
                readerOpening = library.pairedText(forAudio: target.id) ?? target.id
            }, onDeleted: { fullPlayer = nil }).claudeAccessGate()
        }
        .onAppear {
            guard !started else { return }
            started = true
        }
        .onOpenURL { url in
            guard !backup.isRestoring else { return }
            // A widget opens its book's page, on the Library tab.
            if let id = WidgetSnapshot.bookID(from: url) {
                place = .library
                opening = id
            }
        }
    }
}

extension RootTabs {
    /// The loaded book, one tap from the full player, on Notes as on Library.
    @ViewBuilder
    var miniPlayer: some View {
        if let id = player.bookID, let book = library.book(id: id) {
            MiniPlayer(book: book, openPlayer: { fullPlayer = .init(id: id) }, talk: {}, canTalk: false)
        }
    }
}

/// Every highlight and saved moment, by book: the notes that used to be reachable only from inside each book.
struct AllNotesView: View {
    @Environment(Library.self) private var library
    @State private var open: OpenBook?

    struct OpenBook: Identifiable { let id: UUID }

    private var withNotes: [(book: Book, notes: [ReadingNote])] {
        library.books.compactMap { book in
            // A linked audiobook's notes show with its ebook.
            if library.isAudio(book.id), library.pairedText(forAudio: book.id) != nil { return nil }
            let notes = library.linkedNotes(for: book.id)
            return notes.isEmpty ? nil : (book, notes)
        }
        .sorted { ($0.notes.map(\.createdAt).max() ?? .distantPast) > ($1.notes.map(\.createdAt).max() ?? .distantPast) }
    }

    var body: some View {
        NavigationStack {
            let books = withNotes
            List {
                if books.isEmpty {
                    EmptyLine(text: "Highlights and saved moments from all your books gather here. Long-press a paragraph while reading and choose Highlight, or tap Save in the player.")
                }
                ForEach(books, id: \.book.id) { entry in
                    Button { open = OpenBook(id: entry.book.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.book.title).font(.headline).foregroundStyle(Theme.ink)
                            let highlights = entry.notes.filter { $0.kind == .highlight }.count
                            let saved = entry.notes.count - highlights
                            Text([highlights > 0 ? Plural.count(highlights, "highlight", "highlights") : nil,
                                  saved > 0 ? Plural.count(saved, "saved moment", "saved moments") : nil]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(Theme.secondary)
                            if let latest = entry.notes.max(by: { $0.createdAt < $1.createdAt }) {
                                Text(latest.text)
                                    .font(.system(.body, design: .serif))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(3)
                            }
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens this book's notes.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $open) { NotesView(bookID: $0.id) }
        }
    }
}
