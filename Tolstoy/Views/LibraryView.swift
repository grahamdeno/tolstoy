import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player

    @State private var showImporter = false
    @State private var showSettings = false
    @State private var importError: String?
    @State private var importErrorTitle = "Couldn't add that file"
    @State private var pendingDelete: Book?
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.books.isEmpty {
                    emptyState
                } else {
                    bookList
                }
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Tolstoy")
            .navigationDestination(for: UUID.self) { id in
                BookView(bookID: id)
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
                        Button {
                            showImporter = true
                        } label: {
                            Label("Add PDF", systemImage: "plus")
                        }
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
                handleImport(result)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .alert(importErrorTitle, isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .alert(
                "Remove this book?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                presenting: pendingDelete
            ) { book in
                Button("Remove", role: .destructive) { remove(book) }
                Button("Cancel", role: .cancel) {}
            } message: { book in
                Text("“\(book.title)” will be deleted from this iPhone, including its PDF and converted text.")
            }
        }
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

    private var bookList: some View {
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
                    .listRowInsets(rowInsets)
                }
            }
            Section {
                ForEach(library.books) { book in
                    NavigationLink(value: book.id) {
                        BookCard(
                            book: book,
                            pdfURL: library.pdfURL(for: book.id),
                            converting: conversion.isConverting(book.id),
                            playing: player.isActive(for: book.id) && player.isPlaying
                        )
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(rowInsets)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Remove", role: .destructive) { pendingDelete = book }
                    }
                    .contextMenu {
                        Button("Remove", role: .destructive) { pendingDelete = book }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var rowInsets: EdgeInsets {
        EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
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

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var added: [Book] = []
            var failures: [ImportSummary.Failure] = []
            for url in urls {
                do {
                    added.append(try library.importPDF(from: url))
                } catch {
                    failures.append(.init(fileName: url.lastPathComponent, reason: error.localizedDescription))
                }
            }
            // Convert in the order the files were picked.
            if settings.hasAPIKey { conversion.enqueue(added.map(\.id)) }
            // One book opens straight away; several stay on the library so you can see them all.
            if added.count == 1, let only = added.first { path.append(only.id) }
            importErrorTitle = urls.count > 1 ? "Some files weren't added" : "Couldn't add that file"
            importError = ImportSummary.message(failures: failures, total: urls.count)
        case .failure(let error):
            importErrorTitle = "Couldn't add that file"
            importError = error.localizedDescription
        }
    }

    private func remove(_ book: Book) {
        conversion.remove(bookID: book.id)
        if player.isActive(for: book.id) { player.stop() }
        library.delete(bookID: book.id)
        pendingDelete = nil
    }
}

private struct BookCard: View {
    let book: Book
    let pdfURL: URL
    let converting: Bool
    let playing: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    BookCover(title: book.title, pdfURL: pdfURL)
                    textBlock
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    BookCover(title: book.title, pdfURL: pdfURL)
                    textBlock
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(book.title)
                .font(.system(.title3, design: .serif))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .lineLimit(titleLineLimit)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
            if !book.isFullyConverted {
                ProgressView(value: Double(book.convertedCount), total: Double(max(book.pageCount, 1)))
                    .tint(Theme.accent)
                    .accessibilityHidden(true)
            }
            if converting || playing {
                HStack(spacing: 12) {
                    if converting {
                        Label("Converting", systemImage: "arrow.triangle.2.circlepath")
                    }
                    if playing {
                        Label("Playing", systemImage: "speaker.wave.2.fill")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .labelStyle(.titleAndIcon)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titleLineLimit: Int? {
        dynamicTypeSize.isAccessibilitySize ? nil : 3
    }

    private var detail: String {
        if book.isFullyConverted {
            return book.pageCount == 1 ? "1 page" : "\(book.pageCount) pages"
        }
        return book.statusLine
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
