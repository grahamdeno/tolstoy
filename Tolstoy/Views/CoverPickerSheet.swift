import SwiftUI

/// Find a cover: one book at a time, a few likely covers from Open Library and Apple Books; tap one to keep it,
/// or skip. Nothing is sent until the sheet opens on a book, and then only its title and author.
struct CoverPickerSheet: View {
    let bookIDs: [UUID]
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var index = 0
    @State private var candidates: [CoverFinder.Candidate] = []
    @State private var previews: [URL: UIImage] = [:]
    @State private var searching = false
    @State private var saving: URL?
    @State private var kept = 0
    /// "Use the best match for all": the top result for each remaining book, one after another.
    @State private var auto: Task<Void, Never>?
    @State private var autoDone = 0
    @State private var autoMissed = 0

    private var bookID: UUID? { bookIDs.indices.contains(index) ? bookIDs[index] : nil }

    var body: some View {
        NavigationStack {
            Group {
                if auto != nil {
                    autoProgress
                } else if let id = bookID, let book = library.book(id: id) {
                    page(book)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(Theme.accent)
                        Text(bookIDs.isEmpty ? "Every book already has a cover."
                             : kept == 0 ? "No covers kept." : "Kept \(Plural.count(kept, "cover", "covers")).")
                            .font(.headline).foregroundStyle(Theme.ink)
                        if autoMissed > 0 {
                            Text("No cover found for \(Plural.count(autoMissed, "book", "books")).")
                                .foregroundStyle(Theme.secondary)
                        }
                        if autoDone > 0 {
                            Text("To change one, open the book's menu and choose Find a different cover.")
                                .font(.footnote).foregroundStyle(Theme.secondary)
                                .multilineTextAlignment(.center).padding(.horizontal, 24)
                        }
                        Button("Done") { dismiss() }.buttonStyle(.tolstoyPrimary).frame(maxWidth: 240)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Theme.ground)
            .navigationTitle(bookIDs.count > 1 ? "Find covers" : "Find a cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { if auto == nil { Button("Done") { dismiss() } } }
            }
            // Requests fail while the app is away: stop, and leave the rest in the list rather than counting them missed.
            .onChange(of: scenePhase) { _, phase in if phase != .active { stopAuto() } }
            .task(id: index) { if auto == nil { await search() } }
            .onDisappear { auto?.cancel(); UIApplication.shared.isIdleTimerDisabled = false }
            .interactiveDismissDisabled(auto != nil)
        }
    }

    private func page(_ book: Book) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if bookIDs.count > 1 {
                    Text("\(index + 1) of \(bookIDs.count)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                }
                if bookIDs.count - index > 1 {
                    Button("Use the best match for all \(bookIDs.count - index)") { startAuto() }
                        .buttonStyle(.tolstoySecondary)
                        .disabled(saving != nil)
                        .accessibilityHint("Keeps the first cover found for each remaining book. You can change any of them later.")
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

    private var autoProgress: some View {
        VStack(spacing: 14) {
            ProgressView(value: Double(autoDone), total: Double(max(1, bookIDs.count - index)))
                .frame(maxWidth: 260)
                .accessibilityLabel("Finding covers")
                .accessibilityValue("\(autoDone) of \(bookIDs.count - index)")
            Text("Finding covers, \(autoDone) of \(bookIDs.count - index)")
                .font(.headline).foregroundStyle(Theme.ink)
            Text("Kept \(Plural.count(kept, "cover", "covers")) so far. Keep this screen open.")
                .foregroundStyle(Theme.secondary)
            Button("Stop") { stopAuto() }.buttonStyle(.tolstoySecondary).frame(maxWidth: 240)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func startAuto() {
        let start = index
        let remaining = Array(bookIDs[start...])
        autoDone = 0
        autoMissed = 0
        UIApplication.shared.isIdleTimerDisabled = true
        auto = Task {
            for id in remaining {
                if Task.isCancelled { break }
                var saved = false
                if let book = library.book(id: id) {
                    let found = await CoverFinder.search(title: book.title, author: library.author(of: id),
                                                         audiobook: library.isAudio(id))
                    for c in found {   // best first; the next one if a picture won't load
                        if Task.isCancelled { break }
                        if let jpeg = await CoverFinder.download(c), (try? library.saveFoundCover(jpeg, for: id)) != nil {
                            saved = true
                            break
                        }
                    }
                    if saved { kept += 1 } else if !Task.isCancelled { autoMissed += 1 }
                }
                if saved || !Task.isCancelled { autoDone += 1 }
                // A short pause between books, so the sites aren't hit back to back.
                if !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) }
            }
            index = start + autoDone
            if autoDone == remaining.count { index = bookIDs.count }
            UIApplication.shared.isIdleTimerDisabled = false
            if kept > 0 { Haptics.success() }
            UIAccessibility.post(notification: .announcement, argument:
                [kept > 0 ? "Kept \(Plural.count(kept, "cover", "covers"))." : "No covers kept.",
                 autoMissed > 0 ? "No cover found for \(Plural.count(autoMissed, "book", "books"))." : nil]
                    .compactMap { $0 }.joined(separator: " "))
            auto = nil
        }
    }

    private func stopAuto() {
        auto?.cancel()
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
