import SwiftUI

/// What opens when you tap a cover: the book over its own blurred cover, with Resume and Read, talking with the
/// author or Jung, the shadow study, a spoiler-free recap, and the contents near where you are.
struct BookPageView: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player
    @Environment(OnDeviceQueue.self) private var onDevice
    @Environment(\.claudeAccess) private var claudeAccess

    /// The book the full player is open on (the narrator's audiobook when that's what's playing).
    @State private var playerTarget: PlayerTarget?

    struct PlayerTarget: Identifiable {
        let id: UUID
    }
    @State private var readAlong = false
    @State private var editingDetails = false
    @State private var findingEdition = false
    @State private var goBack: Sitting?
    @State private var chatOpen: ChatOpening?
    @State private var showShadowStudy = false
    @State private var showContents = false
    @State private var moreSheet: PlayerSheet?
    @State private var confirmReconvert = false
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if library.isPaperOnly(bookID) {
            // A book owned only on paper has no file to read or play.
            PrintBookView(bookID: bookID)
        } else if let book = library.book(id: bookID) {
            content(book)
                .environment(\.colorScheme, .dark)
        } else {
            ContentUnavailableView("Book not found", systemImage: "book.closed")
        }
    }

    private var active: Bool { player.isActive(for: bookID) }
    private var isAudio: Bool { library.isAudio(bookID) }
    /// The audiobook paired with this ebook or PDF, if any.
    private var narratorID: UUID? { library.pairedAudio(forText: bookID) }
    /// The paired narrator is what's playing right now.
    private var narratorActive: Bool { narratorID.map { player.isActive(for: $0) } ?? false }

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

                    // Bound: a line the reader left for the next time they read this.
                    let leftNote = library.bound(for: bookID).note
                    if !leftNote.isEmpty, !library.isFinished(bookID) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("From last time").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
                            Text(leftNote).font(.system(.body, design: .serif).italic()).foregroundStyle(Theme.ink)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Spacing.l)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    }

                    if library.isFinished(bookID) {
                        BoundView(bookID: bookID)
                    }

                    // Listen and Read first (0.54.0); conversion and getting other copies come after.
                    if book.convertedCount > 0 {
                        progress(book, position: position, bookLeft: times.bookLeft)
                        actions(book, position: position)
                        // A later visit: only after the player (and its tip) has been seen once.
                        if showWidgetTip {
                            OneTimeTip(tip: .widget)
                        }
                    }

                    if !book.isFullyConverted || conversion.isConverting(bookID) {
                        conversionCard(book)
                    }
                    // Only when some pages were hard to read on the iPhone: that's when Claude helps.
                    if !library.onPhone(for: bookID).unsure.isEmpty, !conversion.isConverting(bookID) {
                        onPhoneCard(book)
                    }
                    // The copy this book is missing, if any: one search, free first (0.54.0).
                    if !library.isPaperOnly(bookID), library.partner(of: bookID) == nil {
                        Button { findingEdition = true } label: {
                            Label(library.isAudio(bookID) ? "Get the ebook" : "Get the audiobook",
                                  systemImage: library.isAudio(bookID) ? "book" : "headphones")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .tint(Theme.ink)
                        .accessibilityHint("Searches Project Gutenberg and LibriVox for a free public-domain copy, and links it to this book.")
                    }

                    if !isAudio {
                        tiles(book, position: position)
                    }

                    if book.convertedCount > 0 {
                        if !isAudio { StorySoFarCard(bookID: bookID) }
                        contentsPreview(book, position: position)
                    }

                    let sittings = library.sittings(for: bookID)
                    if sittings.contains(where: { $0.duration >= 60 }), !library.isFinished(bookID) {
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            Text("Your sittings").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                                .accessibilityAddTraits(.isHeader)
                            StrataView(sittings: sittings,
                                       progress: Double(position.page + 1) / Double(max(book.pageCount, 1)),
                                       moments: library.notes(for: bookID).filter { $0.kind == .moment }.map(\.createdAt)) { sitting in
                                goBack = sitting
                            }
                            .frame(height: 140)
                            Text("Touch and hold, then drag across to find a sitting; let go to go back there.")
                                .font(.footnote).foregroundStyle(Theme.secondary)
                        }
                        .confirmationDialog(goBack.map { "Go back to \(SittingLog.label($0))?" } ?? "",
                                            isPresented: Binding(get: { goBack != nil }, set: { if !$0 { goBack = nil } }),
                                            titleVisibility: .visible, presenting: goBack) { sitting in
                            Button("Go back there") {
                                player.go(to: sitting.to, in: bookID)
                            }
                        }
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
                    Button("Edit details", systemImage: "pencil") { editingDetails = true }
                    BookMoreItems(bookID: bookID, open: { moreSheet = $0 },
                                  askReconvert: { confirmReconvert = true }, askDelete: { confirmDelete = true })
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if narratorActive, let narratorID, let audio = library.book(id: narratorID) {
                MiniPlayer(book: audio, openPlayer: { openPlayer(narratorID) }, talk: {
                    chatOpen = ChatOpening(position: book.position, quote: nil)
                })
            } else if book.convertedCount > 0 {
                MiniPlayer(book: book, openPlayer: { openPlayer(bookID) }, talk: {
                    chatOpen = ChatOpening(position: here(book), quote: nil)
                }, canTalk: !isAudio)
            }
        }
        .navigationDestination(isPresented: $readAlong) {
            // Closing the book page also closes the reader above it.
            BookView(bookID: bookID, onDeleted: { dismiss() })
        }
        .fullScreenCover(item: $playerTarget) { target in
            PlayerView(bookID: target.id, onReadAlong: isAudio ? nil : { readAlong = true }, onDeleted: { dismiss() })
                .claudeAccessGate()
        }
        .sheet(isPresented: $findingEdition) { FindEditionSheet(bookID: bookID).bookSheetStyle(bookID: bookID) }
        .sheet(isPresented: $editingDetails) { EditDetailsSheet(bookID: bookID) }
        .sheet(item: $chatOpen) { opening in
            ChatView(bookID: bookID, position: opening.position, quotedPassage: opening.quote,
                     initialPersona: opening.persona).claudeAccessGate()
        }
        .sheet(isPresented: $showShadowStudy) { ShadowStudyView(bookID: bookID).bookSheetStyle(bookID: bookID).claudeAccessGate() }
        .sheet(isPresented: $showContents) { ContentsSheet(bookID: bookID).bookSheetStyle(bookID: bookID).claudeAccessGate() }
        .sheet(isPresented: $notesOpen) { NotesView(bookID: bookID) }
        .sheet(item: $moreSheet) { which in which.view(bookID: bookID) }
        .bookActionAlerts(bookID: bookID, confirmReconvert: $confirmReconvert, confirmDelete: $confirmDelete) {
            dismiss()
        }
        .onAppear {
            showWidgetTip = settings.hasShownTip(Tip.playerVoice.rawValue)
            library.markOpened(bookID)
            authorName = library.chat(for: bookID).authorName
        }
    }

    @State private var notesOpen = false
    /// Decided once per visit, so the widget tip waits for a visit after the player has been seen.
    @State private var showWidgetTip = false

    // MARK: Pieces

    private func openPlayer(_ id: UUID) {
        playerTarget = PlayerTarget(id: id)
    }

    private func metaLine(_ book: Book) -> String {
        var parts = [isAudio ? "Audiobook" : library.kind(of: book).title,
                     "\(book.pageCount) \(book.pageCount == 1 ? unit.lowercased() : unit.lowercased() + "s")"]
        if let audio = library.audioInfo(for: bookID) { parts.append(AudioChapters.durationLabel(audio.duration)) }
        if narratorID != nil { parts.append("with the narrator") }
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
            if conversion.isConverting(bookID) {
                Button("Pause converting") { conversion.remove(bookID: bookID) }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            } else if conversion.isWaiting(bookID) {
                Text("In line to convert.").font(.footnote).foregroundStyle(Theme.secondary)
            } else if conversion.isRunning {
                Button("Convert after the current book") { claudeAccess(.convert([bookID], now: false)) }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            } else if onDevice.isReading(bookID) {
                Label("Reading pages on your iPhone, free…", systemImage: "iphone")
                    .font(.subheadline).foregroundStyle(Theme.ink)
                Button("Stop") { onDevice.stop(bookID: bookID) }.buttonStyle(.tolstoyQuiet)
            } else {
                if !library.isEPUB(bookID) {
                    Button("Read on iPhone, free") { onDevice.read(bookID: bookID) }
                        .buttonStyle(.tolstoyPrimary)
                }
                Button(book.convertedCount == 0 ? "Convert with Claude" : "Continue with Claude") {
                    claudeAccess(.convert([bookID], now: true))
                }
                .buttonStyle(.tolstoySecondary)
                if !library.isEPUB(bookID) {
                    Text("Your iPhone reads clean, modern pages well. Claude is more accurate for old type, columns and footnotes.")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// After reading on the iPhone: how it went, and the Claude upgrade for the hard pages or the whole book.
    private func onPhoneCard(_ book: Book) -> some View {
        let record = library.onPhone(for: bookID)
        let unsure = record.unsure.filter { record.read.contains($0) }
        return VStack(alignment: .leading, spacing: 10) {
            Label("\(Plural.count(record.read.count, "page", "pages")) read on your iPhone, free", systemImage: "iphone")
                .font(.headline).foregroundStyle(Theme.ink)
            if !unsure.isEmpty {
                Text("\(Plural.count(unsure.count, "page was", "pages were")) hard to read.")
                    .font(.subheadline).foregroundStyle(Theme.ink)
                Button("Convert \(Plural.count(unsure.count, "hard page", "hard pages")) with Claude · about \(ConvertCost.label(ConvertCost.estimate(pages: unsure.count, model: settings.model)))") {
                    claudeAccess(.use(.convertPage) { conversion.startPagesAgain(bookID: bookID, pages: Set(unsure)) })
                }
                .buttonStyle(.tolstoyPrimary)
            }
            Button("Convert the whole book with Claude") {
                onDevice.stop(bookID: bookID)
                claudeAccess(.convert([bookID], now: true, again: true))
            }
                .buttonStyle(.tolstoySecondary)
            Text("Claude is more accurate for old type, columns, footnotes and pictures. Each page keeps the iPhone's text until Claude's arrives.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func progress(_ book: Book, position: ReadingPosition, bookLeft: Double) -> some View {
        let audio = library.audioInfo(for: bookID)
        let heard = active ? player.audioSeconds : (audio?.seconds ?? 0)
        let fraction = audio.map { heard / max($0.duration, 1) } ?? Double(position.page + 1) / Double(max(book.pageCount, 1))
        let bookLeft = audio.map { max(0, $0.duration - heard) / max(settings.speedMultiplier, 0.1) } ?? bookLeft
        let place: String = {
            if audio != nil, let found = library.section(for: bookID, page: position.page) { return found.section.title }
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
            if let narratorID {
                // Paired: the narrator first, from the same chapter as the ebook's place.
                Button {
                    if !(narratorActive && player.isPlaying), let start = library.narratorStart(forText: bookID) {
                        player.playNarrator(bookID: start.audioID, atSeconds: start.seconds)
                    }
                    openPlayer(narratorID)
                } label: {
                    Label("Listen to the narrator", systemImage: "headphones")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.ground)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Theme.ink, in: Capsule())
                }
            }
            // A book with its narrator has no Apple-voice button: the narrator always reads it.
            if narratorID == nil {
                Button {
                    if !(active && player.isPlaying) { player.play(bookID: bookID, from: position) }
                    openPlayer(bookID)
                } label: {
                    Label(position == .start ? "Start listening" : "Resume listening", systemImage: "play.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.ground)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Theme.ink, in: Capsule())
                }
            }
            if !isAudio {
                Button { readAlong = true } label: {
                    Text("Read from \(unit.lowercased()) \(position.page + 1)")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(Capsule().stroke(Theme.ink.opacity(0.5), lineWidth: 1.5))
                }
            }
        }
    }

    /// One Ask on the page. The deeper conversations sit together under Go deeper, and only for books (not documents).
    private func tiles(_ book: Book, position: ReadingPosition) -> some View {
        let author = ChatPersona.author.displayName(authorName: authorName)
        return HStack(spacing: 10) {
            tile(title: author == "The author" ? "Ask the author" : "Ask \(author)",
                 systemImage: "bubble.left.and.bubble.right") {
                chatOpen = ChatOpening(position: position, quote: nil, persona: .author)
            }
            if library.kind(of: book) == .book {
                Menu {
                    Button("Ask Jung about this book", systemImage: "circle.lefthalf.filled") {
                        chatOpen = ChatOpening(position: position, quote: nil, persona: .jung)
                    }
                    Button("Shadow study", systemImage: "list.number") { showShadowStudy = true }
                } label: {
                    tileLabel(title: "Go deeper", systemImage: "sparkles")
                }
                .accessibilityHint("Ask Jung, or a shadow study.")
            }
        }
        .disabled(book.convertedCount == 0)
    }

    private func tileLabel(title: String, systemImage: String) -> some View {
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
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func tile(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { tileLabel(title: title, systemImage: systemImage) }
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
}
