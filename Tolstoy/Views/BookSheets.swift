import SwiftUI

extension PlayerSheet {
    /// The sheet's screen. Shared by the player and the book page.
    @MainActor
    func view(bookID: UUID, clouds: Bool = false) -> some View {
        screen(bookID: bookID)
            .bookSheetStyle(bookID: bookID, clouds: clouds)
            .presentationDetents(self.isShort ? [.medium, .large] : [.large])
            .claudeAccessGate()
    }

    /// Short sheets open at half height, so the player still shows above them.
    private var isShort: Bool {
        switch self {
        case .timer, .speed, .voice, .details, .log, .pair: return true
        default: return false
        }
    }

    @MainActor @ViewBuilder
    private func screen(bookID: UUID) -> some View {
        switch self {
        case .contents: ContentsSheet(bookID: bookID)
        case .notes: NotesView(bookID: bookID)
        case .timer: ListeningSheet(focus: .timer)
        case .speed: ListeningSheet(focus: .speed)
        case .voice: VoiceSheet()
        case .shadow: ShadowStudyEntry(bookID: bookID)
        case .reading: ReadingControls()
        case .details: DetailsSheet(bookID: bookID)
        case .log: ListenLogSheet(bookID: bookID)
        case .find: FindInBookSheet(bookID: bookID)
        case .pair: PairPickerView(bookID: bookID)
        case .cover: CoverPickerSheet(bookIDs: [bookID])
        case .copies: CheapCopySheet(bookID: bookID)
        case .print: PrintSheet(bookID: bookID)
        case .google: MakeAudiobookSheet(bookID: bookID)
        case .edit: EditDetailsSheet(bookID: bookID)
        case .edition: FindEditionSheet(bookID: bookID)
        case .narrator: FindNarratorSheet(bookID: bookID)
        }
    }
}

/// The "…" menu for a book, the same in the player and on the book page (grouped in 0.61.0).
struct BookMoreItems: View {
    let bookID: UUID
    let open: (PlayerSheet) -> Void
    let askReconvert: () -> Void
    let askDelete: () -> Void
    /// Ask about this, where the screen can open the conversation at the reader's place.
    var ask: (() -> Void)? = nil

    @Environment(ConversionQueue.self) private var conversion
    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player

