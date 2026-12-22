import SwiftUI

/// Books in your folder that aren't in Tolstoy (0.68.0), found when Tolstoy opens. Audiobooks are added without
/// downloading (as Add books from this folder does); ebooks and PDFs are copied in through Files. Then Where it goes
/// asks once for the batch. The folder is only read; nothing is sent.
struct FolderScanSheet: View {
    let scan: AudioStorage.FolderScan
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var skipped: Set<String> = []
    @State private var adding = false
    @State private var note: String?

    private var folderName: String { AudioStorage.shared.folder.name ?? "your folder" }
    private var chosen: Int { scan.count - skipped.count }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(scan.documents, id: \.self) { url in
                        tick(key: url.lastPathComponent, title: FolderScanner.title(of: url),
                             detail: FolderScanner.realURL(url).pathExtension.lowercased() == "epub" ? "EPUB" : "PDF")
                    }
                    ForEach(scan.tracks) { folder in
                        tick(key: folder.id, title: folder.title,
                             detail: "Audiobook · \(folder.files.count) numbered tracks, joined into one book")
                    }
                    ForEach(scan.audiobooks) { item in
                        tick(key: item.id, title: item.title,
                             detail: "Audiobook · \(Plural.count(item.paths.count, "file", "files")) · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))")
                    }
                } header: {
                    Text("In \(folderName), not in Tolstoy yet")
                } footer: {
                    Text(scan.tracks.isEmpty
                         ? "Audiobooks are added without downloading; ebooks and PDFs are copied in. Your folder is only read."
                         : "Audiobooks are added without downloading; ebooks, PDFs and folders of tracks are copied in (tracks are joined into one book, a chapter each). Your folder is only read.")
                }
                if let note { Text(note).foregroundStyle(Theme.secondary) }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle(Plural.count(scan.count, "book in your folder", "books in your folder"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now") {
                        settings.folderScanDismissed = scan.signature
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task { await add() }
                } label: {
                    if adding { ProgressView() } else { Text(chosen == 1 ? "Add 1 book" : "Add \(chosen) books") }
                }
                .buttonStyle(.tolstoyPrimary)
                .disabled(chosen == 0 || adding)
                .padding(16)
                .background(Theme.ground)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func tick(key: String, title: String, detail: String) -> some View {
        let on = !skipped.contains(key)
        return Button {
            if on { skipped.insert(key) } else { skipped.remove(key) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Theme.accent : Theme.secondary)
                    .font(.title3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            .frame(minHeight: 44)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func add() async {
        adding = true
        let before = Set(library.books.map(\.id))
        let audio = scan.audiobooks.filter { !skipped.contains($0.id) }
        if !audio.isEmpty { _ = AudioStorage.shared.addFromFolder(audio) }
        var failed = 0
        let docs = scan.documents.filter { !skipped.contains($0.lastPathComponent) }
        if !docs.isEmpty, let base = AudioStorage.shared.resolvedFolder() {
            let scoped = base.startAccessingSecurityScopedResource()
            defer { if scoped { base.stopAccessingSecurityScopedResource() } }
            for url in docs {
                do {
                    let copy = try await Task.detached(priority: .userInitiated) { try FolderScanner.copyIn(url) }.value
                    defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
                    _ = try await library.importFile(from: copy)
                } catch {
                    failed += 1
                }
            }
        }
        // 0.74.1: each folder of numbered tracks is copied in and joined into one audiobook named after the folder.
        let tracks = scan.tracks.filter { !skipped.contains($0.id) }
        if !tracks.isEmpty, let base = AudioStorage.shared.resolvedFolder() {
            let scoped = base.startAccessingSecurityScopedResource()
            defer { if scoped { base.stopAccessingSecurityScopedResource() } }
            for folder in tracks {
                var copies: [URL] = []
                do {
                    for url in folder.files {
                        copies.append(try await Task.detached(priority: .userInitiated) { try FolderScanner.copyIn(url) }.value)
                    }
                    let files = copies.map { (url: $0, path: folder.title + "/" + $0.lastPathComponent) }
                    let book = try await library.importAudiobookParts(files, fallbackTitle: folder.title, fingerprint: nil, known: [:])
                    library.rename(bookID: book.id, to: folder.title)
                } catch {
                    failed += 1
                }
                for copy in copies { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
            }
        }
        adding = false
        let new = library.books.map(\.id).filter { !before.contains($0) }
        if failed > 0 {
            note = "\(Plural.count(failed, "file", "files")) couldn't be copied. Open \(folderName) in Files to check they've finished downloading, then try again."
            PlacementAsk.shared.ask(new, library: library, settings: settings)
            return
        }
        dismiss()
        try? await Task.sleep(nanoseconds: 500_000_000)
        PlacementAsk.shared.ask(new, library: library, settings: settings)
    }
}

extension FolderScanner {
    /// Copies one file out of the folder through Files (coordinated, so iCloud downloads it first) into a new
    /// temporary folder, keeping its real name. The source is only read.
    static func copyIn(_ url: URL) throws -> URL {
        let real = realURL(url)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("folder-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(real.lastPathComponent)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: real, options: [.withoutChanges], error: &coordinationError) { readable in
            do { try FileManager.default.copyItem(at: readable, to: target) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        return target
    }
}
