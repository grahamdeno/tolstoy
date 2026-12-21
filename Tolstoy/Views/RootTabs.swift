import SwiftUI

/// The app's places, named and always in the same spot at the bottom: Home, Library, Notes, You (your reading,
/// with Settings at its top right).
/// Replaces the row of unlabeled icons that used to sit at the top of the home screen.
struct RootTabs: View {
    // 0.67.0: Discover is gone; its tools moved to Library's Organize, Home and the reading order.
    enum Place: Hashable { case home, library, notes, profile }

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
    @State private var placement = PlacementAsk.shared
    @State private var switchAsk = SwitchAsk.shared
    /// 0.67.0: Home's + asks the Library to open Add a book.
    @State private var addRequest = false
    /// 0.68.0 (audit D-17): First Page at launch for an empty library; its last step opens Add a book.
    @State private var firstPage = false
    /// A file opened in Tolstoy from Files, Mail or another app.
    @State private var incomingFile: URL?

    var body: some View {
        TabView(selection: $place) {
            // Home (0.51.0): what you need at a glance, with Talk on it.
            Tab("Home", systemImage: "house", value: Place.home) {
                // No mini player on Home: Keep going is the same book, and tapping it opens the player.
                HomeView(openYou: { place = .profile }, openLibrary: { place = .library },
                         addBook: { place = .library; addRequest = true },
                         openPlayer: { fullPlayer = .init(id: $0) }).claudeAccessGate()
            }
            Tab("Library", systemImage: "books.vertical", value: Place.library) {
                LibraryView(opening: $opening, readerOpening: $readerOpening, addRequest: $addRequest, incomingFile: $incomingFile)
            }
            Tab("Notes", systemImage: "highlighter", value: Place.notes) {
                AllNotesView().safeAreaInset(edge: .bottom) { miniPlayer }
            }
            // Your reading, with Settings one tap away at the top right.
            Tab("You", systemImage: "person.crop.circle", value: Place.profile) {
                ReadingInsightsView().safeAreaInset(edge: .bottom) { miniPlayer }.claudeAccessGate()
            }
        }
        .tint(Theme.ink)   // 0.70.0 rubrication: oxblood only where it matters
        .filePickerHost(filePicker)
        .fullScreenCover(isPresented: $firstPage, onDismiss: { settings.markTipShown("firstPage") }) {
            FirstPageView(addBook: {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    place = .library
                    addRequest = true
                }
            })
        }
        .task {
            if library.books.isEmpty, !settings.hasShownTip("firstPage") { firstPage = true }
        }
        // 0.68.0 (audit D-63): ten seconds to take a delete back.
        .overlay(alignment: .bottom) {
            if let held = library.heldDelete {
                HStack(spacing: 12) {
                    Text(held.trashFolderCopy ? "Switched to the new recording"
                         : held.others.isEmpty ? "Deleted “\(held.book.title)”" : "Deleted \(held.others.count + 1) books")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button("Undo") {
                        Haptics.tap()
                        withAnimation(.snappy) { library.undoDelete() }
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                .lift(opacity: 0.15, radius: 16, y: 6)
                .padding(.horizontal, 16)
                .padding(.bottom, 96)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onAppear { UIAccessibility.post(notification: .announcement, argument: (held.trashFolderCopy ? "Switched to the new recording" : held.others.isEmpty ? "Deleted \(held.book.title)" : "Deleted \(held.others.count + 1) books") + ". Undo is available.") }
            }
        }
        .animation(.snappy, value: library.heldDelete)
        // 0.67.0: where new books go in the reading order, once per add or batch.
        .sheet(item: $placement.pending) { PlaceBookSheet(bookIDs: $0.bookIDs) }
        // 0.69.0: another recording of an audiobook already here.
        .sheet(item: $switchAsk.pending) { SwitchRecordingSheet(oldID: $0.old, newID: $0.new) }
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
                return
            }
            // A book shared or opened from Files, Mail or another app.
            guard url.isFileURL else { return }
            place = .library
            incomingFile = url
        }
    }
}

/// Room under a screen pushed inside a tab, where the tab's mini player sits (0.62.0). The mini player is attached
/// outside each tab's navigation stack, so screens pushed inside it (Settings, Storage, Insights) didn't leave room
/// for it and their last rows sat underneath.
private struct MiniPlayerRoom: ViewModifier {
    @Environment(SpeechPlayer.self) private var player
    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, player.bookID != nil ? 76 : 0)
    }
}

extension View {
    func roomForMiniPlayer() -> some View { modifier(MiniPlayerRoom()) }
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
    /// Searches every note's passage and your own words, on the phone (0.54.0).
    @State private var query = ""
    @State private var revisiting = false
    /// By book or newest first across books (0.61.0); remembered.
    @AppStorage("notesNewest") private var newest = false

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
            let words = query.trimmingCharacters(in: .whitespaces)
            List {
                if books.isEmpty {
                    EmptyLine(text: "Highlights and bookmarks from all your books gather here. Long-press a paragraph while reading and choose Highlight, or tap Clip while listening.")
                } else if words.isEmpty {
                    Section {
                        NavigationLink { NotesChatView().claudeAccessGate() } label: {
                            Label("Talk about your notes", systemImage: "bubble.left.and.text.bubble.right").frame(minHeight: 44)
                        }
                        Button { revisiting = true } label: {
                            Label("Revisit three passages", systemImage: "arrow.counterclockwise").frame(minHeight: 44)
                        }
                    }
                    Picker("Show", selection: $newest) {
                        Text("By book").tag(false)
                        Text("Newest").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                if !words.isEmpty {
                    let hits: [(book: Book, note: ReadingNote)] = books.flatMap { entry -> [(book: Book, note: ReadingNote)] in
                        entry.notes.filter { note in
                            note.text.localizedCaseInsensitiveContains(words)
                                || (note.note?.localizedCaseInsensitiveContains(words) ?? false)
                                || entry.book.title.localizedCaseInsensitiveContains(words)
                        }.map { (book: entry.book, note: $0) }
                    }
                    if hits.isEmpty {
                        Text("No notes match “\(words)”.").foregroundStyle(Theme.secondary)
                    }
                    ForEach(hits, id: \.note.id) { hit in noteLink(hit.note, in: hit.book) }
                } else if newest {
                    let all = books.flatMap { entry in entry.notes.map { (book: entry.book, note: $0) } }
                        .sorted { $0.note.createdAt > $1.note.createdAt }
                    ForEach(all, id: \.note.id) { item in noteLink(item.note, in: item.book) }
                } else {
                ForEach(books, id: \.book.id) { entry in
                    NavigationLink { NotesView(bookID: entry.book.id, pushed: true) } label: {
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
                    .accessibilityHint("Opens this book's notes.")
                }
                }
            }
            .searchable(text: $query, prompt: "Search your notes")
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $revisiting) { RevisitView() }
        }
    }

    /// One note with its book and date; opens that book's notes (0.61.0).
    private func noteLink(_ note: ReadingNote, in book: Book) -> some View {
        NavigationLink { NotesView(bookID: book.id, pushed: true) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.text).font(.system(.body, design: .serif)).foregroundStyle(Theme.ink).lineLimit(4)
                if let own = note.note, !own.isEmpty {
                    Text(own).font(.subheadline).foregroundStyle(Theme.ink).lineLimit(2)
                }
                Label("\(book.title) · \(note.createdAt.formatted(.relative(presentation: .named)))",
                      systemImage: note.kind == .highlight ? "highlighter" : "bookmark")
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }
}
