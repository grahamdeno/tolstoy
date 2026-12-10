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
                    Button {
                        showImporter = true
                    } label: {
                        Label("Add PDF", systemImage: "plus")
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf]) { result in
                handleImport(result)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .alert("Couldn't add that file", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No books yet", systemImage: "book.closed")
        } description: {
            Text("Add a scanned PDF. Tolstoy turns its pages into text you can read or listen to.")
        } actions: {
            Button("Add a PDF") { showImporter = true }
                .buttonStyle(.borderedProminent)
        }
    }

    private var bookList: some View {
        List {
            if !settings.hasAPIKey {
                Section {
                    Button {
                        showSettings = true
                    } label: {
                        Label("Add your Claude API key to convert pages", systemImage: "key")
                    }
                }
            }
            Section {
                ForEach(library.books) { book in
                    NavigationLink(value: book.id) {
                        BookRow(book: book,
                                converting: conversion.isConverting(book.id),
                                playing: player.isActive(for: book.id) && player.isPlaying)
                    }
                }
                .onDelete { offsets in
                    for i in offsets {
                        let id = library.books[i].id
                        if conversion.isConverting(id) { conversion.stop() }
                        if player.isActive(for: id) { player.stop() }
                        library.delete(bookID: id)
                    }
                }
            }
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                let book = try library.importPDF(from: url)
                path.append(book.id)
                if settings.hasAPIKey { conversion.start(bookID: book.id) }
            } catch {
                importError = error.localizedDescription
            }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}

private struct BookRow: View {
    let book: Book
    let converting: Bool
    let playing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(book.title)
                .font(.headline)
            HStack(spacing: 6) {
                if converting {
                    ProgressView().controlSize(.small)
                }
                if playing {
                    Image(systemName: "speaker.wave.2.fill")
                        .accessibilityHidden(true)
                }
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !book.isFullyConverted {
                ProgressView(value: Double(book.convertedCount), total: Double(max(book.pageCount, 1)))
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        var parts = [book.statusLine]
        if converting { parts.append("converting now") }
        if playing { parts.append("playing") }
        return parts.joined(separator: ", ")
    }
}
