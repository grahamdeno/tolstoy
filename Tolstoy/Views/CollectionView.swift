import SwiftUI
import UniformTypeIdentifiers

/// A grid of covers for one part of the library: All, Books, Documents, or a shelf.
/// Laid out like Hope's Studio: a tight adaptive grid of rounded tiles with small badges, and one + menu.
struct CollectionView: View {
    let filter: LibraryFilter

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.claudeAccess) private var claudeAccess

    /// One question for the new scanned items, with pages and price. Asked only when a key is already saved;
    /// otherwise each item's page offers to set one up. Skipped when there's an import problem to read first.
    private func askToConvert(_ outcome: ImportRunner.Outcome) {
        let ids = ImportRunner.needsConverting(outcome, library: library)
        if !outcome.decisions.isEmpty {
            dialogs.importDecisions = ImportDecisionList(items: outcome.decisions)
            return
        }
        guard !ids.isEmpty, outcome.notice == nil else { return }
        // Same as the Library's Add files (0.54.0): scans are read on the iPhone first when that's the setting.
        if settings.readOnPhoneFirst {
            for id in ids where !library.isEPUB(id) && library.pairedAudio(forText: id) == nil { onDevice.read(bookID: id) }
            return
        }
        guard settings.hasAPIKey else { return }
        claudeAccess(.convert(ids, now: false))
    }
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player
    @Environment(ShelfSuggestionQueue.self) private var shelfSuggestions
    @Environment(OnDeviceQueue.self) private var onDevice
    @Environment(\.dismiss) private var dismiss

    @State private var dialogs = LibraryDialogState()
    @Environment(FilePicker.self) private var filePicker
    @State private var importNotice: ImportNotice?
    @State private var addingToShelf = false
    @State private var openedBookID: UUID?

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 14, alignment: .top)]

    private var items: [Book] { library.items(filter) }

    private var shelfID: UUID? {
        if case .shelf(let id) = filter { return id }
        return nil
    }

    private func addBooks() {
        filePicker.pick(ImportRunner.contentTypes, multiple: true) { result in
            Task { @MainActor in
                let outcome = await ImportRunner.run(result, library: library, conversion: conversion, settings: settings)
                for book in outcome.added {
                    switch filter {
                    case .shelf(let id): library.move(bookID: book.id, toShelf: id)
                    case .kind(let kind): library.setKind(kind, for: book.id)
                    case .all, .mostWanted, .finished, .readingNow: break
                    }
                }
                if outcome.added.count == 1, outcome.decisions.isEmpty, let only = outcome.added.first { openedBookID = only.id }
                shelfSuggestions.suggest(for: outcome.added.map(\.id))
                importNotice = outcome.notice
                askToConvert(outcome)
            }
        }
    }

    var body: some View {
        ScrollView {
            if items.isEmpty {
                emptyState
            } else {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(items) { book in
                        WantableCover(book: book) { dialogs.rankingBook = $0 }
                            .coverActions(book, dialogs: $dialogs)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 12)
            }
        }
        .background(Theme.ground.ignoresSafeArea())
        .navigationTitle(library.title(for: filter))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if filter != .mostWanted && filter != .readingNow {
                    Menu {
                        Picker("Sort", selection: Binding(get: { library.sort }, set: { library.sort = $0 })) {
                            ForEach(LibrarySort.allCases) { Text($0.label).tag($0) }
                        }
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sort, \(library.sort.label)")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Add files", systemImage: "doc.badge.plus") { addBooks() }
                    if shelfID != nil {
                        Button("Add books to this shelf", systemImage: "books.vertical") { addingToShelf = true }
                        Divider()
                        Button("Rename shelf", systemImage: "pencil") {
                            if let id = shelfID {
                                dialogs.renameShelfName = library.title(for: filter)
                                dialogs.renamingShelfID = id
                            }
                        }
                        Button("Delete shelf", systemImage: "trash", role: .destructive) {
                            dialogs.pendingShelfDelete = library.shelves.first { $0.id == shelfID }
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add")
            }
        }
        .sheet(isPresented: $addingToShelf) {
            if let shelfID { AddToShelfSheet(shelfID: shelfID) }
        }
        .navigationDestination(item: $openedBookID) { id in
            BookPageView(bookID: id)
        }
        .importNoticeAlert($importNotice)
        .libraryDialogs($dialogs, onShelfDeleted: { dismiss() })
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: shelfID != nil ? "books.vertical" : "book.closed")
                .font(.system(size: 40))
                .foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
            Text(emptyMessage)
                .font(.body)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if shelfID != nil, !library.books.isEmpty {
                Button("Add books to this shelf") { addingToShelf = true }
                    .buttonStyle(.tolstoyPrimary)
                    .frame(maxWidth: 280)
            } else {
                Button("Add books") { addBooks() }
                    .buttonStyle(.tolstoyPrimary)
                    .frame(maxWidth: 280)
            }
        }
        .padding(32)
        .padding(.top, 60)
        .frame(maxWidth: .infinity)
    }

    private var emptyMessage: String {
        switch filter {
        case .all: return "Nothing here yet. Add a PDF, EPUB or audiobook with the Add button."
        case .mostWanted: return "Books you haven't finished appear here, in the order you choose."
        case .kind(let kind): return "No \(kind.pluralTitle.lowercased()) yet. Anything you add here is filed as a \(kind.title.lowercased())."
        case .shelf: return "Nothing on this shelf yet."
        case .finished: return "Nothing finished yet. Books you finish, or mark finished from their menu, show here."
        case .readingNow: return "Books you open, play or start reading in print show here until you finish them or choose Not now."
        }
    }
}

