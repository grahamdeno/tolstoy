import SwiftUI

/// Search Project Gutenberg (ebooks) and LibriVox (audiobooks) for a free edition of a book, and add it.
/// From the library, nothing is sent until the reader taps Search. From a book ("Find a free recording" or
/// "Find a free edition"), the search for its title starts at once, since that's what was asked for; only the
/// words in the box are sent. Downloads run in the job queue, so closing this screen doesn't stop them (0.48.0).
struct FindEditionSheet: View {
    /// The book to find an edition of; nil when searching from the library for any free book.
    let bookID: UUID?
    /// Which kind to show first. Nil works it out: a recording for an ebook, an ebook for an audiobook.
    var prefer: Show? = nil
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searching = false
    @State private var results: [BookFinder.Found] = []
    @State private var searched = false
    @State private var problem: String?
    @State private var show: Show = .all
    @State private var started = false

    enum Show: String, CaseIterable { case all = "All", ebooks = "Ebooks", audiobooks = "Audiobooks" }

    private var jobs: JobQueue { JobQueue.shared }

    /// What to show first for this book: the kind it's missing.
    static func defaultShow(isAudio: Bool, hasPartner: Bool) -> Show {
        if hasPartner { return .all }
        return isAudio ? .ebooks : .audiobooks
    }

    /// The result that matches the book's title, of the kind shown, if there is one.
    static func bestMatch(_ results: [BookFinder.Found], title: String, show: Show) -> BookFinder.Found? {
        results.first { found in
            (show == .all || (show == .audiobooks) == (found.kind == .audiobook)) && TitleMatch.same(found.title, title)
        }
    }

    private var best: BookFinder.Found? {
        guard let bookID, let title = library.book(id: bookID)?.title else { return nil }
        return Self.bestMatch(results, title: title, show: show)
    }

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
                    Text("Searching sends only these words to Project Gutenberg and LibriVox. Ebooks download from Project Gutenberg; audiobooks from the Internet Archive, where LibriVox keeps them. Downloads keep going if you close this screen or leave Tolstoy. These books are free because they're in the public domain in the US; check the rules where you live.")
                }

                if searching { HStack { ProgressView(); Text("Searching…") } }
                if let problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning) }
                if let bookID, let audio = library.audiobookYouHave(for: bookID), let have = library.book(id: audio) {
                    Section {
                        Text("You already have an audiobook called \(have.title). Link it instead of downloading another?")
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Link it") {
                            _ = library.link(bookID, audio)
                            dismiss()
                        }
                        .buttonStyle(.tolstoyPrimary)
                    }
                }

                ForEach(jobs.downloads.filter { $0.forBook == bookID && !$0.isActive }) { job in
                    JobOutcome(job: job)
                }

                if let best, bookID != nil {
                    Section("Best match") { row(best) }
                }

                if !results.isEmpty {
                    Picker("Show", selection: $show) {
                        ForEach(Show.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                let ebooks = show == .audiobooks ? [] : results.filter { $0.kind == .epub && $0.id != best?.id }
                let audio = show == .ebooks ? [] : results.filter { $0.kind == .audiobook && $0.id != best?.id }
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
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear {
                guard !started else { return }
                started = true
                guard let bookID, let book = library.book(id: bookID) else { return }
                show = prefer ?? Self.defaultShow(isAudio: library.isAudio(bookID), hasPartner: library.partner(of: bookID) != nil)
                if query.isEmpty { query = book.title }
                search()
            }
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
            if let job = jobs.download(forFound: found.id), job.isActive {
                VStack(alignment: .trailing, spacing: 2) {
                    if let f = job.fraction { ProgressView(value: f).frame(width: 72) } else { ProgressView() }
                    Text(job.state == .adding ? "Adding…" : sizeLine(job)).font(.caption2).foregroundStyle(Theme.secondary).monospacedDigit()
                    Button("Stop") { jobs.cancel(job.id) }.font(.caption.weight(.semibold)).frame(minHeight: 44)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(job.state == .adding ? "Adding" : "Downloading, \(Int((job.fraction ?? 0) * 100)) percent")
                .accessibilityAction(named: "Stop") { jobs.cancel(job.id) }
            } else {
                Button("Get") {
                    if !jobs.get(found, for: bookID) { problem = "That download isn't from Project Gutenberg or the Internet Archive." }
                }
                .buttonStyle(.tolstoySecondary)
                .fixedSize()
                .accessibilityLabel(found.kind == .epub ? "Get ebook" : "Get audiobook")
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(found.kind == .epub ? "Ebook" : "Audiobook"): \(found.title)")
    }

    private func search() {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, !searching else { return }
        searching = true; problem = nil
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

    private func sizeLine(_ job: JobQueue.Download) -> String {
        let fmt = ByteCountFormatter()
        return job.total > 0 ? "\(fmt.string(fromByteCount: job.done)) of \(fmt.string(fromByteCount: job.total))"
            : fmt.string(fromByteCount: job.done)
    }
}

/// How a download for this book ended: added (and linked), a duplicate to decide on, or a problem.
struct JobOutcome: View {
    let job: JobQueue.Download
    @Environment(Library.self) private var library

    var body: some View {
        switch job.state {
        case .done(let line, _):
            Label(line, systemImage: "checkmark.circle").foregroundStyle(Theme.ink)
        case .failed(let why):
            Label("\(job.title): \(why)", systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning)
        case .duplicate(_, let existing):
            VStack(alignment: .leading, spacing: 8) {
                Text("You already have \(library.book(id: existing)?.title ?? job.title).")
                    .font(.headline).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                ButtonRow {
                    Button("Remove new copy") { JobQueue.shared.resolveDuplicate(job.id, keepNew: false) }
                        .buttonStyle(.tolstoyPrimary)
                    Button("Keep both") { JobQueue.shared.resolveDuplicate(job.id, keepNew: true) }
                        .buttonStyle(.tolstoySecondary)
                }
            }
        case .downloading, .adding:
            EmptyView()
        }
    }
}
