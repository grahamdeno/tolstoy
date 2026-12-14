import SwiftUI

// MARK: Talk

/// Every conversation with an author or Jung, and every shadow study, across all books. Read from the phone.
struct TalkView: View {
    @Environment(Library.self) private var library

    struct Conversation: Identifiable {
        var id: UUID { bookID }
        let bookID: UUID
        let title: String
        let with: String
        let persona: ChatPersona
        let count: Int
        let last: ChatMessage
    }

    struct Study: Identifiable {
        var id: UUID { bookID }
        let bookID: UUID
        let title: String
        let answered: Int
        let chapters: Int
        let done: Bool
    }

    @State private var conversations: [Conversation] = []
    @State private var studies: [Study] = []
    @State private var loaded = false
    @State private var chatBook: Conversation?
    @State private var studyBook: Study?
    /// Shown inside another screen's navigation (Home), so no stack of its own. From 0.51.0.
    var embedded = false
    /// The book to start with selected (Home passes the one you're in, 0.54.0).
    var preselect: UUID? = nil
    /// Talk's subject picker (0.51.0): a book with its author, Jung or a shadow study; the library; or your notes.
    enum About: String, CaseIterable { case book = "A book", library = "Your library", notes = "Your notes" }
    enum With: String, CaseIterable { case author = "The author", jung = "Jung", study = "Shadow study" }
    @State private var about: About = .book
    @State private var with: With = .author
    @State private var picked: UUID?
    @State private var startChat: Conversation?
    @State private var goLibrary = false
    /// The conversation about the whole library (Books/library-chat.json), listed with the others.
    @State private var libraryChat: [LibraryChatMessage] = []
    @State private var goNotes = false

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }

    /// Books to pick from: unfinished first (reading order), then the rest; documents too, since they can be asked about.
    private var pickable: [Book] {
        let order = library.visibleWantOrder.compactMap { library.book(id: $0) }
        let rest = library.shelfBooks.filter { b in !order.contains { $0.id == b.id } && !library.isPaperOnly(b.id) }
        return (order + rest).filter { !library.isPaperOnly($0.id) && !library.isAudio($0.id) }
    }

    private var startSection: some View {
        Section {
            Picker("About", selection: $about) {
                ForEach(About.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if about == .book {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(pickable.prefix(30)) { book in
                            Button { picked = book.id } label: {
                                VStack(spacing: 4) {
                                    BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 56)
                                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.ink, lineWidth: picked == book.id ? 2 : 0).padding(-3))
                                    Text(book.title).font(.caption2).foregroundStyle(Theme.secondary).lineLimit(2).frame(width: 64)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(book.title)
                            .accessibilityAddTraits(picked == book.id ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
                Picker("With", selection: $with) {
                    ForEach(With.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Button(startTitle) { start() }
                .buttonStyle(.tolstoyPrimary)
                .disabled(about == .book && picked == nil)
                .listRowBackground(Color.clear)
        } header: { Text("Start a conversation") }
    }

    private var startTitle: String {
        switch about {
        case .book:
            guard let id = picked, let title = library.book(id: id)?.title else { return "Pick a book" }
            switch with {
            case .author: return "Ask about \(title)"
            case .jung: return "Ask Jung about \(title)"
            case .study: return "Shadow study of \(title)"
            }
        case .library: return "Talk about your library"
        case .notes: return "Talk about your notes"
        }
    }

    private func start() {
        switch about {
        case .library: goLibrary = true
        case .notes: goNotes = true
        case .book:
            guard let id = picked, let book = library.book(id: id) else { return }
            if with == .study {
                studyBook = Study(bookID: id, title: book.title, answered: 0, chapters: 0, done: false)
            } else {
                startChat = Conversation(bookID: id, title: book.title, with: "", persona: with == .jung ? .jung : .author,
                                         count: 0, last: ChatMessage(speaker: .reader, text: ""))
            }
        }
    }

    private var content: some View {
            List {
                startSection
                if loaded && conversations.isEmpty && studies.isEmpty && libraryChat.isEmpty {
                    ContentUnavailableView {
                        Label("No conversations yet", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text("Pick a book, your library or your notes above to start one. Your conversations gather here.")
                    }
                }
                if let last = libraryChat.last {
                    Section("Your library") {
                        Button { goLibrary = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "books.vertical")
                                    .font(.title3).foregroundStyle(Theme.accent)
                                    .frame(width: 34).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Your library").font(.system(.body, design: .serif).weight(.medium)).foregroundStyle(Theme.ink)
                                    Text(last.text.replacingOccurrences(of: "\n", with: " "))
                                        .font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
                                    Text("\(libraryChat.count) \(libraryChat.count == 1 ? "message" : "messages") · \(last.date.formatted(.relative(presentation: .named)))")
                                        .font(.caption).foregroundStyle(Theme.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
                            }
                            .frame(minHeight: 44)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if let latest = conversations.first {
                    Section("Continue") {
                        Button { chatBook = latest } label: { row(latest, showQuote: true) }
                    }
                }
                if conversations.count > 1 {
                    Section("Conversations") {
                        ForEach(conversations.dropFirst()) { c in
                            Button { chatBook = c } label: { row(c, showQuote: false) }
                        }
                    }
                }
                if !studies.isEmpty {
                    Section("Shadow studies") {
                        ForEach(studies) { s in
                            Button { studyBook = s } label: {
                                HStack(spacing: 12) {
                                    BookCover(title: s.title, pdfURL: library.pdfURL(for: s.bookID), width: 34).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.title).font(.system(.body, design: .serif).weight(.medium)).foregroundStyle(Theme.ink)
                                        Text(s.done ? "Finished" : "\(s.answered) of \(s.chapters) answered")
                                            .font(.footnote).foregroundStyle(Theme.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
                                }
                                .frame(minHeight: 44)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Talk")
            .task(id: library.books.count) { await load() }
            .onAppear { if picked == nil { picked = preselect.map { library.pairedText(forAudio: $0) ?? $0 } } }
            .refreshable { await load() }
            .sheet(item: $chatBook, onDismiss: { Task { await load() } }) { c in
                ChatView(bookID: c.bookID, position: nil, quotedPassage: nil, initialPersona: c.persona).claudeAccessGate()
            }
            .sheet(item: $studyBook, onDismiss: { Task { await load() } }) { s in
                ShadowStudyView(bookID: s.bookID).claudeAccessGate()
            }
            .sheet(item: $startChat, onDismiss: { Task { await load() } }) { c in
                ChatView(bookID: c.bookID, position: nil, quotedPassage: nil, initialPersona: c.persona).claudeAccessGate()
            }
            .navigationDestination(isPresented: $goLibrary) { LibraryChatView().claudeAccessGate() }
            .onChange(of: goLibrary) { _, open in if !open { Task { await load() } } }
            .navigationDestination(isPresented: $goNotes) { NotesChatView().claudeAccessGate() }
    }

    private func row(_ c: Conversation, showQuote: Bool) -> some View {
        HStack(spacing: 12) {
            BookCover(title: c.title, pdfURL: library.pdfURL(for: c.bookID), width: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.with).font(.system(.body, design: .serif).weight(.medium)).foregroundStyle(Theme.ink)
                Text(c.title).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
                if showQuote {
                    Text(Self.preview(c.last)).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
                }
                Text(Self.subtitle(c)).font(.caption).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private static func preview(_ m: ChatMessage) -> String {
        let who: String = m.speaker == .reader ? "You" : "Reply"
        // A question about a quoted passage is stored after the passage: show the question.
        let words: String = m.speaker == .reader ? Insights.question(m.text) : m.text
        let text: String = words.replacingOccurrences(of: "\n", with: " ")
        return "\(who): \(text)"
    }

    private static func subtitle(_ c: Conversation) -> String {
        let date: String = c.last.date.formatted(.relative(presentation: .named))
        return "\(c.count) \(c.count == 1 ? "message" : "messages") · \(date)"
    }

    /// Reads every book's conversation and shadow study off the main thread, newest conversation first.
    private func load() async {
        let books = library.books.map { (id: $0.id, title: $0.title, author: library.author(of: $0.id)) }
        let store = library.store
        let found = await Task.detached(priority: .userInitiated) { () -> ([Conversation], [Study]) in
            var talks: [Conversation] = []
            var studies: [Study] = []
            for b in books {
                let chat = store.loadChat(for: b.id)
                if let last = chat.messages.last {
                    let persona: ChatPersona = chat.messages.last(where: { $0.persona != nil })?.persona ?? .author
                    let name: String = persona.displayName(authorName: chat.authorName ?? b.author)
                    talks.append(Conversation(bookID: b.id, title: b.title, with: name, persona: persona,
                                              count: chat.messages.count, last: last))
                }
                if let study = store.loadShadowStudy(for: b.id), study.status == .inProgress || study.status == .done {
                    studies.append(Study(bookID: b.id, title: b.title, answered: study.entries.filter { !$0.skipped }.count,
                                         chapters: study.chapters.count, done: study.status == .done))
                }
            }
            talks.sort { $0.last.date > $1.last.date }
            return (talks, studies)
        }.value
        conversations = found.0
        studies = found.1
        libraryChat = await Task.detached(priority: .userInitiated) { store.loadLibraryChat() }.value
        loaded = true
    }
}

// MARK: Discover

/// Finding what to read and listen to next: suggestions, free editions, missing audiobooks, cheap copies, the list.
struct DiscoverView: View {
    @Environment(Library.self) private var library
    @State private var findingFree = false
    @State private var bookList: BookListFile?
    @State private var exporting = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        LibraryChatView()
                    } label: {
                        tool("Talk about your library", "Ask Claude about your books and reading order, and apply a new order", systemImage: "bubble.left.and.text.bubble.right")
                    }
                    NavigationLink {
                        ShortReadsView()
                    } label: {
                        tool("Find a short read", "Your unfinished books with the least time left", systemImage: "timer")
                    }
                }

                Section {
                    SuggestNextCard()
                } header: { Text("What to read next") }

                Section {
                    Button { findingFree = true } label: {
                        tool("Find a free edition", "Project Gutenberg and LibriVox", systemImage: "arrow.down.circle")
                    }
                    NavigationLink {
                        EditionsView()
                    } label: {
                        tool("Check editions", "Are your audiobook, ebook and paper copy the same edition?", systemImage: "checkmark.seal")
                    }
                    NavigationLink {
                        MissingAudiobooksView()
                    } label: {
                        tool("Audiobooks you're missing", missingLine, systemImage: "headphones")
                    }
                    Button {
                        exporting = true
                        Task {
                            bookList = BookListFile(text: await library.bookListText())
                            exporting = false
                        }
                    } label: {
                        tool(exporting ? "Making the list…" : "Export book list", "For sharing, with ISBNs", systemImage: "list.bullet.rectangle")
                    }
                    .disabled(exporting)
                } header: { Text("Find") } footer: {
                    Text("To find a copy without copy protection, open Audiobooks you're missing, or a book's menu, and choose Find a cheap copy.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Discover")
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .book(let id): BookPageView(bookID: id)
                case .collection(.mostWanted): WantListView()
                case .collection(let filter): CollectionView(filter: filter)
                case .reader(let id): BookView(bookID: id, onDeleted: {})
                }
            }
            .sheet(isPresented: $findingFree) { FindEditionSheet(bookID: nil) }
            .sheet(item: $bookList) { BookListSheet(file: $0) }
        }
    }

    private var missingLine: String {
        let n = library.booksMissingAudiobooks.count
        return n == 0 ? "Every book has its audiobook" : "\(n) \(n == 1 ? "book has" : "books have") no audiobook"
    }

    private func tool(_ title: String, _ detail: String, systemImage: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).font(.title3).foregroundStyle(Theme.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.ink)
                Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

/// Ebooks and scans with no audiobook. An audiobook already here under a like title is offered to link first
/// (no download needed); the rest can each be searched, or all at once with Get free recordings (0.48.0).
struct MissingAudiobooksView: View {
    @Environment(Library.self) private var library
    @State private var free: UUID?
    @State private var cheap: UUID?
    @State private var gettingAll = false

    private struct Target: Identifiable { let id: UUID }

    var body: some View {
        let all = library.booksMissingAudiobooks
        let have: [(book: Book, audio: UUID)] = all.compactMap { b in library.audiobookYouHave(for: b.id).map { (b, $0) } }
        let missing = all.filter { b in !have.contains { $0.book.id == b.id } }
        List {
            if all.isEmpty {
                Text("Every book in your library has its audiobook.").foregroundStyle(Theme.secondary)
            }
            if !have.isEmpty {
                Section {
                    ForEach(have, id: \.book.id) { pair in
                        HStack(spacing: 12) {
                            cover(pair.book)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pair.book.title).font(.system(.body, design: .serif).weight(.medium)).foregroundStyle(Theme.ink).lineLimit(2)
                                Text("Audiobook: \(library.book(id: pair.audio)?.title ?? "")").font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Link") { withAnimation { _ = library.link(pair.book.id, pair.audio) } }
                                .buttonStyle(.tolstoySecondary)
                                .fixedSize()
                                .accessibilityLabel("Link \(pair.book.title) with its audiobook")
                        }
                    }
                    if have.count > 1 {
                        Button("Link all \(have.count)") {
                            withAnimation { for pair in have { _ = library.link(pair.book.id, pair.audio) } }
                        }
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44)
                    }
                } header: { Text("Already in your library") } footer: {
                    Text("These audiobooks look like yours but aren't linked. Linking them shows them as one book.")
                }
            }
            if !missing.isEmpty {
                Section {
                    Button { gettingAll = true } label: {
                        Label("Get free recordings", systemImage: "arrow.down.circle")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.tolstoyPrimary)
                    .listRowBackground(Color.clear)
                    ForEach(missing) { book in
                        HStack(spacing: 12) {
                            cover(book)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(book.title).font(.system(.body, design: .serif).weight(.medium)).foregroundStyle(Theme.ink).lineLimit(2)
                                if let author = library.author(of: book.id) { Text(author).font(.footnote).foregroundStyle(Theme.secondary) }
                            }
                            Spacer()
                            Menu {
                                Button("Find a free recording", systemImage: "arrow.down.circle") { free = book.id }
                                Button("Find a cheap copy", systemImage: "tag") { cheap = book.id }
                            } label: {
                                Image(systemName: "magnifyingglass").frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel("Find the audiobook of \(book.title)")
                        }
                    }
                } header: { Text("No audiobook yet") }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Missing audiobooks")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { free.map(Target.init) }, set: { free = $0?.id })) { FindEditionSheet(bookID: $0.id, prefer: .audiobooks) }
        .sheet(item: Binding(get: { cheap.map(Target.init) }, set: { cheap = $0?.id })) { CheapCopySheet(bookID: $0.id).claudeAccessGate() }
        .sheet(isPresented: $gettingAll) { GetAllRecordingsSheet(bookIDs: missing.map(\.id)) }
    }

    private func cover(_ book: Book) -> some View {
        BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 34).accessibilityHidden(true)
    }
}

/// Get free recordings (0.48.0): looks up each book's title on LibriVox, one at a time, keeps the recordings whose
/// title matches, and lets the reader untick any before they all download in the background. Only the titles are
/// sent, to LibriVox.
struct GetAllRecordingsSheet: View {
    let bookIDs: [UUID]
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var checked = 0
    @State private var matches: [UUID: BookFinder.Found] = [:]
    @State private var chosen: Set<UUID> = []
    @State private var finished = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !finished {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Looking on LibriVox · \(checked) of \(bookIDs.count)").foregroundStyle(Theme.secondary)
                        }
                    } else if matches.isEmpty {
                        Text("LibriVox has no recordings of these. Most free recordings are of books published before 1929.")
                            .foregroundStyle(Theme.secondary)
                    }
                } footer: {
                    Text("Only each title is sent, to LibriVox. Recordings download from the Internet Archive and keep going if you leave.")
                }
                let found = bookIDs.filter { matches[$0] != nil }
                if !found.isEmpty {
                    Section("Found") {
                        ForEach(found, id: \.self) { id in
                            if let match = matches[id] {
                                Button {
                                    if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: chosen.contains(id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(chosen.contains(id) ? Theme.accent : Theme.secondary)
                                            .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(match.title).font(.system(.body, design: .serif)).foregroundStyle(Theme.ink)
                                            let length = match.seconds.map { ListeningTime.short(Double($0)) }
                                            Text([match.author, length].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                                .font(.footnote).foregroundStyle(Theme.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(chosen.contains(id) ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            .navigationTitle("Free recordings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "Get" : "Get \(chosen.count)") {
                        for id in bookIDs where chosen.contains(id) {
                            if let match = matches[id] { JobQueue.shared.get(match, for: id) }
                        }
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .task { await look() }
        }
    }

    private func look() async {
        for id in bookIDs {
            guard !Task.isCancelled, let book = library.book(id: id) else { checked += 1; continue }
            if let results = try? await BookFinder.librivox(book.title),
               let best = FindEditionSheet.bestMatch(results, title: book.title, show: .audiobooks) {
                matches[id] = best
                chosen.insert(id)
            }
            checked += 1
            try? await Task.sleep(for: .milliseconds(400))   // gentle on LibriVox
        }
        finished = true
    }
}

extension Library {
    /// Books (not documents, not paper-only) that are text with no paired audiobook, title order.
    var booksMissingAudiobooks: [Book] {
        books.filter { kind(of: $0) == .book && !isAudio($0.id) && !isPaperOnly($0.id) && pairedAudio(forText: $0.id) == nil }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

/// Find a short read (from 0.46.0): unfinished books, shortest time left first. Worked out on the phone.
/// A book with its audiobook counts the narrator's time left; otherwise the text at 1x.
struct ShortReadsView: View {
    @Environment(Library.self) private var library
    @State private var rows: [Row]?

    struct Row: Identifiable, Sendable {
        let id: UUID
        let title: String
        let seconds: Double
        let listening: Bool
    }

    /// Up to four hours counts as short. If nothing is, the five shortest are shown.
    static let shortLimit: Double = 4 * 3600

    static func pick(_ rows: [Row]) -> [Row] {
        let sorted = rows.filter { $0.seconds > 0 }.sorted { $0.seconds < $1.seconds }
        let short = sorted.filter { $0.seconds <= shortLimit }
        return short.isEmpty ? Array(sorted.prefix(5)) : short
    }

    var body: some View {
        List {
            if let rows {
                if rows.isEmpty {
                    Text("No unfinished books with text or audio yet.").foregroundStyle(Theme.secondary)
                } else {
                    Section {
                        ForEach(rows) { row in
                            NavigationLink(value: LibraryRoute.book(row.id)) {
                                HStack(spacing: 12) {
                                    BookCover(title: row.title, pdfURL: library.pdfURL(for: row.id), width: 34).accessibilityHidden(true)
                                    Text(row.title)
                                        .font(.system(.body, design: .serif).weight(.medium))
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Label(ListeningTime.short(row.seconds), systemImage: row.listening ? "headphones" : "text.book.closed")
                                        .font(.footnote.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(Theme.secondary)
                                }
                            }
                            .accessibilityLabel("\(row.title), about \(ListeningTime.short(row.seconds)) left")
                        }
                    } footer: {
                        Text(rows.contains { $0.seconds > Self.shortLimit }
                             ? "Nothing under four hours, so these are your five shortest."
                             : "Time left at normal speed. Books with an audiobook use the narrator's time.")
                    }
                }
            } else {
                HStack(spacing: 10) { ProgressView(); Text("Measuring your books…").foregroundStyle(Theme.secondary) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Short reads")
        .task { await load() }
    }

    private func load() async {
        var ready: [Row] = []
        var texts: [Book] = []
        for book in library.shelfBooks where !library.isFinished(book.id) && library.kind(of: book) == .book && !library.isPaperOnly(book.id) {
            // An audiobook with its ebook is listed once, as the ebook.
            if library.isAudio(book.id), library.pairedText(forAudio: book.id) != nil { continue }
            if let audio = TimeLeft.audio(book.id, library: library) {
                ready.append(Row(id: book.id, title: book.title, seconds: audio.seconds, listening: true))
            } else {
                texts.append(book)
            }
        }
        let counted: [Row] = await Task.detached(priority: .userInitiated) {
            texts.map { book in
                Row(id: book.id, title: book.title,
                    seconds: TimeLeft.text(book), listening: false)
            }
        }.value
        rows = Self.pick(ready + counted)
    }
}
