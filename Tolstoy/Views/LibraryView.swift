import SwiftUI
import UniformTypeIdentifiers

/// The library home, laid out like Hope's Studio: a short list of places (All, Books, Documents, then your shelves),
/// each opening a grid of covers.
struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player

    @State private var showImporter = false
    @State private var showSettings = false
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
            .navigationTitle("Tolstoy")
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .book(let id): BookView(bookID: id)
                case .collection(let filter): CollectionView(filter: filter)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // On an empty library the center "Add a PDF" button is the only way in.
                    if Self.showsToolbarAdd(bookCount: library.books.count) {
                        Menu {
                            Button("Add PDFs", systemImage: "doc.badge.plus") { showImporter = true }
                            Button("New shelf", systemImage: "books.vertical") { startNewShelf() }
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("Add")
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
                let outcome = ImportRunner.run(result, library: library, conversion: conversion, settings: settings)
                // One item opens straight away; several stay on the library so you can see them all.
                if outcome.added.count == 1, let only = outcome.added.first { path.append(.book(only.id)) }
                importNotice = outcome.notice
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .importNoticeAlert($importNotice)
            .libraryDialogs($dialogs)
        }
    }

    // MARK: Home

    private var home: some View {
        List {
            if !settings.hasAPIKey {
                Section {
                    Button {
                        showSettings = true
                    } label: {
                        keyBanner
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }

            if let current = continueBook {
                Section {
                    NavigationLink(value: LibraryRoute.book(current.id)) {
                        HStack(spacing: 14) {
                            BookCover(title: current.title, pdfURL: library.pdfURL(for: current.id), width: 52)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Continue")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                Text(current.title)
                                    .font(.system(.headline, design: .serif))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(2)
                                Text("Page \(current.position.page + 1) of \(current.pageCount)")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            Section("Library") {
                placeRow(.all, title: "All", systemImage: "square.grid.2x2")
                placeRow(.kind(.book), title: "Books", systemImage: LibraryKind.book.systemImage)
                placeRow(.kind(.document), title: "Documents", systemImage: LibraryKind.document.systemImage)
            }

            Section("Shelves") {
                ForEach(library.shelves) { shelf in
                    placeRow(.shelf(shelf.id), title: shelf.name, systemImage: "books.vertical")
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Delete", role: .destructive) { dialogs.pendingShelfDelete = shelf }
                            Button("Rename") {
                                dialogs.renameShelfName = shelf.name
                                dialogs.renamingShelfID = shelf.id
                            }
                            .tint(Theme.accent)
                        }
                        .contextMenu {
                            Button("Rename shelf", systemImage: "pencil") {
                                dialogs.renameShelfName = shelf.name
                                dialogs.renamingShelfID = shelf.id
                            }
                            Button("Delete shelf", systemImage: "trash", role: .destructive) {
                                dialogs.pendingShelfDelete = shelf
                            }
                        }
                        .accessibilityAction(named: "Rename shelf") {
                            dialogs.renameShelfName = shelf.name
                            dialogs.renamingShelfID = shelf.id
                        }
                        .accessibilityAction(named: "Delete shelf") { dialogs.pendingShelfDelete = shelf }
                }
                Button {
                    startNewShelf()
                } label: {
                    Label("New shelf", systemImage: "plus")
                        .foregroundStyle(Theme.accent)
                        .frame(minHeight: 44)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func placeRow(_ filter: LibraryFilter, title: String, systemImage: String) -> some View {
        let count = library.items(filter).count
        return NavigationLink(value: LibraryRoute.collection(filter)) {
            HStack {
                Label {
                    Text(title).foregroundStyle(Theme.ink)
                } icon: {
                    Image(systemName: systemImage).foregroundStyle(Theme.accent)
                }
                Spacer()
                Text("\(count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.secondary)
            }
            .frame(minHeight: 44)
        }
        .accessibilityLabel("\(title), \(count) \(count == 1 ? "item" : "items")")
    }

    /// The item you listened to or read most recently, if you've started one.
    private var continueBook: Book? {
        if let id = player.bookID, let book = library.book(id: id) { return book }
        return library.books.first { $0.position != .start && $0.convertedCount > 0 }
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
            Text("Add a scanned PDF. Tolstoy turns its pages into text you can read or listen to.")
                .font(.body)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add a PDF") { showImporter = true }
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
            Text("Add your Claude API key to convert pages")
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
