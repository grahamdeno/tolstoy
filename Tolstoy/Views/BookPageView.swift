import SwiftUI

/// What opens when you tap a cover: the book over its own blurred cover, with Resume and Read, talking with the
/// author or Jung, the shadow study, a spoiler-free recap, and the contents near where you are.
struct BookPageView: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player

    @State private var showPlayer = false
    @State private var readAlong = false
    @State private var chatOpen: ChatOpening?
    @State private var showShadowStudy = false
    @State private var offerShadowStudy = false
    @State private var showContents = false
    @State private var showSettings = false
    @State private var moreSheet: PlayerSheet?
    @State private var confirmReconvert = false
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let book = library.book(id: bookID) {
            content(book)
                .environment(\.colorScheme, .dark)
        } else {
            ContentUnavailableView("Book not found", systemImage: "book.closed")
        }
    }

    private var active: Bool { player.isActive(for: bookID) }
    private func here(_ book: Book) -> ReadingPosition { active ? player.position : book.position }
    private var unit: String { library.unitName(for: bookID) }
    @State private var authorName: String?

    private func content(_ book: Book) -> some View {
        let position = here(book)
        let span = library.section(for: bookID, page: position.page)?.section.pages
        let times = ListeningTime.estimate(book: book, at: position, speed: settings.speedMultiplier, section: span)
        return ZStack {
            ScrollView {
                VStack(spacing: 22) {
                    BookCover(title: book.title, pdfURL: library.pdfURL(for: bookID), width: 190)
                        .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                        .padding(.top, 8)

                    VStack(spacing: 6) {
                        Text(book.title)
                            .font(.system(.title, design: .serif).weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                        if let authorName, !authorName.isEmpty {
                            Text(authorName).font(.body).foregroundStyle(Theme.secondary)
                        }
                        Text(metaLine(book))
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                            .multilineTextAlignment(.center)
                    }

                    if !book.isFullyConverted || conversion.isConverting(bookID) {
                        conversionCard(book)
                    }

                    if book.convertedCount > 0 {
                        progress(book, position: position, bookLeft: times.bookLeft)
                        actions(book, position: position)
                    }

                    tiles(book, position: position)

                    if book.convertedCount > 0 {
                        StorySoFarCard(bookID: bookID)
                        contentsPreview(book, position: position)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .background { CoverBackdrop(bookID: bookID, title: book.title) }
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Notes", systemImage: "bookmark") { notesOpen = true }
                    BookMoreItems(bookID: bookID, open: { moreSheet = $0 },
                                  askReconvert: { confirmReconvert = true }, askDelete: { confirmDelete = true })
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if book.convertedCount > 0 {
                MiniPlayer(book: book, openPlayer: { showPlayer = true }, talk: {
                    chatOpen = ChatOpening(position: here(book), quote: nil)
                })
            }
        }
        .navigationDestination(isPresented: $readAlong) {
            // Closing the book page also closes the reader above it.
            BookView(bookID: bookID, onDeleted: { dismiss() })
        }
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView(bookID: bookID, onReadAlong: { readAlong = true }, onDeleted: { dismiss() })
        }
        .sheet(item: $chatOpen) { opening in
            ChatView(bookID: bookID, position: opening.position, quotedPassage: opening.quote,
                     initialPersona: opening.persona)
        }
        .sheet(isPresented: $showShadowStudy) { ShadowStudyView(bookID: bookID) }
        .sheet(isPresented: $showContents) { ContentsSheet(bookID: bookID) }
        .sheet(isPresented: $notesOpen) { NotesView(bookID: bookID) }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(item: $moreSheet) { which in which.view(bookID: bookID) }
        .bookActionAlerts(bookID: bookID, confirmReconvert: $confirmReconvert, confirmDelete: $confirmDelete) {
            dismiss()
        }
        .alert("Start with a shadow study?", isPresented: $offerShadowStudy) {
            Button("Start") { showShadowStudy = true }
            Button("Not now", role: .cancel) {
                var study = library.shadowStudy(for: bookID) ?? ShadowStudy()
                study.status = .declined
                library.saveShadowStudy(study, for: bookID)
            }
        } message: {
            Text("Go chapter by chapter: read each title, guess what the chapter is about, and get feedback before you read. You can start it later from this page.")
        }
        .onAppear {
            library.markOpened(bookID)
            authorName = library.chat(for: bookID).authorName
            offerShadowStudyIfNew(book)
        }
    }

    @State private var notesOpen = false

    // MARK: Pieces

    private func metaLine(_ book: Book) -> String {
        var parts = [library.kind(of: book).title, "\(book.pageCount) \(book.pageCount == 1 ? unit.lowercased() : unit.lowercased() + "s")"]
        if let shelf = library.shelf(containing: bookID) { parts.append("on \(shelf.name)") }
        if library.isFinished(bookID) { parts.append("finished") }
        return parts.joined(separator: " · ")
    }

    private func conversionCard(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(book.statusLine).font(.headline).foregroundStyle(Theme.ink)
            ProgressView(value: Double(book.convertedCount), total: Double(max(book.pageCount, 1)))
                .tint(Theme.accent)
                .accessibilityHidden(true)
            if let error = conversion.error(for: bookID), !conversion.isConverting(bookID) {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !settings.hasAPIKey {
                Button("Add your Claude API key") { showSettings = true }
                    .buttonStyle(FilledButtonStyle(fill: Theme.accent, label: Theme.onAccent))
            } else if conversion.isConverting(bookID) {
                Button("Pause converting") { conversion.stop() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            } else if conversion.isWaiting(bookID) {
                Text("In line to convert.").font(.footnote).foregroundStyle(Theme.secondary)
            } else if conversion.isRunning {
                Button("Convert after the current book") { conversion.enqueue([bookID]) }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            } else {
                Button(book.convertedCount == 0 ? "Convert pages" : "Continue converting") {
                    conversion.start(bookID: bookID)
                }
                .buttonStyle(FilledButtonStyle(fill: Theme.accent, label: Theme.onAccent))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func progress(_ book: Book, position: ReadingPosition, bookLeft: Double) -> some View {
        let fraction = Double(position.page + 1) / Double(max(book.pageCount, 1))
        let place: String = {
            if library.hasChapters(bookID), let found = library.section(for: bookID, page: position.page) {
                return "\(found.section.title) · page \(position.page + 1)"
            }
            return "\(unit) \(position.page + 1) of \(book.pageCount)"
        }()
        return VStack(spacing: 8) {
            HStack {
                Text(place).lineLimit(2)
                Spacer()
                Text("\(Int((fraction * 100).rounded()))% · about \(ListeningTime.label(bookLeft)) left")
            }
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            ProgressView(value: fraction).tint(Theme.accent)
        }
        .accessibilityElement(children: .combine)
    }

    private func actions(_ book: Book, position: ReadingPosition) -> some View {
        VStack(spacing: 10) {
            Button {
                if !(active && player.isPlaying) { player.play(bookID: bookID, from: position) }
                showPlayer = true
            } label: {
                Label(position == .start ? "Start listening" : "Resume listening", systemImage: "play.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.ground)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.ink, in: Capsule())
            }
            Button { readAlong = true } label: {
                Text("Read from \(unit.lowercased()) \(position.page + 1)")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(Capsule().stroke(Theme.ink.opacity(0.5), lineWidth: 1.5))
            }
        }
    }

    private func tiles(_ book: Book, position: ReadingPosition) -> some View {
        let author = ChatPersona.author.displayName(authorName: authorName)
        return HStack(spacing: 10) {
            tile(title: author == "The author" ? "Talk with the author" : "Talk with \(author)",
                 systemImage: "bubble.left.and.bubble.right") {
                chatOpen = ChatOpening(position: position, quote: nil, persona: .author)
            }
            tile(title: "Talk with Jung", systemImage: "circle.lefthalf.filled") {
                chatOpen = ChatOpening(position: position, quote: nil, persona: .jung)
            }
            tile(title: "Shadow study", systemImage: "list.number") { showShadowStudy = true }
        }
        .disabled(book.convertedCount == 0)
    }

    private func tile(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 92)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func contentsPreview(_ book: Book, position: ReadingPosition) -> some View {
        let sections = library.sections(for: bookID)
        let now = BookSections.index(of: position.page, in: sections) ?? 0
        guard !sections.isEmpty else { return AnyView(EmptyView()) }
        let start = max(0, now - 1)
        let end = min(sections.count - 1, start + 2)
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Contents").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                Spacer()
                Button { showContents = true } label: {
                    Text("All \(library.hasChapters(bookID) ? library.chapterCount(for: bookID) : sections.count)")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            ForEach(start...max(start, end), id: \.self) { index in
                let section = sections[index]
                let isNow = index == now
                let converted = section.pages.contains { book.pages[safe: $0]?.text != nil }
                Button {
                    if converted { player.go(to: ReadingPosition(page: section.pages.lowerBound, chunk: 0), in: bookID) }
                } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(isNow ? Theme.accent : .clear)
                            .frame(width: 4, height: 20)
                        Text(section.title)
                            .foregroundStyle(index < now ? Theme.secondary : Theme.ink)
                            .lineLimit(2)
                        Spacer()
                        Text(rowDetail(book, section: section, index: index, now: now))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(isNow ? Theme.accent : Theme.secondary)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline.opacity(0.35)).frame(height: 1) }
            }
        })
    }

    private func rowDetail(_ book: Book, section: BookSection, index: Int, now: Int) -> String {
        guard section.pages.contains(where: { book.pages[safe: $0]?.text != nil }) else { return "Not converted yet" }
        if index < now { return "Heard" }
        if index == now { return "Now" }
        let words = section.pages.reduce(0) { $0 + (book.pages[safe: $1]?.text.map(ListeningTime.cachedWords) ?? 0) }
        return ListeningTime.label(ListeningTime.seconds(words: words, speed: settings.speedMultiplier))
    }

    /// Offers the shadow study the first time a book is opened, once its chapters can be known.
    private func offerShadowStudyIfNew(_ book: Book) {
        guard library.shadowStudy(for: bookID) == nil else { return }
        // Only books get the offer; letters and other documents don't have chapters to guess.
        guard library.kind(of: book) == .book else { return }
        let ready = library.isEPUB(bookID) ? book.pageCount > 1 : book.convertedCount >= min(5, book.pageCount)
        guard ready else { return }
        library.saveShadowStudy(ShadowStudy(), for: bookID)
        offerShadowStudy = true
    }
}