    var body: some View {
        if let book = library.book(id: bookID) {
            let here = player.isActive(for: bookID) ? player.position : book.position
            let audio = library.isAudio(bookID)
            // A book only on paper has no text here: no find, quote card, voice, text size or shadow study (0.61.8).
            let paper = library.isPaperOnly(bookID)
            Section {
                Button(library.isFinished(bookID) ? "Mark as not finished" : "Mark as finished", systemImage: "checkmark.circle") {
                    library.setFinished(bookID, !library.isFinished(bookID))
                }
                if library.isWanted(bookID), library.wantAbove(bookID) != nil {
                    Button("Read next", systemImage: "arrow.up.to.line") { library.moveWantToTop(bookID) }
                }
                if library.isWanted(bookID), let place = library.wantRank(bookID), place < library.wantCountOnList {
                    Button("Read last", systemImage: "arrow.down.to.line") { library.moveWantToBottom(bookID) }
                }
                Button("About this book", systemImage: "info.circle") { open(.details) }
                Button("Edit details", systemImage: "pencil") { open(.edit) }
            }
            Section {
                if let ask { Button("Ask about this", systemImage: "bubble.left.and.bubble.right", action: ask) }
                if !audio && !paper { Button("Find in book", systemImage: "magnifyingglass") { open(.find) } }
                Button("Listen log", systemImage: "clock.arrow.circlepath") { open(.log) }
                if !audio, !paper, let passage = library.passage(bookID: bookID, at: here), !passage.isEmpty {
                    ShareLink(item: QuoteCardImage(text: passage, bookTitle: book.title),
                              preview: SharePreview("Quote card", image: Image(systemName: "quote.opening"))) {
                        Label("Share a quote card", systemImage: "square.and.arrow.up")
                    }
                }
            }
            if !paper {
                Section {
                    if !audio {
                        Button("Voice", systemImage: "waveform") { open(.voice) }
                        Button("Text size and theme", systemImage: "textformat.size") { open(.reading) }
                    }
                    // From 0.61.0 also for audiobooks: the linked ebook's text, or the titles and what Claude knows.
                    Button("Shadow study", systemImage: "list.number") { open(.shadow) }
                }
            }
            Section {
                Menu {
                    shelfMenu
                    let other: LibraryKind = library.kind(of: book) == .book ? .document : .book
                    Button("Mark as \(other.title.lowercased())", systemImage: other.systemImage) { library.setKind(other, for: bookID) }
                    if let partner = library.partner(of: bookID) {
                        // 0.62.0: named for what it's linked to; an audiobook linked to a paper-only book said "ebook".
                        Button("Unlink from the \(Self.copyName(partner, library: library))", systemImage: "link") {
                            library.unpair(bookID)
                        }
                    } else {
                        Button(audio ? "Link with an ebook or PDF" : "Link with an audiobook", systemImage: "link") {
                            open(.pair)
                        }
                    }
                    // Not when the paper copy is already recorded on the linked book: it shows on the book page.
                    let paperOnPartner = library.partner(of: bookID).map { library.printCopy($0) != nil } ?? false
                    if library.kind(of: book) == .book, !paperOnPartner {
                        Button(library.printCopy(bookID) == nil ? "I have a paper copy" : "Paper copy", systemImage: "book.closed") { open(.print) }
                    }
                } label: {
                    Label("Organize", systemImage: "folder")
                }
                Menu {
                    if !library.isPaperOnly(bookID), library.partner(of: bookID) == nil {
                        Button(audio ? "Get the ebook" : "Get the audiobook", systemImage: audio ? "book" : "headphones") { open(.edition) }
                    }
                    // 0.69.0: other recordings, with this one left out; Switch when one is in.
                    if audio, !library.madeAudio.contains(bookID) {
                        Button("Find another narrator", systemImage: "person.wave.2") { open(.narrator) }
                    }
                    Button(library.lacksCover(bookID) ? "Find a cover" : "Find a different cover", systemImage: "photo") { open(.cover) }
                    if library.hasFoundCover(bookID) {
                        Button("Use the book's own cover", systemImage: "arrow.uturn.backward") { library.removeFoundCover(for: bookID) }
                    }
                    if library.kind(of: book) == .book {
                        Button("Find a cheap copy", systemImage: "tag") { open(.copies) }
                    }
                    if !audio, library.pairedAudio(forText: bookID) == nil, book.convertedCount > 0 {
                        Button("Make an audiobook with a Google voice", systemImage: "waveform") { open(.google) }
                    }
                    if book.convertedCount > 0 && !library.isEPUB(bookID) && !audio {
                        Button("Convert again with pictures", systemImage: "arrow.triangle.2.circlepath", action: askReconvert)
                            .disabled(conversion.isConverting(bookID) || conversion.isWaiting(bookID) || library.isReconverting(bookID))
                    }
                } label: {
                    Label("Get", systemImage: "arrow.down.circle")
                }
            }
            Section {
                Button("Delete from this iPhone", systemImage: "trash", role: .destructive, action: askDelete)
            }
        }
    }

    /// What a linked copy is called in the menu: "audiobook", "EPUB", "PDF" or "hardcover".
    @MainActor
    static func copyName(_ id: UUID, library: Library) -> String {
        if library.isAudio(id) { return "audiobook" }
        if library.isPaperOnly(id) { return library.printCopy(id)?.format.title.lowercased() ?? "paper copy" }
        return library.isEPUB(id) ? "EPUB" : "PDF"
    }

    @ViewBuilder private var shelfMenu: some View {
        Menu {
            ForEach(library.shelves) { shelf in
                Button {
                    library.move(bookID: bookID, toShelf: shelf.id)
                } label: {
                    if library.shelf(containing: bookID)?.id == shelf.id {
                        Label(shelf.name, systemImage: "checkmark")
                    } else {
                        Text(shelf.name)
                    }
                }
            }
            if library.shelf(containing: bookID) != nil {
                Button("Take off shelf") { library.move(bookID: bookID, toShelf: nil) }
            }
        } label: {
            Label("Move to shelf", systemImage: "books.vertical")
        }
    }
}

/// Shadow study on an audiobook uses its linked ebook when there is one (0.61.0).
struct ShadowStudyEntry: View {
    let bookID: UUID
    @Environment(Library.self) private var library

