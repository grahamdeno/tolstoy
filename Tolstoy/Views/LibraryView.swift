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
    private func askToConvert(_ outcome: ImportRunner.Outcome) {
        let ids = ImportRunner.needsConverting(outcome, library: library)
        guard !ids.isEmpty, settings.hasAPIKey, outcome.notice == nil else { return }
        claudeAccess(.convert(ids, now: false))
    }
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player
    @Environment(ShelfSuggestionQueue.self) private var shelfSuggestions

    @State private var showImporter = false
    @State private var showSettings = false
    @State private var showInsights = false
    @State private var importNotice: ImportNotice?
    @State private var dialogs = LibraryDialogState()
    @State private var path: [LibraryRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.books.isEmpty {
                    emptyState
                } else {
                    home
                }
            }
            .background(Theme.ground.ignoresSafeArea())
            // No word shown at the top; "Library" still names the screen for VoiceOver and the back button.
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .book(let id): BookPageView(bookID: id)
                case .collection(let filter): CollectionView(filter: filter)
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if !library.books.isEmpty {
                        Button {
                            showInsights = true
                        } label: {
                            Label("Your reading", systemImage: "chart.bar")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // On an empty library the center "Add a PDF" button is the only way in.
                    if Self.showsToolbarAdd(bookCount: library.books.count) {
                        Menu {
                            Button("Add PDFs or EPUBs", systemImage: "doc.badge.plus") { showImporter = true }
                            Button("New shelf", systemImage: "books.vertical") { startNewShelf() }
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("Add")
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf, .epub], allowsMultipleSelection: true) { result in
                Task { @MainActor in
                    let outcome = await ImportRunner.run(result, library: library, conversion: conversion, settings: settings)
                    shelfSuggestions.suggest(for: outcome.added.map(\.id))
                    // One item opens straight away; several stay on the library so you can see them all.
                    if outcome.added.count == 1, let only = outcome.added.first { path.append(.book(only.id)) }
                    importNotice = outcome.notice
                    askToConvert(outcome)
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showInsights) { ReadingInsightsView() }
            .onOpenURL { url in
                // A widget opens its book's page.
                if let id = WidgetSnapshot.bookID(from: url), library.book(id: id) != nil { path = [.book(id)] }
            }
            .importNoticeAlert($importNotice)
            .libraryDialogs($dialogs)
        }
    }

    // MARK: Home

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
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
                    ShelfGroupCard(group: group, remaining: shelfSuggestions.pending.count)
                        .id(group.id)
                        .padding(.horizontal, 16)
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

                if !nowReading.isEmpty {
                    NowReadingCarousel(books: nowReading, dialogs: $dialogs)
                }

                if !library.items(.mostWanted).isEmpty {
                    ShelfRow(title: "Want to read", filter: .mostWanted, systemImage: "bookmark", dialogs: $dialogs)
                }
                ShelfRow(title: "Books", filter: .kind(.book), systemImage: LibraryKind.book.systemImage, dialogs: $dialogs)
                ShelfRow(title: "Documents", filter: .kind(.document), systemImage: LibraryKind.document.systemImage, dialogs: $dialogs)

                ForEach(library.shelves) { shelf in
                    ShelfRow(title: shelf.name, filter: .shelf(shelf.id), systemImage: "books.vertical", dialogs: $dialogs, shelf: shelf)
                }

                LibraryToolList(
                    count: library.books.count,
                    sorting: shelfSuggestions.isWorking,
                    canReorder: library.shelves.count > 1,
                    sort: { claudeAccess(.use(.sortShelves) { shelfSuggestions.suggest(includeDeclined: true) }) },
                    newShelf: startNewShelf,
                    reorder: { dialogs.reorderingShelves = true }
                )
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 12)
        }
    }

    /// Items for the carousel: most recently opened first, then anything else with converted pages.
    private var nowReading: [Book] {
        let opened = library.books
            .compactMap { book in library.lastOpened[book.id].map { (book, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        let rest = library.books.filter { $0.convertedCount > 0 && library.lastOpened[$0.id] == nil }
        return Array((opened + rest).prefix(10))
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
            Text("Add a scanned PDF or an EPUB. It becomes text you can read or listen to.")
                .font(.body)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add a book") { showImporter = true }
                .buttonStyle(FilledButtonStyle(fill: Theme.accent, label: Theme.onAccent))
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
            let wood = Color(red: 0.416, green: 0.243, blue: 0.141)
            let spineColors: [Color] = [
                Color(red: 0.431, green: 0.141, blue: 0.188),
                Color(red: 0.902, green: 0.827, blue: 0.706),
                Color(red: 0.110, green: 0.173, blue: 0.290),
                Color(red: 0.118, green: 0.227, blue: 0.204),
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
    let newShelf: () -> Void
    let reorder: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            NavigationLink(value: LibraryRoute.collection(.all)) {
                row("Everything", detail: "\(count)", systemImage: "square.grid.2x2", chevron: true)
            }
            .accessibilityLabel("Everything, \(count) items")
            divider
            Button(action: sort) {
                row(sorting ? "Sorting onto shelves…" : "Sort onto shelves", detail: nil, systemImage: "sparkles", chevron: false)
            }
            .disabled(sorting)
            .accessibilityHint("Claude suggests a shelf for each book that isn't on one. You accept or decline each shelf.")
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
