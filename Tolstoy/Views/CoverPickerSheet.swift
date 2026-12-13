import SwiftUI

/// Find a cover: one book at a time, a few likely covers from Open Library and Apple Books; tap one to keep it,
/// or skip. Nothing is sent until the sheet opens on a book, and then only its title and author.
struct CoverPickerSheet: View {
    let bookIDs: [UUID]
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var candidates: [CoverFinder.Candidate] = []
    @State private var previews: [URL: UIImage] = [:]
    @State private var searching = false
    @State private var saving: URL?
    @State private var kept = 0

    private var bookID: UUID? { bookIDs.indices.contains(index) ? bookIDs[index] : nil }

    var body: some View {
        NavigationStack {
            Group {
                if let id = bookID, let book = library.book(id: id) {
                    page(book)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(Theme.accent)
                        Text(bookIDs.isEmpty ? "Every book already has a cover."
                             : kept == 0 ? "No covers kept." : "Kept \(Plural.count(kept, "cover", "covers")).")
                            .font(.headline).foregroundStyle(Theme.ink)
                        Button("Done") { dismiss() }.buttonStyle(.tolstoyPrimary).frame(maxWidth: 240)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Theme.ground)
            .navigationTitle(bookIDs.count > 1 ? "Find covers" : "Find a cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: index) { await search() }
        }
    }

    private func page(_ book: Book) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if bookIDs.count > 1 {
                    Text("\(index + 1) of \(bookIDs.count)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                }
                Text(book.title).font(.system(.title2, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink)
                if let author = library.author(of: book.id) {
                    Text(author).font(.subheadline).foregroundStyle(Theme.secondary)
                }
                if searching {
                    HStack { ProgressView(); Text("Looking for covers…") }.foregroundStyle(Theme.secondary)
                } else if candidates.isEmpty {
                    Text("No covers found. Adding the author on Reading order can help.")
                        .foregroundStyle(Theme.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 14) {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { n, c in
                        Button { keep(c, book: book) } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    if let image = previews[c.image] {
                                        Image(uiImage: image).resizable().scaledToFill()
                                    } else {
                                        Theme.surface
                                        ProgressView()
                                    }
                                    if saving == c.image { Color.black.opacity(0.4); ProgressView().tint(.white) }
                                }
                                .frame(width: 96, height: 140)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .printed()
                                Text(c.source).font(.caption2).foregroundStyle(Theme.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(saving != nil || previews[c.image] == nil)
                        .accessibilityLabel("Cover \(n + 1) of \(candidates.count), from \(c.source)")
                        .accessibilityHint("Keeps this cover for \(book.title).")
                    }
                }
                Button(index + 1 < bookIDs.count ? "Skip this book" : "Skip") { index += 1 }
                    .buttonStyle(.tolstoySecondary)
                Text("Only the title and author are sent, to Open Library and Apple Books. The cover you keep is saved on this iPhone. Covers may be from a different edition.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
            .padding(20)
        }
    }

    private func search() async {
        guard let id = bookID, let book = library.book(id: id) else { return }
        searching = true
        candidates = []
        previews = [:]
        let found = await CoverFinder.search(title: book.title, author: library.author(of: id), audiobook: library.isAudio(id))
        guard !Task.isCancelled else { return }
        candidates = found
        searching = false
        for c in found {
            if Task.isCancelled { return }
            if let image = await CoverFinder.preview(c) { previews[c.image] = image } else { candidates.removeAll { $0 == c } }
        }
    }

    private func keep(_ c: CoverFinder.Candidate, book: Book) {
        saving = c.image
        Task {
            if let jpeg = await CoverFinder.download(c), (try? library.saveFoundCover(jpeg, for: book.id)) != nil {
                kept += 1
                Haptics.success()
            }
            saving = nil
            index += 1
        }
    }
}