    var body: some View {
        let target = library.isAudio(bookID) ? (library.pairedText(forAudio: bookID) ?? bookID) : bookID
        ShadowStudyView(bookID: target).id(target)
    }
}

/// The confirmations behind the "…" menu's Convert again and Delete.
struct BookActionAlerts: ViewModifier {
    let bookID: UUID
    @Binding var confirmReconvert: Bool
    @Binding var confirmDelete: Bool
    let onDeleted: () -> Void

    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.claudeAccess) private var claudeAccess

    private var deleteTitle: String {
        if library.isAudio(bookID) { return "Delete this audiobook?" }
        if let book = library.book(id: bookID), library.kind(of: book) == .document { return "Delete this document?" }
        return "Delete this book?"
    }

    /// Names the linked copies that stay, so deleting one copy never looks like deleting the book.
    private var deleteMessage: String {
        let title: String = library.book(id: bookID)?.title ?? ""
        var text = "“\(title)” will be deleted from this iPhone, including its file, converted text, notes and conversations."
        if let others = library.otherCopiesLine(deleting: bookID) { text += " " + others }
        return text
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: confirmReconvert) { _, asked in
                // The price check and permission come from the gate.
                guard asked else { return }
                confirmReconvert = false
                claudeAccess(.convert([bookID], now: true, again: true))
            }
            // 0.68.0 (audit D-63): no alert; Delete acts at once and the Undo banner shows for ten seconds.
            .onChange(of: confirmDelete) { _, asked in
                guard asked else { return }
                confirmDelete = false
                conversion.remove(bookID: bookID)
                if player.isActive(for: bookID) { player.stop() }
                onDeleted()
                // Let the screen close before the book disappears from under it.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    library.deleteWithUndo(bookID: bookID)
                }
            }
    }
}

extension View {
    func bookActionAlerts(bookID: UUID, confirmReconvert: Binding<Bool>, confirmDelete: Binding<Bool>,
                          onDeleted: @escaping () -> Void) -> some View {
        modifier(BookActionAlerts(bookID: bookID, confirmReconvert: confirmReconvert, confirmDelete: confirmDelete,
                                  onDeleted: onDeleted))
    }
}

/// About the book: a recap and the people so far, then the facts.
struct DetailsSheet: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let book = library.book(id: bookID) {
                List {
                    Section {
                        StorySoFarCard(bookID: bookID, showsAllPeople: true)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                    Section("Facts") {
                        LabeledContent(library.isEPUB(bookID) ? "Chapters" : "Pages", value: "\(book.pageCount)")
                        if !library.isEPUB(bookID) {
                            LabeledContent("Turned into text", value: "\(book.convertedCount) of \(book.pageCount)")
                        }
                        if library.hasChapters(bookID) {
                            LabeledContent("Chapters found", value: "\(library.chapterCount(for: bookID))")
                        }
                        LabeledContent("Listening time", value: "About \(ListeningTime.label(totalSeconds(book))) at \(AppSettings.speedLabel(settings.speedMultiplier))")
                        LabeledContent("Type", value: library.kind(of: book).title)
                        LabeledContent("Shelf", value: library.shelf(containing: bookID)?.name ?? "None")
                        LabeledContent("Added", value: book.createdAt.formatted(date: .abbreviated, time: .omitted))
                        LabeledContent("From", value: library.isEPUB(bookID) ? "EPUB" : "Scanned PDF")
                        LabeledContent("Reading order", value: library.wantRank(bookID).map { "Number \($0)" } ?? "Finished")
                        LabeledContent("Finished", value: library.isFinished(bookID) ? "Yes" : "Not yet")
                        LabeledContent("Notes", value: "\(library.linkedNotes(for: bookID).count)")
                    }
                }
                .navigationTitle(book.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }

    private func totalSeconds(_ book: Book) -> Double {
        ListeningTime.estimate(book: book, at: .start, speed: settings.speedMultiplier).bookLeft
    }
}

/// Every play, pause, move and timer stop, newest first. Tap a line to go back to that spot.
struct ListenLogSheet: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            let log = library.listenLog(for: bookID)
            let days = Dictionary(grouping: log) { Calendar.current.startOfDay(for: $0.date) }
                .sorted { $0.key > $1.key }
            List {
                Section {
                    Text("Tap a line to go back to that spot. Handy when you dozed off or a skip went too far.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                if log.isEmpty {
                    Text("Nothing yet. Plays, pauses, moves and sleep timer stops show here.")
                        .foregroundStyle(Theme.secondary)
                }
                ForEach(days, id: \.key) { day in
                    Section(day.key.formatted(date: .abbreviated, time: .omitted)) {
                        ForEach(day.value) { event in
                            Button { go(to: event.position) } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(event.title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                                        Text("\(place(event.position)) · \(event.date.formatted(date: .omitted, time: .shortened))")
                                            .font(.subheadline)
                                            .foregroundStyle(Theme.secondary)
                                    }
                                    Spacer()
                                    if let from = event.from {
                                        Text("from \(place(from))")
                                            .font(.caption)
                                            .foregroundStyle(Theme.secondary)
                                            .multilineTextAlignment(.trailing)
                                    }
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .accessibilityHint("Goes back to this spot")
                        }
                    }
                }
            }
            .navigationTitle("Listen log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { confirmClear = true }.disabled(log.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Clear the listen log?", isPresented: $confirmClear) {
                Button("Clear", role: .destructive) { library.clearLog(for: bookID) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This book's log is erased. Your place in the book stays.")
            }
        }
    }

