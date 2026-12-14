import SwiftUI

/// Search Project Gutenberg (ebooks) and LibriVox (audiobooks) for a free edition of a book, and add it.
/// Nothing is sent until the reader taps Search, and then only the words in the box.
struct FindEditionSheet: View {
    /// The book to find an edition of; nil when searching from the library for any free book.
    let bookID: UUID?
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searching = false
    @State private var results: [BookFinder.Found] = []
    @State private var searched = false
    @State private var problem: String?
    @State private var downloading: String?
    @State private var progress = 0.0
    @State private var sizeLine = ""
    @State private var job: Task<Void, Never>?
    @State private var show: Show = .all

    enum Show: String, CaseIterable { case all = "All", ebooks = "Ebooks", audiobooks = "Audiobooks" }
    @State private var added: String?
    /// A download that matches a book already here: the reader picks which to keep.
    @State private var duplicate: (new: UUID, existing: UUID)?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Title or author", text: $query)
                            .textInputAutocapitalization(.words)
                            .submitLabel(.search)
                            .onSubmit(search)
                        Button("Search", action: search)
                            .buttonStyle(.tolstoyPrimary)
                            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searching)
                    }
                } footer: {
                    Text("Searching sends only these words to Project Gutenberg and LibriVox. Ebooks download from Project Gutenberg; audiobooks from the Internet Archive, where LibriVox keeps them. Audiobooks are often several hundred MB, so Wi-Fi is best. These books are free because they're in the public domain in the US; check the rules where you live.")
                }

                if searching { HStack { ProgressView(); Text("Searching…") } }
                if let problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning) }
                if let added { Label(added, systemImage: "checkmark.circle").foregroundStyle(Theme.ink) }
                if let pair = duplicate {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("You already have \(library.book(id: pair.existing)?.title ?? "this book").")
                            .font(.headline).foregroundStyle(Theme.ink)
                        HStack(spacing: 10) {
                            Button("Remove the new copy") {
                                library.delete(bookID: pair.new)
                                duplicate = nil
                                added = "Kept the copy you already had."
                            }
                            .buttonStyle(.tolstoyPrimary)
                            Button("Keep both") {
                                duplicate = nil
                                added = "Kept both copies."
                            }
                            .buttonStyle(.tolstoySecondary)
                        }
                    }
                }

                if !results.isEmpty {
                    Picker("Show", selection: $show) {
                        ForEach(Show.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                let ebooks = show == .audiobooks ? [] : results.filter { $0.kind == .epub }
                let audio = show == .ebooks ? [] : results.filter { $0.kind == .audiobook }
                if !ebooks.isEmpty {
                    Section("Ebooks · Project Gutenberg") { ForEach(ebooks) { row($0) } }
                }
                if !audio.isEmpty {
                    Section("Audiobooks · LibriVox") { ForEach(audio) { row($0) } }
                }
                if searched, !searching, results.isEmpty, problem == nil {
                    Text("Nothing found. Try fewer words, or the author's surname.").foregroundStyle(Theme.secondary)
                }
            }
            .navigationTitle(bookID == nil ? "Find a free book" : "Find a free edition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { job?.cancel(); dismiss() } } }
            .onDisappear { job?.cancel() }
            .onAppear { if query.isEmpty, let bookID { query = library.book(id: bookID)?.title ?? "" } }
        }
    }

    private func row(_ found: BookFinder.Found) -> some View {
        HStack(alignment: .center, spacing: 12) {
            // What it is, at a glance: a book or headphones, and the word under it.
            VStack(spacing: 2) {
                Image(systemName: found.kind == .epub ? "book.closed" : "headphones")
                    .font(.title3)
                Text(found.kind == .epub ? "Ebook" : "Audio")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Theme.accent)
            .frame(width: 44)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(found.title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                let detail = [found.author, found.seconds.map { Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) }]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Theme.secondary) }
            }
            Spacer(minLength: 8)
            if downloading == found.id {
                VStack(alignment: .trailing, spacing: 2) {
                    ProgressView(value: progress).frame(width: 72)
                    Text(sizeLine).font(.caption2).foregroundStyle(Theme.secondary).monospacedDigit()
                    Button("Cancel") { job?.cancel() }.font(.caption.weight(.semibold)).frame(minHeight: 44)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Downloading, \(Int(progress * 100)) percent")
                .accessibilityAction(named: "Cancel") { job?.cancel() }
            } else {
                Button(found.kind == .epub ? "Add ebook" : "Add audiobook") { add(found) }
                    .buttonStyle(.tolstoySecondary)
                    .disabled(downloading != nil)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(found.kind == .epub ? "Ebook" : "Audiobook"): \(found.title)")
    }

    private func search() {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, !searching else { return }
        searching = true; problem = nil; added = nil; duplicate = nil
        Task {
            async let pg = try? BookFinder.gutenberg(words)
            async let lv = try? BookFinder.librivox(words)
            let (ebooks, audio) = await (pg, lv)
            results = (ebooks ?? []) + (audio ?? [])
            if ebooks == nil, audio == nil { problem = BookFinder.FinderError.unreachable.errorDescription }
            searched = true
            searching = false
        }
    }

    private func add(_ found: BookFinder.Found) {
        downloading = found.id; progress = 0; sizeLine = ""; problem = nil; added = nil; duplicate = nil
        job = Task {
            do {
                let file = try await BookFinder.download(found) { done, total in
                    Task { @MainActor in
                        let fmt = ByteCountFormatter()
                        progress = total > 0 ? Double(done) / Double(total) : 0
                        sizeLine = total > 0 ? "\(fmt.string(fromByteCount: done)) of \(fmt.string(fromByteCount: total))"
                            : fmt.string(fromByteCount: done)
                    }
                }
                if Task.isCancelled { BookFinder.removeDownload(file); throw CancellationError() }
                let result = try await library.addFoundEdition(at: file, for: bookID)
                if let existing = result.duplicateOf {
                    duplicate = (result.book.id, existing)
                } else {
                    added = bookID.map { library.partner(of: $0) == result.book.id } == true ? "Added and paired with this book." : "Added to your library."
                }
            } catch is CancellationError {
                problem = nil
            } catch let error as URLError where error.code == .cancelled {
                problem = nil
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't add it. Try again."
            }
            downloading = nil
            job = nil
        }
    }
}
