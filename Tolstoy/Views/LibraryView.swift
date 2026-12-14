import SwiftUI
import UniformTypeIdentifiers

/// The library home, laid out like Hope's Studio: a short list of places (All, Books, Documents, then your shelves),
/// each opening a grid of covers.
struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.claudeAccess) private var claudeAccess

    /// One question for the new scanned items, with pages and price. Asked only when a key is already saved;
    /// otherwise each item's page offers to set one up. Skipped when there's an import problem to read first.
    private func addBooks() {
        filePicker.pick(ImportRunner.contentTypes, multiple: true) { result in
            Task { @MainActor in
                    let outcome = await ImportRunner.run(result, library: library, conversion: conversion, settings: settings)
                    shelfSuggestions.suggest(for: outcome.added.map(\.id))
                    // One item opens straight away; several stay on the library so you can see them all.
                    if outcome.added.count == 1, outcome.decisions.isEmpty, let only = outcome.added.first { path.append(.book(only.id)) }
                    importNotice = outcome.notice
                    askToConvert(outcome)
                }
        }
    }

    private func askToConvert(_ outcome: ImportRunner.Outcome) {
        let ids = ImportRunner.needsConverting(outcome, library: library)
        if !outcome.decisions.isEmpty {
            dialogs.importDecisions = ImportDecisionList(items: outcome.decisions)
            return
        }
        guard !ids.isEmpty, outcome.notice == nil else { return }
        // Scanned PDFs are read on the iPhone first, free; Claude is the upgrade on the book's page. A PDF paired
        // with an audiobook is read chapter by chapter as the narrator gets there.
        if settings.readOnPhoneFirst {
            for id in ids where !library.isEPUB(id) && library.pairedAudio(forText: id) == nil { onDevice.read(bookID: id) }
            return
        }
        guard settings.hasAPIKey else { return }
        claudeAccess(.convert(ids, now: false))
    }
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player
    @Environment(OnDeviceQueue.self) private var onDevice
    @Environment(ShelfSuggestionQueue.self) private var shelfSuggestions

    @Environment(FilePicker.self) private var filePicker
    @State private var importNotice: ImportNotice?
    @State private var query = ""
    @Namespace private var coverZoom
    /// The full player opened from the home screen's mini player.
    @State private var homePlayer: BookPageView.PlayerTarget?
    /// First Page: the first launch shows one sample page before anything else.
    @State private var firstPage = false
    @State private var lens = false
    @State private var showSuggestions = false
    /// With Lens as home, the library lists are shown when the reader taps Library.
    @State private var showLists = false
    /// Lens has its own tab now; the library is always the library.
    private var lensShowing: Bool { false }
    @State private var findingFree = false
    @State private var askTidy = false
    @State private var addingPaper = false
    @State private var noDuplicates = false
    /// The books to find covers for, taken when the menu item is tapped. Opening the sheet from this value
    /// (not a separate flag) means the sheet always gets the list just made, never an older empty one.
    @State private var coverQueue: CoverQueue?
    @State private var checkingCovers = false
    @State private var exportingList = false
    @State private var bookList: BookListFile?
    struct CoverQueue: Identifiable { let id = UUID(); let bookIDs: [UUID] }
    /// A book to open, from a widget link handled by the tabs.
    @Binding var opening: UUID?
    @State private var dialogs = LibraryDialogState()
    @State private var path: [LibraryRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.books.isEmpty {
                    emptyState
                } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    LibrarySearchResults(query: query)
                } else if lensShowing {
                    LensView(embedded: true)
                } else {
                    home
                }
            }
            .background(Theme.ground.ignoresSafeArea())
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Titles and chapters")
            // No word shown at the top; "Library" still names the screen for VoiceOver and the back button.
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .book(let id): BookPageView(bookID: id).navigationTransition(.zoom(sourceID: id, in: coverZoom))
                case .collection(.mostWanted): WantListView()
                case .collection(let filter): CollectionView(filter: filter)
                case .reader(let id): BookView(bookID: id, onDeleted: { path = [] })
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // On an empty library the center "Add a PDF" button is the only way in.
                    if Self.showsToolbarAdd(bookCount: library.shelfBooks.count) {
                        Menu {
                            Button("Add PDFs, EPUBs or audiobooks", systemImage: "doc.badge.plus") { addBooks() }
                            Button("Add a book on paper", systemImage: "barcode.viewfinder") { addingPaper = true }
                            Button("New shelf", systemImage: "books.vertical") { startNewShelf() }
                            Button("Find a free book", systemImage: "magnifyingglass") { findingFree = true }
                            Button("Find missing covers", systemImage: "photo.on.rectangle") {
                                // Taken once, so keeping one skips none.
                                checkingCovers = true
                                Task {
                                    coverQueue = CoverQueue(bookIDs: await library.findBooksLackingCovers())
                                    checkingCovers = false
                                }
                            }
                            .disabled(checkingCovers)
                            Button("Export book list", systemImage: "list.bullet.rectangle") {
                                exportingList = true
                                Task {
                                    bookList = BookListFile(text: await library.bookListText())
                                    exportingList = false
                                }
                            }
                            .disabled(exportingList)
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("Add")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                // The book that's loaded stays one tap away on the home screen (not while searching).
                // Also on Lens, so the full player (timer, speed, Night Glass) is one tap away.
                if path.isEmpty, query.isEmpty, let id = player.bookID, let book = library.book(id: id) {
                    MiniPlayer(book: book, openPlayer: { homePlayer = .init(id: id) }, talk: {}, canTalk: false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: player.bookID)
            .fullScreenCover(isPresented: $firstPage, onDismiss: { settings.markTipShown("firstPage") }) {
                FirstPageView(addBook: {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        addBooks()
                    }
                })
            }
            .task {
                if library.books.isEmpty, !settings.hasShownTip("firstPage") { firstPage = true }
            }
            .fullScreenCover(isPresented: $lens) { LensView() }
            .fullScreenCover(item: $homePlayer) { target in
                // Read along opens the reader itself; for an audiobook, its paired ebook.
                PlayerView(bookID: target.id, onReadAlong: { path = [.reader(library.pairedText(forAudio: target.id) ?? target.id)] },
                           onDeleted: { homePlayer = nil }).claudeAccessGate()
            }
            .onChange(of: opening, initial: true) { _, id in
                // A widget opens its book's page.
                if let id, library.book(id: id) != nil { path = [.book(id)] }
                opening = nil
            }
            .sheet(isPresented: $findingFree) { FindEditionSheet(bookID: nil) }
            .confirmationDialog("Check shelves and duplicates", isPresented: $askTidy, titleVisibility: .visible) {
                Button("Find duplicate copies") {
                    let found = library.findDuplicates()
                    if found.isEmpty { noDuplicates = true } else { dialogs.importDecisions = ImportDecisionList(items: found, scan: true) }
                }
                Button("Re-sort every book with Claude") {
                    claudeAccess(.use(.sortShelves) { shelfSuggestions.suggest(includeDeclined: true, resort: true) })
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Finding duplicates happens on your iPhone. Re-sorting sends the titles and short openings of up to 200 books to Anthropic (a few cents), and suggests only moves; you accept or decline each shelf.")
            }
            .alert("No duplicates found", isPresented: $noDuplicates) { Button("OK", role: .cancel) {} }
            .sheet(item: $coverQueue) { CoverPickerSheet(bookIDs: $0.bookIDs) }
            .sheet(isPresented: $addingPaper) { AddPaperBookSheet() }
            .sheet(item: $bookList) { BookListSheet(file: $0) }
            .overlay(alignment: .top) {
                if checkingCovers || exportingList {
                    HStack(spacing: 8) { ProgressView(); Text(exportingList ? "Making the list…" : "Checking covers…") }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Theme.surface, in: Capsule())
                        .padding(.top, 8)
                        .accessibilityElement(children: .combine)
                        .onAppear { UIAccessibility.post(notification: .announcement, argument: exportingList ? "Making the list" : "Checking covers") }
                }
            }
            .importNoticeAlert($importNotice)
            .libraryDialogs($dialogs)
        }
        // On the stack, so pushed shelves get it too.
        .environment(\.coverZoom, coverZoom)
    }

    // MARK: Home

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                // Now reading is always first.
                if let book = continueBook {
                    ContinueCard(book: book)
                        .padding(.horizontal, 16)
                }

                if !settings.hasAPIKey {
                    Button {
                        claudeAccess(.use(.setup) {})
                    } label: {
                        keyBanner
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                }

                if let group = shelfSuggestions.pending.first {
                    // Folded into one line until the reader opens it.
                    if showSuggestions {
                        ShelfGroupCard(group: group, remaining: shelfSuggestions.pending.count)
                            .id(group.id)
                            .padding(.horizontal, 16)
                    } else {
                        Button { withAnimation(.snappy) { showSuggestions = true } } label: {
                            Label("\(Plural.count(shelfSuggestions.pending.count, "suggested shelf", "suggested shelves")) · Review",
                                  systemImage: "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .overlay(Capsule().stroke(Theme.ink.opacity(0.3), lineWidth: 1.5))
                        }
                        .padding(.horizontal, 16)
                    }
                } else if shelfSuggestions.isWorking {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Claude is sorting your library…").foregroundStyle(Theme.secondary)
                    }
                    .padding(.horizontal, 16)
                } else if let error = shelfSuggestions.lastError {
                    HStack(alignment: .top) {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { shelfSuggestions.clearError() } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Dismiss")
                    }
                    .padding(.horizontal, 16)
                }

                ConvertingLine()
                    .padding(.horizontal, 16)

                if !library.items(.mostWanted).isEmpty {
                    ShelfRow(title: "Up next", filter: .mostWanted, systemImage: "bookmark", dialogs: $dialogs)
                }

                if !nowReading.isEmpty {
                    NowReadingCarousel(books: nowReading, dialogs: $dialogs)
                }

                if !library.items(.kind(.book)).isEmpty {
                    ShelfRow(title: "Books", filter: .kind(.book), systemImage: LibraryKind.book.systemImage, dialogs: $dialogs)
                }
                if !library.items(.kind(.document)).isEmpty {
                    ShelfRow(title: "Documents", filter: .kind(.document), systemImage: LibraryKind.document.systemImage, dialogs: $dialogs)
                }

                ForEach(library.shelves) { shelf in
                    ShelfRow(title: shelf.name, filter: .shelf(shelf.id), systemImage: "books.vertical", dialogs: $dialogs, shelf: shelf)
                }

                if !library.items(.finished).isEmpty {
                    ShelfRow(title: "Finished", filter: .finished, systemImage: "checkmark.circle", dialogs: $dialogs)
                }

                LibraryToolList(
                    count: library.shelfBooks.count,
                    sorting: shelfSuggestions.isWorking,
                    canReorder: library.shelves.count > 1,
                    sort: { claudeAccess(.use(.sortShelves) { shelfSuggestions.suggest(includeDeclined: true) }) },
                    tidy: { askTidy = true },
                    newShelf: startNewShelf,
                    reorder: { dialogs.reorderingShelves = true }
                )
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 12)
        }
    }

    /// Unfinished books, most recently opened first, then anything else with converted pages.
    private var inProgress: [Book] {
        let opened = library.shelfBooks
            .filter { !library.isFinished($0.id) }
            .compactMap { book in library.lastOpened[book.id].map { (book, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        let rest = library.shelfBooks.filter { $0.convertedCount > 0 && library.lastOpened[$0.id] == nil && !library.isFinished($0.id) }
        return opened + rest
    }

    /// The book in the large Continue card: the one opened last.
    private var continueBook: Book? {
        guard let first = inProgress.first, library.lastOpened[first.id] != nil else { return nil }
        return first
    }

    /// The carousel: the rest of what's in progress, after the Continue card's book.
    private var nowReading: [Book] {
        Array(inProgress.drop { $0.id == continueBook?.id }.prefix(10))
    }

    private func startNewShelf() {
        dialogs.newShelfName = ""
        dialogs.shelfForNewBook = nil
        dialogs.creatingShelf = true
    }

    static func showsToolbarAdd(bookCount: Int) -> Bool { bookCount > 0 }

    enum ImportSummary {
        struct Failure: Equatable {
            let fileName: String
            let reason: String
        }

        /// Nil when everything was added. Otherwise one line per file that failed.
        static func message(failures: [Failure], total: Int) -> String? {
            guard !failures.isEmpty else { return nil }
            if total == 1, let only = failures.first { return only.reason }
            let lines = failures.map { "\($0.fileName): \($0.reason)" }.joined(separator: "\n")
            return "\(failures.count) of \(total) files couldn't be added.\n\(lines)"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            LibraryMark()
                .frame(width: 132, height: 96)
                .accessibilityHidden(true)
            Text("No books yet")
                .font(.system(.title2, design: .serif))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text("Add a scanned PDF, an EPUB or an audiobook. Read it, or listen while you do other things.")
                .font(.body)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add a book") { addBooks() }
                .buttonStyle(.tolstoyPrimary)
                .frame(maxWidth: 280)
                .padding(.top, 4)
            Button("Find a free book") { findingFree = true }
                .buttonStyle(.tolstoySecondary)
                .frame(maxWidth: 280)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var keyBanner: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "key")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            Text("Add your Claude key to convert scanned pages")
                .font(.body)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }
}

/// A small shelf, drawn so the empty library echoes the app icon.
private struct LibraryMark: View {
    var body: some View {
        Canvas { context, size in
            // Midnight and amber: the shelf in navy, the spines from the cover cloths.
            let wood = Theme.ink.opacity(0.85)
            let spineColors: [Color] = [
                Paper.pigment(CoverCloth.oxblood.cloth),
                Theme.accent,
                Paper.pigment(CoverCloth.navy.cloth),
                Paper.pigment(CoverCloth.forest.cloth),
            ]
            let shelfY = [size.height * 0.46, size.height * 0.86]
            let shelfH = size.height * 0.07
            for shelf in shelfY {
                let board = CGRect(x: 0, y: shelf, width: size.width, height: shelfH)
                context.fill(Path(roundedRect: board, cornerRadius: 2), with: .color(wood))
            }
            let gap = size.width * 0.04
            let bookW = (size.width - gap * 5) / 4
            for shelf in shelfY {
                var x = gap
                for (index, color) in spineColors.enumerated() {
                    let height = size.height * (index == 1 ? 0.30 : 0.36)
                    let y = shelf - height
                    let rect = CGRect(x: x, y: y, width: bookW, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
                    x += bookW + gap
                }
            }
        }
    }
}

/// The library's own actions, as rows that read well at any text size: see everything, sort onto shelves
/// with Claude, start a shelf, and put shelves in order.
struct LibraryToolList: View {
    let count: Int
    let sorting: Bool
    let canReorder: Bool
    let sort: () -> Void
    let tidy: () -> Void
    let newShelf: () -> Void
    let reorder: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            NavigationLink(value: LibraryRoute.collection(.all)) {
                row("Everything", detail: "\(count)", systemImage: "square.grid.2x2", chevron: true)
            }
            .accessibilityLabel("Everything, \(Plural.count(count, "title", "titles"))")
            divider
            Button(action: sort) {
                row(sorting ? "Sorting onto shelves…" : "Sort onto shelves", detail: nil, systemImage: "sparkles", chevron: false)
            }
            .disabled(sorting)
            .accessibilityHint("Claude suggests a shelf for each book that isn't on one. You accept or decline each shelf.")
            divider
            Button(action: tidy) {
                row("Check shelves and duplicates", detail: nil, systemImage: "checklist", chevron: false)
            }
            .disabled(sorting)
            .accessibilityHint("Re-sorts every book to catch any on the wrong shelf, and finds duplicate copies.")
            divider
            Button(action: newShelf) {
                row("New shelf", detail: nil, systemImage: "plus", chevron: false)
            }
            if canReorder {
                divider
                Button(action: reorder) {
                    row("Reorder shelves", detail: nil, systemImage: "arrow.up.arrow.down", chevron: false)
                }
            }
        }
        .buttonStyle(.plain)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 52)
    }

    private func row(_ title: String, detail: String?, systemImage: String, chevron: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail).foregroundStyle(Theme.secondary).monospacedDigit()
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// The large card at the top of the home screen: the book you're in, with Resume.
struct ContinueCard: View {
    let book: Book
    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player

    var body: some View {
        let narratorID = library.pairedAudio(forText: book.id)
        let listeningID = narratorID.flatMap { player.isActive(for: $0) ? $0 : nil } ?? book.id
        let active = player.isActive(for: listeningID)
        let playing = active && player.isPlaying
        let position = player.isActive(for: book.id) ? player.position : book.position
        let place = library.section(for: book.id, page: position.page)?.section.title
            ?? "\(library.unitName(for: book.id)) \(position.page + 1)"
        HStack(spacing: 14) {
            NavigationLink(value: LibraryRoute.book(book.id)) {
                HStack(spacing: 14) {
                    BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 74)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Now reading")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                        Text(book.title)
                            .font(.system(.headline, design: .serif))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                        Text(place)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                        ProgressView(value: library.isPaperOnly(book.id) ? (library.printCopy(book.id)?.fraction ?? 0) : Double(position.page + 1),
                                     total: library.isPaperOnly(book.id) ? 1 : Double(max(book.pageCount, 1)))
                            .tint(Theme.accent)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Continue \(book.title), \(place)")
            Button {
                Haptics.tap()
                if active {
                    player.toggle(bookID: listeningID)
                } else if narratorID != nil, let start = library.narratorStart(forText: book.id) {
                    player.playNarrator(bookID: start.audioID, atSeconds: start.seconds)
                } else {
                    player.play(bookID: book.id)
                }
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.ground)
                    .frame(width: 56, height: 56)
                    .background(Theme.ink, in: Circle())
            }
            .disabled(book.convertedCount == 0)
            .accessibilityLabel(playing ? "Pause" : "Resume listening")
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// One line while a book converts: which book and how far along. Taps open the book.
struct ConvertingLine: View {
    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion

    var body: some View {
        if let id = conversion.activeBookID, let book = library.book(id: id) {
            NavigationLink(value: LibraryRoute.book(id)) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Converting \(book.title)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Spacer()
                        Text("\(book.convertedCount) of \(book.pageCount)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Theme.secondary)
                    }
                    ProgressView(value: Double(book.convertedCount), total: Double(max(book.pageCount, 1)))
                        .tint(Theme.accent)
                }
                .padding(12)
                .frame(minHeight: 44)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Converting \(book.title), \(book.convertedCount) of \(book.pageCount) pages")
        }
    }
}

/// An audiobook and an ebook with the same title that aren't linked yet.
private struct LinkPrompt: View {
    let bookID: UUID
    let other: UUID
    let otherIsAudio: Bool
    let title: String
    @Environment(Library.self) private var library
    @State private var asking = false

    private var prompt: String {
        let what: String = otherIsAudio ? "audiobook" : "ebook"
        return "You also have the \(what). Link them as copies?"
    }

    var body: some View {
        Button { asking = true } label: {
            Label(prompt, systemImage: "link.badge.plus")
                .font(.footnote).foregroundStyle(Theme.accent).frame(minHeight: 44).padding(.leading, 48)
        }
        .confirmationDialog("Link these as copies of one book?", isPresented: $asking, titleVisibility: .visible) {
            Button("Link them") { library.link(bookID, other) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(library.book(id: bookID)?.title ?? "")” and “\(title)” will be shown together as one book and follow each other's place.")
        }
    }
}

/// Search across titles and chapter titles.
struct LibrarySearchResults: View {
    let query: String
    @Environment(Library.self) private var library

    struct Hit: Identifiable {
        let id: String
        let bookID: UUID
        let title: String
        let detail: String?
    }

    var body: some View {
        let hits = Self.hits(query: query, library: library)
        List {
            if hits.isEmpty {
                Text("Nothing in your library matches \"\(query)\".")
                    .foregroundStyle(Theme.secondary)
            }
            ForEach(hits) { hit in
                let copies: [LinkedCopy] = hit.id.hasPrefix("t-") ? library.linkedCopies(of: hit.bookID) : []
                NavigationLink(value: LibraryRoute.book(hit.bookID)) {
                    HStack(spacing: 12) {
                        BookCover(title: hit.title, pdfURL: library.pdfURL(for: hit.bookID), width: 36)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hit.title).foregroundStyle(Theme.ink)
                            if let author = library.author(of: hit.bookID) {
                                Text(author).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                            if copies.count > 1 {
                                Label("\(copies.count) linked copies", systemImage: "link")
                                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                            } else if let detail = hit.detail {
                                Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    .frame(minHeight: 44)
                }
                // Each linked copy on its own line, so an audiobook and its ebook never look like duplicates.
                if copies.count > 1 {
                    ForEach(Self.rows(copies, under: hit.id)) { row in
                        let copy = row.copy
                        NavigationLink(value: LibraryRoute.book(copy.bookID)) {
                            HStack(spacing: 10) {
                                Image(systemName: copy.symbol).frame(width: 24).foregroundStyle(Theme.accent)
                                Text(copy.name).foregroundStyle(Theme.ink)
                                Spacer()
                                Text(Self.place(of: copy, library: library)).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                            .frame(minHeight: 44)
                            .padding(.leading, 48)
                        }
                        .accessibilityLabel("\(copy.name) of \(hit.title)")
                    }
                } else if hit.id.hasPrefix("t-"), let other = library.linkCandidate(for: hit.bookID), let otherBook = library.book(id: other) {
                    LinkPrompt(bookID: hit.bookID, other: other, otherIsAudio: library.isAudio(other), title: otherBook.title)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    /// A copy under a search result, with an id unique in the whole list.
    struct CopyRow: Identifiable { let id: String; let copy: LinkedCopy }

    static func rows(_ copies: [LinkedCopy], under hitID: String) -> [CopyRow] {
        copies.map { CopyRow(id: hitID + "-" + $0.id, copy: $0) }
    }

    /// Where the reader is in one copy: a chapter, a share of the book, or a printed page.
    @MainActor
    static func place(of copy: LinkedCopy, library: Library) -> String {
        if case .paper = copy.kind { return library.printCopy(copy.bookID)?.page.map { "p. \($0)" } ?? "" }
        guard let book = library.book(id: copy.bookID), book.pageCount > 0, book.position.page > 0 || book.position.chunk > 0 else { return "" }
        if copy.kind == .audiobook { return "ch. \(book.position.page + 1)" }
        let share: Double = Double(book.position.page) / Double(book.pageCount)
        let percent: Int = Int(share * 100)
        return "\(percent)%"
    }

    @MainActor
    static func hits(query: String, library: Library, limit: Int = 60) -> [Hit] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return [] }
        func matches(_ text: String) -> Bool {
            text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        var result: [Hit] = []
        var listed = Set<UUID>()
        for book in library.shelfBooks where matches(book.title) {
            // One title row per book: an audiobook and its ebook are one result with their copies under it.
            if let other = library.partner(of: book.id), listed.contains(other) { continue }
            listed.insert(book.id)
            result.append(Hit(id: "t-\(book.id)", bookID: book.id, title: book.title,
                              detail: library.isAudio(book.id) ? "Audiobook" : nil))
        }
        for book in library.shelfBooks where library.hasChapters(book.id) {
            for section in library.sections(for: book.id) where matches(section.title) {
                result.append(Hit(id: "c-\(book.id)-\(section.pages.lowerBound)", bookID: book.id,
                                  title: book.title, detail: section.title))
                if result.count >= limit { return result }
            }
        }
        return Array(result.prefix(limit))
    }
}