    private func place(_ position: ReadingPosition) -> String {
        if library.hasChapters(bookID), let found = library.section(for: bookID, page: position.page) {
            return "\(found.section.title), page \(position.page + 1)"
        }
        return "\(library.unitName(for: bookID)) \(position.page + 1)"
    }

    private func go(to position: ReadingPosition) {
        if player.isActive(for: bookID) {
            player.go(to: position, in: bookID)
        } else {
            library.setPosition(bookID: bookID, position: position)
        }
        dismiss()
    }
}

/// Search the converted text and jump to a match.
struct FindInBookSheet: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [BookSearch.Match] = []
    @State private var searched = false
    @State private var searching = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Word or phrase", text: $query)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit(search)
                        .frame(minHeight: 44)
                }
                if searching {
                    HStack(spacing: 8) { ProgressView(); Text("Searching…").foregroundStyle(Theme.secondary) }
                } else if searched {
                    Section(BookSearch.countLabel(results.count)) {
                        ForEach(results) { match in
                            Button { go(to: match.position) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(library.unitName(for: bookID)) \(match.position.page + 1)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.secondary)
                                    Text(match.snippet)
                                        .font(.system(.body, design: .serif))
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(3)
                                }
                                .frame(minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                        }
                    }
                }
            }
            .navigationTitle("Find in book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { focused = true }
        }
    }

    private func search() {
        guard let book = library.book(id: bookID) else { return }
        let needle = query
        searching = true
        Task { @MainActor in
            let found = await Task.detached(priority: .userInitiated) { BookSearch.find(needle, in: book) }.value
            results = found
            searched = true
            searching = false
        }
    }

    private func go(to position: ReadingPosition) {
        if player.isActive(for: bookID) {
            player.go(to: position, in: bookID)
        } else {
            library.setPosition(bookID: bookID, position: position)
        }
        dismiss()
    }
}

enum BookSearch {
    struct Match: Identifiable, Hashable {
        var position: ReadingPosition
        var snippet: String
        var id: String { "\(position.page)-\(position.chunk)" }
    }

    static let limit = 200

    static func countLabel(_ n: Int) -> String {
        switch n {
        case 0: return "No matches"
        case 1: return "1 match"
        default: return "\(n)\(n == limit ? "+" : "") matches"
        }
    }

    /// Paragraphs containing the words, ignoring case and accents, in book order. Searches only on the phone.
    static func find(_ query: String, in book: Book) -> [Match] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2 else { return [] }
        var matches: [Match] = []
        for page in book.pages {
            guard let text = page.text else { continue }
            for (i, chunk) in TextChunker.chunks(from: text).enumerated() {
                let plain = FigureMarkup.plainText(chunk)
                guard let range = plain.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
                matches.append(Match(position: ReadingPosition(page: page.index, chunk: i), snippet: snippet(plain, around: range)))
                if matches.count >= limit { return matches }
            }
        }
        return matches
    }

    static func snippet(_ text: String, around range: Range<String.Index>) -> String {
        let start = text.index(range.lowerBound, offsetBy: -60, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 100, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + String(text[start..<end]) + (end < text.endIndex ? "…" : "")
    }
}
