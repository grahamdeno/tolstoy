import SwiftUI

/// Chapter by chapter: see the title, guess what the chapter is about, get feedback from Claude.
struct ShadowStudyView: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.claudeAccess) private var claudeAccess

    @State private var study = ShadowStudy()
    @State private var current = 0
    @State private var guess = ""
    @State private var working = false
    @State private var loadingTitles = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var linking = false

    private var book: Book? { library.book(id: bookID) }
    /// An audiobook with no linked ebook (0.61.0): Claude has only the titles and what it knows of the book.
    private var isAudio: Bool { library.isAudio(bookID) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if isAudio { audioNote }
                    if loadingTitles {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Finding the chapters…").foregroundStyle(Theme.secondary)
                        }
                    } else if study.chapters.isEmpty {
                        if canAskForTitles {
                            intro
                        } else {
                            notice(noChaptersText)
                        }
                    } else if current >= study.chapters.count {
                        summary
                    } else {
                        chapterCard
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }
            .background(SheetGround())
            .navigationTitle("Shadow study")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(current >= study.chapters.count && !study.chapters.isEmpty ? "Done" : "Finish later") {
                        dismiss()
                    }
                }
            }
            .onAppear(perform: start)
            .sheet(isPresented: $linking) { PairPickerView(bookID: bookID) }
            .onDisappear { task?.cancel() }
        }
    }

    private var noChaptersText: String {
        if let book, library.isEPUB(book.id) || library.isAudio(book.id) { return "This book doesn't list its chapters, so there's nothing to preview." }
        if (book?.convertedCount ?? 0) == 0 { return "Convert the first pages of this book, then come back: the chapter titles come from its table of contents." }
        return "Claude couldn't find a list of chapters in the pages converted so far."
    }

    /// A scanned book with converted pages: Claude can read its contents page for the chapter titles, once asked.
    private var canAskForTitles: Bool {
        guard let book, !library.isEPUB(book.id) else { return false }
        return book.convertedCount > 0
    }

    /// What the study is and what it sends, with Start. Nothing is sent until Start is tapped.
    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Guess each chapter before you read it")
                .font(.system(.title2, design: .serif).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Go chapter by chapter: read the title, write what you think it's about, and Claude tells you how close you were. Guessing first helps you notice more when you read.")
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(study.status == .declined || error != nil
                 ? "Claude looks through the converted pages for the chapter titles."
                 : "To start, Claude looks through the converted pages for the chapter titles. Each guess sends the book's text and your guess to Anthropic.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                claudeAccess(.use(.shadowStudy) { loadTitles() })
            } label: {
                Text(error == nil ? "Start" : "Try again").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.tolstoyPrimary)
        }
    }

    private var audioNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Claude has the title, author and chapter names, and what it knows of the book. That works well for well-known books. For anything less known, link your ebook or PDF and Claude reads its text instead.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Link with an ebook or PDF", systemImage: "link") { linking = true }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(.body)
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var chapterCard: some View {
        let entry = study.entries.first { $0.chapter == current }
        VStack(alignment: .leading, spacing: 14) {
            Text("Chapter \(current + 1) of \(study.chapters.count)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.secondary)
            Text(study.chapters[current])
                .font(.system(.title2, design: .serif).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            if let entry, let feedback = entry.feedback {
                Text("Your guess")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                Text(entry.guess)
                    .font(.body)
                    .foregroundStyle(Theme.ink)
                Text("Feedback")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                Text(feedback)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Button(current + 1 < study.chapters.count ? "Next chapter" : "See my guesses") { advance() }
                    .buttonStyle(.tolstoyPrimary)
            } else {
                Text("What do you think this chapter is about?")
                    .font(.body)
                    .foregroundStyle(Theme.ink)
                TextField("Your guess", text: $guess, axis: .vertical)
                    .lineLimit(2...6)
                    .padding(12)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                if working {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading the chapter…").foregroundStyle(Theme.secondary)
                    }
                } else {
                    Button("Check my guess") { claudeAccess(.use(.shadowStudy) { check() }) }
                        .buttonStyle(.tolstoyPrimary)
                        .disabled(guess.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button { skip() } label: {
                        Text("Skip this chapter").frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }
                    .tint(Theme.accent)
                }
            }
        }
    }

    @ViewBuilder
    private var summary: some View {
        Text("Your shadow study")
            .font(.system(.title2, design: .serif).weight(.semibold))
            .foregroundStyle(Theme.ink)
        Text("Keep these in mind as you read. You can open this again from the book's menu.")
            .foregroundStyle(Theme.secondary)
        ForEach(study.entries.sorted { $0.chapter < $1.chapter }, id: \.chapter) { entry in
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.title)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(Theme.ink)
                if entry.skipped {
                    Text("Skipped").font(.footnote).foregroundStyle(Theme.secondary)
                } else {
                    Text("You guessed: \(entry.guess)").font(.footnote).foregroundStyle(Theme.secondary)
                    if let feedback = entry.feedback {
                        Text(feedback).font(.system(.footnote, design: .serif)).foregroundStyle(Theme.ink)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        Button {
            study.entries.removeAll()
            study.status = .inProgress
            current = 0
            save()
        } label: {
            Text("Start over").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .tint(Theme.accent)
    }

    // MARK: Actions

    private func start() {
        guard let book else { return }
        study = library.shadowStudy(for: bookID) ?? ShadowStudy()
        study.status = study.status == .done ? .done : .inProgress
        if study.chapters.isEmpty {
            if library.isEPUB(bookID) || isAudio {
                study.chapters = ChapterTitles.fromChapters(book)
            }
            // A scanned book waits for Start: nothing is sent just by opening the study.
        }
        current = study.nextChapter ?? study.chapters.count
        save()
    }

    private func loadTitles() {
        guard let book, settings.sendsToAnthropic, let key = Keychain.readAPIKey() else { return }
        loadingTitles = true
        error = nil
        let client = ClaudeChat(apiKey: key, model: settings.model)
        task = Task { @MainActor in
            defer { loadingTitles = false }
            do {
                study.chapters = try await client.chapterTitles(book: book)
                if study.chapters.isEmpty {
                    error = "Claude couldn't find a list of chapters in the pages converted so far. Convert more pages, then try again."
                }
                current = study.nextChapter ?? study.chapters.count
                save()
            } catch is CancellationError {
                return
            } catch let e as TranscribeError {
                error = e.errorDescription
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func check() {
        let text = guess.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let book, !text.isEmpty, settings.sendsToAnthropic, let key = Keychain.readAPIKey() else { return }
        let chapter = current
        let title = study.chapters[chapter]
        let total = study.chapters.count
        // For EPUBs each chapter is one page of the book, so its text is there to read.
        let inText = library.isEPUB(bookID) && book.pages[safe: chapter]?.text != nil
        working = true
        error = nil
        let client = ClaudeChat(apiKey: key, model: settings.model)
        task = Task { @MainActor in
            defer { working = false }
            do {
                let feedback = try await client.shadowFeedback(book: book, chapter: chapter, of: total,
                                                               title: title, guess: text, chapterInText: inText,
                                                               audiobook: isAudio, author: library.author(of: bookID))
                study.entries.removeAll { $0.chapter == chapter }
                study.entries.append(.init(chapter: chapter, title: title, guess: text, feedback: feedback))
                guess = ""
                save()
                AccessibilityNotification.Announcement("Feedback ready").post()
            } catch is CancellationError {
                return
            } catch let e as TranscribeError {
                error = e.errorDescription
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func skip() {
        study.entries.removeAll { $0.chapter == current }
        study.entries.append(.init(chapter: current, title: study.chapters[current], guess: "", skipped: true))
        guess = ""
        advance()
    }

    private func advance() {
        current = study.nextChapter ?? study.chapters.count
        if current >= study.chapters.count { study.status = .done }
        save()
    }

    private func save() {
        library.saveShadowStudy(study, for: bookID)
    }
}
