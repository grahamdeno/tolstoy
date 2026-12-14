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

    var body: some View {
        NavigationStack {
            List {
                if loaded && conversations.isEmpty && studies.isEmpty {
                    ContentUnavailableView {
                        Label("No conversations yet", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text("Open a book and choose Talk to the author or Talk to Jung. Your conversations gather here.")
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
            .refreshable { await load() }
            .sheet(item: $chatBook, onDismiss: { Task { await load() } }) { c in
                ChatView(bookID: c.bookID, position: nil, quotedPassage: nil, initialPersona: c.persona).claudeAccessGate()
            }
            .sheet(item: $studyBook, onDismiss: { Task { await load() } }) { s in
                ShadowStudyView(bookID: s.bookID).claudeAccessGate()
            }
        }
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
                        tool(exporting ? "Making the list…" : "Export book list", "For Grok, with ISBNs", systemImage: "list.bullet.rectangle")
                    }
                    .disabled(exporting)
                } header: { Text("Find") } footer: {
                    Text("To find a DRM-free copy of a book, open Audiobooks you're missing, or a book's menu, and choose Find a cheap copy.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Discover")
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

/// Ebooks and scans with no audiobook: search for a free recording or a DRM-free copy of each.
struct MissingAudiobooksView: View {
    @Environment(Library.self) private var library
    @State private var free: UUID?
    @State private var cheap: UUID?

    private struct Target: Identifiable { let id: UUID }

    var body: some View {
        List {
            let books = library.booksMissingAudiobooks
            if books.isEmpty {
                Text("Every book in your library has its audiobook.").foregroundStyle(Theme.secondary)
            }
            ForEach(books) { book in
                HStack(spacing: 12) {
                    BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 34).accessibilityHidden(true)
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
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Missing audiobooks")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { free.map(Target.init) }, set: { free = $0?.id })) { FindEditionSheet(bookID: $0.id) }
        .sheet(item: Binding(get: { cheap.map(Target.init) }, set: { cheap = $0?.id })) { CheapCopySheet(bookID: $0.id).claudeAccessGate() }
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
                            NavigationLink(value: row.id) {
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
        .navigationDestination(for: UUID.self) { BookPageView(bookID: $0) }
        .task { await load() }
    }

    private func load() async {
        var ready: [Row] = []
        var texts: [Book] = []
        for book in library.shelfBooks where !library.isFinished(book.id) && library.kind(of: book) == .book && !library.isPaperOnly(book.id) {
            if let info = library.audioInfo(for: book.id) {
                // An audiobook with its ebook is listed once, as the ebook.
                if library.pairedText(forAudio: book.id) != nil { continue }
                ready.append(Row(id: book.id, title: book.title, seconds: max(0, info.duration - info.seconds), listening: true))
            } else if let audioID = library.pairedAudio(forText: book.id), let info = library.audioInfo(for: audioID) {
                ready.append(Row(id: book.id, title: book.title, seconds: max(0, info.duration - info.seconds), listening: true))
            } else {
                texts.append(book)
            }
        }
        let counted: [Row] = await Task.detached(priority: .userInitiated) {
            texts.map { book in
                Row(id: book.id, title: book.title,
                    seconds: ListeningTime.estimate(book: book, at: book.position, speed: 1).bookLeft, listening: false)
            }
        }.value
        rows = Self.pick(ready + counted)
    }
}