/// One cover in the grid: the first page, title underneath, small badges for progress and playing.
struct CoverTile: View {
    static func copiesLabel(_ copies: [LinkedCopy]) -> String {
        let names: String = copies.map(\.name).joined(separator: ", ")
        return "\(copies.count) linked copies: \(names)"
    }

    let book: Book
    let pdfURL: URL
    let converting: Bool
    let waiting: Bool
    let playing: Bool

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings

    private var showsMood: Bool {
        settings.moodColours && (library.mood(for: book.id)?.coverLine.count ?? 0) > 3
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BookCover(title: book.title, pdfURL: pdfURL, width: 104)
                .overlay(alignment: .bottom) {
                    // Atmosphere: a thin mood line of the whole book, in place of a plain progress bar.
                    if showsMood, let outline = library.mood(for: book.id)?.coverLine {
                        MoodRibbon(scores: outline, played: book.pageCount > 0 ? Double(book.position.page) / Double(book.pageCount) : 0)
                            .frame(height: 14)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 6)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if !book.isFullyConverted {
                        Text("\(book.convertedCount)/\(book.pageCount)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.62), in: Capsule())
                            .padding(5)
                    }
                }
                // Copy marks at top right, time left at bottom left.
                .coverMarks(book, chipLift: showsMood ? 20 : 0)
                .overlay(alignment: .bottomTrailing) {
                    if playing || converting || waiting {
                        Image(systemName: playing ? "speaker.wave.2.fill" : (converting ? "arrow.triangle.2.circlepath" : "clock"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(6)
                            .background(Theme.accent, in: Circle())
                            .padding(5)
                    }
                }
            Text(book.title)
                .font(.system(.footnote, design: .serif).weight(.medium))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(width: 104, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityText: String {
        var parts = [book.title, book.statusLine]
        if converting { parts.append("converting now") }
        if waiting { parts.append("in line to convert") }
        if playing { parts.append("playing") }
        return parts.joined(separator: ", ")
    }
}

/// Pick books to put on a shelf. Books already on another shelf move here.
struct AddToShelfSheet: View {
    let shelfID: UUID

    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<UUID> = []

    var body: some View {
        NavigationStack {
            List(library.shelfBooks.filter { library.shelf(containing: $0.id)?.id != shelfID }) { book in
                Button {
                    if chosen.contains(book.id) { chosen.remove(book.id) } else { chosen.insert(book.id) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: chosen.contains(book.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(chosen.contains(book.id) ? Theme.accent : Theme.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(book.title).foregroundStyle(Theme.ink)
                            if let other = library.shelf(containing: book.id) {
                                Text("Now on \(other.name)").font(.caption).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityAddTraits(chosen.contains(book.id) ? .isSelected : [])
            }
            .navigationTitle("Add to \(library.shelves.first { $0.id == shelfID }?.name ?? "shelf")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") {
                        for id in library.books.map(\.id) where chosen.contains(id) {
                            library.move(bookID: id, toShelf: shelfID)
                        }
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        }
    }
}

/// "Move to shelf" submenu for a book.
struct ShelfMenu: View {
    let book: Book
    @Binding var dialogs: LibraryDialogState
    @Environment(Library.self) private var library

    var body: some View {
        let current = library.shelf(containing: book.id)?.id
        Menu {
            ForEach(library.shelves) { shelf in
                Button {
                    library.move(bookID: book.id, toShelf: shelf.id)
                } label: {
                    if shelf.id == current {
                        Label(shelf.name, systemImage: "checkmark")
                    } else {
                        Text(shelf.name)
                    }
                }
            }
            if current != nil {
                Button("Take off shelf") { library.move(bookID: book.id, toShelf: nil) }
            }
            Button("New shelf…", systemImage: "plus") {
                dialogs.newShelfName = ""
                dialogs.shelfForNewBook = book
                dialogs.creatingShelf = true
            }
        } label: {
            Label("Move to shelf", systemImage: "books.vertical")
        }
    }
}

// MARK: Long press on any cover

/// The same long-press menu wherever a cover appears: want to read, move to a shelf (or a new one),
/// mark as book or document, and delete. Each is also a VoiceOver action.
private struct CoverActions: ViewModifier {
    let book: Book
    @Binding var dialogs: LibraryDialogState
    @Environment(Library.self) private var library
    @State private var editing = false

    private var otherKind: LibraryKind { library.kind(of: book) == .book ? .document : .book }

    func body(content: Content) -> some View {
        content
            .contextMenu {
                WantMenu(bookID: book.id) { dialogs.rankingBook = book }
                ShelfMenu(book: book, dialogs: $dialogs)
                Button("Edit details", systemImage: "pencil") { editing = true }
                Button(library.isFinished(book.id) ? "Mark as not finished" : "Mark as finished", systemImage: "checkmark.circle") {
                    library.setFinished(book.id, !library.isFinished(book.id))
                }
                Button("Mark as \(otherKind.title.lowercased())", systemImage: otherKind.systemImage) {
                    library.setKind(otherKind, for: book.id)
                }
                if library.isReadingNow(book.id) {
                    Button("Not now", systemImage: "moon.zzz") { withAnimation(.snappy) { library.setNotNow(book.id) } }
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { dialogs.pendingDelete = book }
            }
            .sheet(isPresented: $editing) { EditDetailsSheet(bookID: book.id) }
            .accessibilityAction(named: "Edit details") { editing = true }
            .accessibilityAction(named: "Move to shelf") { dialogs.movingBook = book }
            .accessibilityAction(named: "Move to a new shelf") {
                dialogs.newShelfName = ""
                dialogs.shelfForNewBook = book
                dialogs.creatingShelf = true
            }
            .accessibilityAction(named: "Mark as \(otherKind.title.lowercased())") {
                library.setKind(otherKind, for: book.id)
            }
            .accessibilityAction(named: "Delete") { dialogs.pendingDelete = book }
            .accessibilityActions {
                if library.isReadingNow(book.id) {
                    Button("Not now") { library.setNotNow(book.id) }
                }
            }
    }
}

extension View {
    func coverActions(_ book: Book, dialogs: Binding<LibraryDialogState>) -> some View {
        modifier(CoverActions(book: book, dialogs: dialogs))
    }
}

// MARK: Shared dialogs

struct LibraryDialogState {
    var pendingDelete: Book?
    var movingBook: Book?
    var creatingShelf = false
    var newShelfName = ""
    var shelfForNewBook: Book?
    var renamingShelfID: UUID?
    var renameShelfName = ""
    var pendingShelfDelete: Shelf?
    var rankingBook: Book?
    var reorderingShelves = false
    var importDecisions: ImportDecisionList?
}

private struct LibraryDialogs: ViewModifier {
    @Binding var state: LibraryDialogState
    var onShelfDeleted: () -> Void

    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player

    func body(content: Content) -> some View {
        content
            .sheet(item: $state.rankingBook) { WantRankView(bookID: $0.id) }
            .sheet(isPresented: $state.reorderingShelves) { ShelfOrderView() }
            .sheet(item: $state.importDecisions) { ImportDecisionsView(list: $0) }
            .alert(
                "Delete this title?",
                isPresented: Binding(get: { state.pendingDelete != nil }, set: { if !$0 { state.pendingDelete = nil } }),
                presenting: state.pendingDelete
            ) { book in
                Button("Delete", role: .destructive) {
                    conversion.remove(bookID: book.id)
                    if player.isActive(for: book.id) { player.stop() }
                    library.delete(bookID: book.id)
                }
                Button("Cancel", role: .cancel) {}
            } message: { book in
                // Same words as the book's own Delete (0.54.0), naming the linked copies that stay.
                Text("“\(book.title)” will be deleted from this iPhone, including its file, converted text, notes and conversations."
                     + (library.otherCopiesLine(deleting: book.id).map { " " + $0 } ?? ""))
            }
            .alert("New shelf", isPresented: $state.creatingShelf) {
                TextField("Shelf name", text: $state.newShelfName)
                Button("Create") {
                    if let id = library.addShelf(named: state.newShelfName), let book = state.shelfForNewBook {
                        library.move(bookID: book.id, toShelf: id)
                    }
                    state.shelfForNewBook = nil
                }
                Button("Cancel", role: .cancel) { state.shelfForNewBook = nil }
            } message: {
                Text(state.shelfForNewBook.map { "“\($0.title)” will go on the new shelf." }
                     ?? "Name it after what it holds, like Russian novels or Family papers.")
            }
            .alert(
                "Rename shelf",
                isPresented: Binding(get: { state.renamingShelfID != nil }, set: { if !$0 { state.renamingShelfID = nil } })
            ) {
                TextField("Shelf name", text: $state.renameShelfName)
                Button("Save") {
                    if let id = state.renamingShelfID { library.renameShelf(id, to: state.renameShelfName) }
                    state.renamingShelfID = nil
                }
                Button("Cancel", role: .cancel) { state.renamingShelfID = nil }
            }
            .alert(
                "Delete this shelf?",
                isPresented: Binding(get: { state.pendingShelfDelete != nil }, set: { if !$0 { state.pendingShelfDelete = nil } }),
                presenting: state.pendingShelfDelete
            ) { shelf in
                Button("Delete shelf", role: .destructive) {
                    library.deleteShelf(shelf.id)
                    onShelfDeleted()
                }
                Button("Cancel", role: .cancel) {}
            } message: { shelf in
                Text("Everything on “\(shelf.name)” stays in your library, on no shelf.")
            }
            .confirmationDialog(
                "Move to shelf",
                isPresented: Binding(get: { state.movingBook != nil }, set: { if !$0 { state.movingBook = nil } }),
                titleVisibility: .visible,
                presenting: state.movingBook
            ) { book in
                ForEach(library.shelves) { shelf in
                    Button(shelf.name) { library.move(bookID: book.id, toShelf: shelf.id) }
                }
                if library.shelf(containing: book.id) != nil {
                    Button("Take off shelf") { library.move(bookID: book.id, toShelf: nil) }
                }
                Button("New shelf…") {
                    state.newShelfName = ""
                    state.shelfForNewBook = book
                    state.creatingShelf = true
                }
                Button("Cancel", role: .cancel) {}
            } message: { book in
                Text("“\(book.title)”")
            }
    }
}

extension View {
    func libraryDialogs(_ state: Binding<LibraryDialogState>, onShelfDeleted: @escaping () -> Void = {}) -> some View {
        modifier(LibraryDialogs(state: state, onShelfDeleted: onShelfDeleted))
    }

    func importNoticeAlert(_ notice: Binding<ImportNotice?>) -> some View {
        alert(
            notice.wrappedValue?.title ?? "",
            isPresented: Binding(get: { notice.wrappedValue != nil }, set: { if !$0 { notice.wrappedValue = nil } }),
            presenting: notice.wrappedValue
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { n in
            Text(n.message)
        }
    }
}

// MARK: Importing

struct ImportNotice: Equatable {
    var title: String
    var message: String
}

@MainActor
enum ImportRunner {
    struct Outcome {
        var added: [Book]
        var notice: ImportNotice?
        /// New books that match one already in the library: a duplicate to compare, or an audiobook and ebook to pair.
        var decisions: [ImportDecision] = []
    }

    /// PDFs, EPUBs and DRM-free audiobooks.
    static var contentTypes: [UTType] {
        [.pdf, .epub, .mpeg4Audio, .mp3, UTType("com.apple.m4a-audio"), UTType("com.apple.protected-mpeg-4-audio"),
         UTType(filenameExtension: "m4b"), .mpeg4Movie, .zip, .folder].compactMap { $0 }
    }

    /// Imports the picked files and reports any failures. Nothing converts until the reader agrees to the price.
    @MainActor
    static func run(_ result: Result<[URL], Error>, library: Library, conversion: ConversionQueue, settings: AppSettings) async -> Outcome {
        switch result {
        case .success(let urls):
            var added: [Book] = []
            var failures: [LibraryView.ImportSummary.Failure] = []
            // Several audio files picked together may be one book in parts (an album of chapters).
            let audio = urls.filter(AudiobookReader.isAudio)
            let others = audio.count > 1 ? urls.filter { !AudiobookReader.isAudio($0) } : urls
            for url in others {
                do {
                    added.append(try await library.importFile(from: url))
                } catch {
                    failures.append(.init(fileName: url.lastPathComponent, reason: error.localizedDescription))
                }
            }
            if audio.count > 1 {
                let result = await library.importAudioFiles(audio)
                added.append(contentsOf: result.books)
                failures.append(contentsOf: result.failures.map { .init(fileName: $0.0.lastPathComponent, reason: $0.1.localizedDescription) })
            }
            let notice = LibraryView.ImportSummary.message(failures: failures, total: urls.count).map {
                ImportNotice(title: urls.count > 1 ? "Some files weren't added" : "Couldn't add that file", message: $0)
            }
            var decisions: [ImportDecision] = []
            var paired = Set<UUID>()
            for (i, book) in added.enumerated() {
                // Each new book is compared with the library and the books added before it, never after it,
                // so two copies in one batch make one decision, not two.
                let later = Set(added[(i + 1)...].map(\.id))
                let match = library.duplicate(of: book.id, ignoring: later)
                if let match, match.identical {
                    decisions.append(.duplicate(new: book.id, existing: match.existing, identical: true))
                } else if !paired.contains(book.id), let other = library.pairCandidate(for: book.id, ignoring: later.union(paired)) {
                    let audio = library.isAudio(book.id) ? book.id : other
                    paired.formUnion([book.id, other])
                    decisions.append(.pair(audio: audio, text: audio == book.id ? other : book.id))
                } else if let match {
                    decisions.append(.duplicate(new: book.id, existing: match.existing, identical: false))
                }
            }
            return Outcome(added: added, notice: notice, decisions: decisions)
        case .failure(let error):
            return Outcome(added: [], notice: ImportNotice(title: "Couldn't add that file", message: error.localizedDescription))
        }
    }
}

extension ImportRunner {
    /// Scanned items that still need converting, in the order picked.
    static func needsConverting(_ outcome: Outcome, library: Library) -> [UUID] {
        outcome.added.filter { !library.isEPUB($0.id) && !$0.isFullyConverted }.map(\.id)
    }
}
