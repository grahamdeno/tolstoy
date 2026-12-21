import SwiftUI
import UniformTypeIdentifiers

/// The library home, laid out like Hope's Studio: a short list of places (All, Books, Documents, then your shelves),
/// each opening a grid of covers.
struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.claudeAccess) private var claudeAccess

    /// Joins a folder of split audiobook pieces and adds the books. The folder is only read.
    private func addFromBackup(urls: [URL]) {
        guard !urls.isEmpty else { return }
        PlacementAsk.shared.begin(library)
        SplitImporter.shared.run(urls, library: library)
        addingFromBackup = true
    }

    private func addBooks() {
        filePicker.pick(ImportRunner.contentTypes, multiple: true) { result in
            Task { @MainActor in await importPicked(result) }
        }
    }

    private func importPicked(_ result: Result<[URL], Error>) async {
        let outcome = await ImportRunner.run(result, library: library, conversion: conversion, settings: settings)
        shelfSuggestions.suggest(for: outcome.added.map(\.id))
        // Where the new books go, asked once for the batch, and skipped while the reading order is still short.
        PlacementAsk.shared.ask(outcome.added.map(\.id), library: library, settings: settings)
        if !outcome.splitFolders.isEmpty {
            PlacementAsk.shared.begin(library)
            SplitImporter.shared.run(outcome.splitFolders, library: library)
            addingFromBackup = true
        }
        // One item opens straight away; several stay on the library so you can see them all.
        if outcome.added.count == 1, outcome.decisions.isEmpty, outcome.splitFolders.isEmpty, let only = outcome.added.first {
            path.append(.book(only.id))
        }
        importNotice = outcome.notice
        askToConvert(outcome)
    }

    private func askToConvert(_ outcome: ImportRunner.Outcome) {
        let ids = ImportRunner.needsConverting(outcome, library: library)
        if outcome.decisions.isEmpty, outcome.notice == nil { explainScannedBooks(ids) }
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

    /// Once, the first time a scanned PDF is actually added. First launch never mentions scanning.
    private func explainScannedBooks(_ ids: [UUID]) {
        guard !settings.hasShownTip("scannedPages") else { return }
        let scanned = ids.contains { id in
            guard let book = library.book(id: id) else { return false }
            return ScannedBooks.needsClaude(isAudio: library.isAudio(id), isEPUB: library.isEPUB(id),
                                             isPaperOnly: library.isPaperOnly(id), fullyConverted: book.isFullyConverted,
                                             hardPages: false)
        }
        guard scanned else { return }
        settings.markTipShown("scannedPages")
        showingScannedNote = true
    }

    private var showsKeyBanner: Bool {
        guard !settings.hasAPIKey else { return false }
        return library.books.contains { book in
            ScannedBooks.needsClaude(isAudio: library.isAudio(book.id), isEPUB: library.isEPUB(book.id),
                                      isPaperOnly: library.isPaperOnly(book.id), fullyConverted: book.isFullyConverted,
                                      hardPages: !library.onPhone(for: book.id).unsure.isEmpty)
        }
    }
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player
    @Environment(OnDeviceQueue.self) private var onDevice
    @Environment(ShelfSuggestionQueue.self) private var shelfSuggestions

    @Environment(FilePicker.self) private var filePicker
    @State private var importNotice: ImportNotice?
    /// Adding from backup folders (0.58.0): shows progress and the summary.
    @State private var addingFromBackup = false
    @State private var query = ""
    @Namespace private var coverZoom
    /// The full player opened from the home screen's mini player.
    @State private var homePlayer: BookPageView.PlayerTarget?
    @State private var showSuggestions = false
    @State private var findingFree = false
    /// 0.73.0: Select (tick books, delete together) and Loose parts.
    @State private var selectingBooks = false
    @State private var showingParts = false
    @State private var askTidy = false
    @State private var addingPaper = false
    /// 0.67.0: the + opens Add a book; its choice runs after the sheet closes.
    @State private var addingBook = false
    @State private var addChoice: AddBookSheet.Choice?
    @State private var addingFromFolder = false
    @State private var goTalkLibrary = false
    @State private var goEditions = false
    @State private var goMissing = false
    @State private var bookList: BookListFile?
    @State private var scanningBooks = false
    @State private var tidying = false
    @State private var noDuplicates = false
    /// The books to find covers for, taken when the menu item is tapped. Opening the sheet from this value
    /// (not a separate flag) means the sheet always gets the list just made, never an older empty one.
    @State private var coverQueue: CoverQueue?
    @State private var checkingCovers = false
    struct CoverQueue: Identifiable { let id = UUID(); let bookIDs: [UUID] }
    /// A book to open, from a widget link handled by the tabs.
    @Binding var opening: UUID?
    /// A book to open in the reader (Read along from the player on another tab, 0.53.0).
    @Binding var readerOpening: UUID?
    /// 0.67.0: Add a book asked for from Home's +.
    @Binding var addRequest: Bool
    /// A file shared or opened in Tolstoy from Files, Mail or another app.
    @Binding var incomingFile: URL?
    @State private var showingScannedNote = false
    @State private var showingJobs = false
    @State private var dialogs = LibraryDialogState()
    @State private var path: [LibraryRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.books.isEmpty {
                    emptyState
                } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    LibrarySearchResults(query: query)
                } else {
                    home
                }
            }
            .background(Theme.ground.ignoresSafeArea())
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Titles and chapters")
            // 0.55.0: a large title like Home, Discover and You; it shrinks into the bar on scroll.
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .book(let id): BookPageView(bookID: id).navigationTransition(.zoom(sourceID: id, in: coverZoom))
                case .collection(.mostWanted): WantListView()
                case .collection(let filter): CollectionView(filter: filter, addBook: {
                    path = []
                    addingBook = true
                })
                case .reader(let id): BookView(bookID: id, onDeleted: { path = [] })
                }
            }
            .safeAreaInset(edge: .bottom) {
                // The book that's loaded stays one tap away on the home screen (not while searching).
                // On every tab, so the full player is one tap away.
                if path.isEmpty, query.isEmpty, let id = player.bookID, let book = library.book(id: id) {
                    MiniPlayer(book: book, openPlayer: { homePlayer = .init(id: id) }, talk: {}, canTalk: false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: player.bookID)
            // 0.68.0 (audit D-17): First Page shows at launch from the tabs, not when Library is first opened.
            .fullScreenCover(item: $homePlayer) { target in
                // Read along opens the reader itself; for an audiobook, its paired ebook.
                PlayerView(bookID: target.id, onReadAlong: { path = [.reader(library.pairedText(forAudio: target.id) ?? target.id)] },
                           onDeleted: { homePlayer = nil }).claudeAccessGate()
            }
            .onChange(of: readerOpening, initial: true) { _, id in
                if let id, library.book(id: id) != nil { path = [.book(id), .reader(id)] }
                readerOpening = nil
            }
            .onChange(of: addRequest, initial: true) { _, asked in
                guard asked else { return }
                addRequest = false
                path = []
                // An empty library has no + in the bar; Add a book opens either way.
                addingBook = true
            }
            .onChange(of: opening, initial: true) { _, id in
                // A widget opens its book's page.
                if let id, library.book(id: id) != nil { path = [.book(id)] }
                opening = nil
            }
            .onChange(of: incomingFile, initial: true) { _, url in
                guard let url else { return }
                incomingFile = nil
                path = []
                Task {
                    await importPicked(.success([url]))
                    // 0.69.7: a file opened from another app arrives as Tolstoy's own copy in Documents/Inbox. Once
                    // it's in the library (copied into Books), that copy is removed so it doesn't take space twice.
                    // Only files in Tolstoy's own Inbox are ever removed.
                    InboxCleanup.remove(url)
                }
            }
            .sheet(isPresented: $findingFree) { FindEditionSheet(bookID: nil) }
            .sheet(isPresented: $selectingBooks) { SelectBooksSheet() }
            .sheet(isPresented: $showingParts) { LoosePartsSheet() }
            .confirmationDialog("Re-sort every book?", isPresented: $askTidy, titleVisibility: .visible) {
                Button("Re-sort") {
                    claudeAccess(.use(.sortShelves) { shelfSuggestions.suggest(includeDeclined: true, resort: true) })
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Sends the titles and short openings of up to 200 books to Claude (a few cents), and suggests only moves. You accept or decline each shelf.")
            }
            .alert("No duplicates found", isPresented: $noDuplicates) { Button("OK", role: .cancel) {} }
            .sheet(item: $coverQueue) { CoverPickerSheet(bookIDs: $0.bookIDs) }
            .sheet(isPresented: $addingPaper, onDismiss: placeNew) { AddPaperBookSheet() }
            .fullScreenCover(isPresented: $scanningBooks, onDismiss: placeNew) { BatchScanView() }
            .sheet(isPresented: $addingBook, onDismiss: runAddChoice) { AddBookSheet(choice: $addChoice) }
            .sheet(isPresented: $showingScannedNote) { ScannedPagesNote() }
            .sheet(isPresented: $showingJobs) {
                NavigationStack {
                    ScrollView { JobsPanel().padding(16) }
                        .background(Theme.ground)
                        .navigationTitle("In progress")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingJobs = false } } }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $addingFromFolder, onDismiss: placeNew) {
                AddFromFolderSheet(pickOtherOnce: {
                    addingFromFolder = false
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        pickOtherFolderOnce()
                    }
                })
            }
            .sheet(item: $bookList) { BookListSheet(file: $0) }
            .navigationDestination(isPresented: $goTalkLibrary) { LibraryChatView().claudeAccessGate() }
            .navigationDestination(isPresented: $goEditions) { EditionsView().claudeAccessGate() }
            .navigationDestination(isPresented: $goMissing) { MissingAudiobooksView().claudeAccessGate() }
            .toolbar {
                if Self.showsToolbarAdd(bookCount: library.shelfBooks.count) {
                    ToolbarItem(placement: .topBarTrailing) { organizeMenu }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { addingBook = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("Add a book")
                    }
                }
            }
            .sheet(isPresented: $tidying) { TidyTitlesSheet() }
            .sheet(isPresented: $addingFromBackup, onDismiss: placeNew) { SplitImportView() }
            .overlay(alignment: .top) {
                if checkingCovers {
                    HStack(spacing: 8) { ProgressView(); Text("Checking covers…") }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Theme.surface, in: Capsule())
                        .padding(.top, 8)
                        .accessibilityElement(children: .combine)
                        .onAppear { UIAccessibility.post(notification: .announcement, argument: "Checking covers") }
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
            // 0.56.1: lazy, so only the shelves on screen are worked out when the tab opens.
            LazyVStack(alignment: .leading, spacing: 26) {
                if JobsPanel.hasJobs(conversion: conversion, onDevice: onDevice) {
                    let count = JobsPanel.activeCount(conversion: conversion, onDevice: onDevice)
                    Button { showingJobs = true } label: {
                        Label(count > 0 ? "In progress · \(count)" : "In progress", systemImage: "arrow.down.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .overlay(Capsule().stroke(Theme.ink.opacity(0.3), lineWidth: 1.5))
                    }
                    .padding(.horizontal, 16)
                }
                // The key is only offered when a scanned book in the library still needs it.
                if showsKeyBanner {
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

                // 0.61.3: everything in progress, any format, above the reading order.
                if !library.items(.readingNow).isEmpty {
                    ShelfRow(title: "Now reading", filter: .readingNow, systemImage: "book", dialogs: $dialogs)
                }
                if !library.items(.mostWanted).isEmpty {
                    ShelfRow(title: "Reading order", filter: .mostWanted, systemImage: "list.number", dialogs: $dialogs)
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

            }
            .padding(.vertical, 12)
        }
    }

    /// Unfinished books, most recently opened first, then anything else with converted pages.
    private var inProgress: [Book] {
        let opened = library.shelfBooks
            .filter { !library.isFinished($0.id) && !library.notNow.contains($0.id) }
            .compactMap { book in library.lastOpened[book.id].map { (book, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        let rest = library.shelfBooks.filter { $0.convertedCount > 0 && library.lastOpened[$0.id] == nil && !library.isFinished($0.id) && !library.notNow.contains($0.id) }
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

    private var organizeMenu: some View {
        Menu {
            Button("All books", systemImage: "books.vertical") { path.append(.collection(.all)) }
            Button("Select books", systemImage: "checkmark.circle") { selectingBooks = true }
            Button("Loose parts", systemImage: "square.stack.3d.up.slash") { showingParts = true }
            Button("New shelf", systemImage: "folder.badge.plus") { startNewShelf() }
            if library.shelves.count > 1 {
                Button("Reorder shelves", systemImage: "arrow.up.arrow.down") { dialogs.reorderingShelves = true }
            }
            Divider()
            Button(shelfSuggestions.isWorking ? "Sorting…" : "Sort onto shelves", systemImage: "sparkles") {
                claudeAccess(.use(.sortShelves) { shelfSuggestions.suggest(includeDeclined: true) })
            }
            .disabled(shelfSuggestions.isWorking)
            Button("Find duplicates", systemImage: "square.on.square") {
                let found = library.findDuplicates()
                if found.isEmpty { noDuplicates = true } else { dialogs.importDecisions = ImportDecisionList(items: found, scan: true) }
            }
            Button("Re-sort every book", systemImage: "arrow.triangle.2.circlepath") { askTidy = true }
            Button(checkingCovers ? "Checking covers…" : "Find missing covers", systemImage: "photo.on.rectangle") {
                checkingCovers = true
                Task {
                    coverQueue = CoverQueue(bookIDs: await library.findBooksLackingCovers())
                    checkingCovers = false
                }
            }
            .disabled(checkingCovers)
            Button("Tidy titles", systemImage: "character.cursor.ibeam") { tidying = true }
            Button("Check editions", systemImage: "checkmark.seal") { goEditions = true }
            Button("Audiobooks to link", systemImage: "headphones") { goMissing = true }
            Button("Talk about your library", systemImage: "bubble.left.and.text.bubble.right") { goTalkLibrary = true }
            Button("Export book list", systemImage: "list.bullet.rectangle") {
                Task { bookList = BookListFile(text: await library.bookListText()) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Organize")
    }

    /// Runs the Add a book choice once its sheet has closed.
    private func runAddChoice() {
        guard let choice = addChoice else { return }
        addChoice = nil
        switch choice {
        case .files: addBooks()
        case .free: findingFree = true
        case .paper:
            PlacementAsk.shared.begin(library)
            Task { if await BatchScanView.canOpen() { scanningBooks = true } else { addingPaper = true } }
        case .folder:
            // 0.69.7: with a folder already chosen, go straight to its list; picking another is a choice in that list.
            if AudioStorage.shared.hasFolder {
                PlacementAsk.shared.begin(library)
                addingFromFolder = true
                return
            }
            filePicker.pickOne([.folder]) { result in
                guard case .success(let url) = result else { return }
                Task { @MainActor in
                    let scoped = url.startAccessingSecurityScopedResource()
                    let pieces = await Task.detached { SplitImport.hasSplitPieces(in: [url]) }.value
                    if scoped { url.stopAccessingSecurityScopedResource() }
                    if pieces {
                        addFromBackup(urls: [url])
                        return
                    }
                    if let problem = AudioStorage.shared.chooseFolder(url), !AudioStorage.shared.hasFolder {
                        importNotice = ImportNotice(title: "Couldn't use that folder", message: problem)
                        return
                    }
                    PlacementAsk.shared.begin(library)
                    addingFromFolder = true
                }
            }
        }
    }

    /// Pick another folder once (0.69.7): adds its books without changing the reader's folder. Audiobooks (whole or in
    /// pieces) go through the backup-folder add; PDFs and EPUBs are copied in like files from Files. The folder is only read.
    private func pickOtherFolderOnce() {
        filePicker.pickOne([.folder]) { result in
            guard case .success(let url) = result else { return }
            Task { @MainActor in
                let scoped = url.startAccessingSecurityScopedResource()
                let (hasAudio, documents) = await Task.detached { () -> (Bool, [URL]) in
                    let found = SplitImport.find(in: [url])
                    var docs: [URL] = []
                    let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                                options: [.skipsHiddenFiles])
                    while let item = walker?.nextObject() as? URL {
                        if ["pdf", "epub"].contains(item.pathExtension.lowercased()) { docs.append(item) }
                    }
                    return (!found.books.isEmpty || !found.problems.isEmpty, docs)
                }.value
                if !documents.isEmpty { await importPicked(.success(documents)) }
                if scoped { url.stopAccessingSecurityScopedResource() }
                if hasAudio {
                    addFromBackup(urls: [url])
                } else if documents.isEmpty {
                    importNotice = ImportNotice(title: "Nothing to add there",
                                                message: "That folder has no PDFs, EPUBs or audiobooks.")
                }
            }
        }
    }

    /// After an add whose new books aren't known by id: asks where they go.
    private func placeNew() { PlacementAsk.shared.finish(library, settings: settings) }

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
            Text("Listen to audiobooks you own, and read books you have as files.")
                .font(.body)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add a book") { addingBook = true }
                .buttonStyle(.tolstoyPrimary)
                .frame(maxWidth: 280)
                .padding(.top, 4)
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
            Text("Add your Claude key to finish scanned pages this iPhone couldn't read")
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
struct LibraryMark: View {
    var body: some View {
        Canvas { context, size in
            // Leather and gilt (0.70.0): the shelf in ink, the spines from the cover cloths, one gilt.
            let wood = Theme.ink.opacity(0.85)
            let spineColors: [Color] = [
                Paper.pigment(CoverCloth.oxblood.cloth),
                Theme.gold,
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
                            .foregroundStyle(Theme.secondary)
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
                            .tint(Theme.gold)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Continue \(book.title), \(place)")
            .accessibilityAction(named: "Not now") { library.setNotNow(book.id) }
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
        .contextMenu {
            Button("Not now", systemImage: "moon.zzz") { withAnimation(.snappy) { library.setNotNow(book.id) } }
        }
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
                        .tint(Theme.gold)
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
        // One tap (0.54.0): linking is undone from the book's menu (Unlink), so no confirmation.
        Button {
            withAnimation { _ = library.link(bookID, other) }
            Haptics.success()
            UIAccessibility.post(notification: .announcement, argument: "Linked")
        } label: {
            Label(prompt, systemImage: "link.badge.plus")
                .font(.footnote).foregroundStyle(Theme.accent).frame(minHeight: 44).padding(.leading, 48)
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
                // 0.62.0: one row per title, each copy as a small label; the page shows them all.
                NavigationLink(value: LibraryRoute.book(hit.bookID)) {
                    HStack(spacing: 12) {
                        BookCover(title: hit.title, pdfURL: library.pdfURL(for: hit.bookID), width: 40)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hit.title).font(.system(.body, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink)
                            let line = Self.statusLine(hit, library: library)
                            if !line.isEmpty {
                                Text(line).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                            if copies.count > 1 {
                                HStack(spacing: 6) {
                                    ForEach(copies) { copy in
                                        Text(copy.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Theme.accent)
                                            .padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(Theme.accent.opacity(0.12), in: Capsule())
                                    }
                                }
                                .accessibilityHidden(true)
                            } else if let detail = hit.detail {
                                Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel(copies.count > 1
                    ? "\(hit.title), \(Self.statusLine(hit, library: library)), \(copies.map(\.name).joined(separator: ", "))"
                    : hit.title)
                if copies.count <= 1, hit.id.hasPrefix("t-"), let other = library.linkCandidate(for: hit.bookID), let otherBook = library.book(id: other) {
                    LinkPrompt(bookID: hit.bookID, other: other, otherIsAudio: library.isAudio(other), title: otherBook.title)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    /// Author and where the reader is across the title's copies ("Anthony Burgess · Reading, 79%").
    @MainActor
    static func statusLine(_ hit: Hit, library: Library) -> String {
        var parts: [String] = []
        if let author = library.author(of: hit.bookID), !author.isEmpty { parts.append(author) }
        if hit.id.hasPrefix("t-") {
            let summary = library.titleSummary(for: hit.bookID, speed: 1, withTime: false)
            switch summary.stage {
            case .finished: parts.append("Finished")
            case .reading: parts.append("Reading, \(Int((summary.fraction * 100).rounded()))%")
            case .notStarted: break
            }
        }
        return parts.joined(separator: " · ")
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

/// Tolstoy's own copies of files opened from other apps (0.69.7).
enum InboxCleanup {
    /// Removes the file only when it sits in this app's Documents/Inbox.
    static func remove(_ url: URL) {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true).standardizedFileURL.resolvingSymlinksInPath().path
        let file = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard isInside(file, inbox) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func isInside(_ file: String, _ inbox: String) -> Bool {
        file.hasPrefix(inbox.hasSuffix("/") ? inbox : inbox + "/")
    }
}
