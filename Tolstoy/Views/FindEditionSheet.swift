import SwiftUI

/// Search Project Gutenberg (ebooks) and LibriVox (audiobooks) for a free edition of a book, and add it.
/// Nothing is sent until the reader taps Search, and then only the words in the box.
struct FindEditionSheet: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searching = false
    @State private var results: [BookFinder.Found] = []
    @State private var searched = false
    @State private var problem: String?
    @State private var downloading: String?
    @State private var progress = 0.0
    @State private var added: String?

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
                    Text("Searching sends only these words to Project Gutenberg and LibriVox. Their books are free because they're in the public domain in the US; check the rules where you live.")
                }

                if searching { HStack { ProgressView(); Text("Searching…") } }
                if let problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning) }
                if let added { Label(added, systemImage: "checkmark.circle").foregroundStyle(Theme.ink) }

                let ebooks = results.filter { $0.kind == .epub }
                let audio = results.filter { $0.kind == .audiobook }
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
            .navigationTitle("Find a free edition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { if query.isEmpty { query = library.book(id: bookID)?.title ?? "" } }
        }
    }

    private func row(_ found: BookFinder.Found) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(found.title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                let detail = [found.author, found.seconds.map { Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) }]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Theme.secondary) }
            }
            Spacer(minLength: 8)
            if downloading == found.id {
                ProgressView(value: progress).frame(width: 60)
                    .accessibilityLabel("Downloading, \(Int(progress * 100)) percent")
            } else {
                Button(found.kind == .epub ? "Add ebook" : "Add audiobook") { add(found) }
                    .buttonStyle(.tolstoySecondary)
                    .disabled(downloading != nil)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private func search() {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, !searching else { return }
        searching = true; problem = nil; added = nil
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
        downloading = found.id; progress = 0; problem = nil; added = nil
        Task {
            do {
                let file = try await BookFinder.download(found) { p in Task { @MainActor in progress = p } }
                let book = try await library.addFoundEdition(at: file, for: bookID)
                let paired = library.partner(of: bookID) == book.id
                added = paired ? "Added and paired with this book." : "Added to your library."
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't add it. Try again."
            }
            downloading = nil
        }
    }
}
