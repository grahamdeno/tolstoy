import PDFKit
import SwiftUI

struct BookView: View {
    let bookID: UUID
    /// Closes the screens behind the reader after the book is deleted from the player.
    var onDeleted: (() -> Void)?

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.claudeAccess) private var claudeAccess
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.legibilityWeight) private var legibilityWeight

    @ScaledMetric(relativeTo: .body) private var baseSize: CGFloat = 19

    @State private var showReading = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var viewing: FigureViewing?
    @State private var chatOpen: ChatOpening?
    /// 0.69.6: paragraphs open for selecting exact words to copy or share.
    @State private var selecting: TextSelection?
    @State private var showShadowStudy = false
    @State private var showPlayer = false
    @State private var readingSince: Date?
    @State private var pendingPlace: ReadingPosition?
    @State private var placeTask: Task<Void, Never>?
    @State private var showPrinted = false
    /// 0.65.0: the bars show after a tap on the page and go again on the next tap or when you scroll.
    @State private var chrome = false
    @State private var showContents = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if let book = library.book(id: bookID) {
            content(book)
        } else {
            ContentUnavailableView("Book not found", systemImage: "book.closed")
                .background(Theme.ground.ignoresSafeArea())
        }
    }

    private var theme: ReaderTheme {
        settings.resolvedTheme(for: colorScheme)
    }

    private var style: ReaderStyle {
        ReaderStyle(
            theme: theme,
            fontSize: baseSize * settings.readerTextSize.multiplier,
            lineSpacing: baseSize * settings.readerTextSize.multiplier * settings.readerLeading.fraction,
            weight: legibilityWeight == .bold ? .semibold : .regular
        )
    }

    private func content(_ book: Book) -> some View {
        let runs = PageRun.runs(in: book.pages, givingUpAfter: ConversionQueue.maxFailuresPerPage)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    conversionSection(book)
                    if book.convertedCount > 0 {
                        OneTimeTip(tip: .readerHold).padding(.vertical, 10)
                    }
                    ForEach(runs, id: \.self) { run in
                        runView(book: book, run: run)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 22)
                .padding(.bottom, 28)
            }
            .background(theme.paper.color.ignoresSafeArea())
            .onScrollPhaseChange { _, phase in
                if phase == .interacting, chrome { withAnimation(.easeOut(duration: 0.2)) { chrome = false } }
            }
            .onAppear {
                library.markOpened(bookID)
                // 0.69.6 (Graham, 2026-12-20): Read along from a playing book opens on the sentence being read, not
                // the last saved place (which lags the voice and was sometimes the start). Scrolled again a moment
                // later, once the lazily laid-out text exists that far down.
                let live = player.isActive(for: bookID) && player.isPlaying
                let start = live ? player.position : book.position
                let anchor: UnitPoint = (live || narrating) ? .center : .top
                proxy.scrollTo(scrollTarget(start, book: book), anchor: anchor)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    let again = (player.isActive(for: bookID) && player.isPlaying) ? player.position
                        : (library.book(id: bookID)?.position ?? start)
                    proxy.scrollTo(scrollTarget(again, book: book), anchor: anchor)
                }
            }
            // Reading by eye keeps your place (0.54.0): the top paragraph on screen, saved a moment after you stop.
            .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.6) { ids in
                guard !(player.isListening(to: bookID) && player.isPlaying),
                      let first = ids.first, let place = Self.place(fromAnchor: first) else { return }
                notePlace(place)
            }
            .onChange(of: player.position) { _, newValue in
                guard player.isActive(for: bookID), player.isPlaying else { return }
                let target = scrollTarget(newValue, book: book)
                if reduceMotion {
                    proxy.scrollTo(target, anchor: .center)
                } else {
                    withAnimation { proxy.scrollTo(target, anchor: .center) }
                }
            }
            // The narrator of this ebook (0.53.0): the ebook's place follows it every few seconds; follow that.
            .onChange(of: book.position) { _, newValue in
                guard narrating, player.isPlaying else { return }
                let target = scrollTarget(newValue, book: book)
                if reduceMotion {
                    proxy.scrollTo(target, anchor: .center)
                } else {
                    withAnimation { proxy.scrollTo(target, anchor: .center) }
                }
            }
        }
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.paper.color, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(theme == .ink || theme == .matteNight ? .dark : .light, for: .navigationBar)
        // 0.65.0: nothing over the text while reading; the tab bar never shows in the reader.
        .toolbar(chrome ? .visible : .hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .animation(.easeOut(duration: 0.2), value: chrome)
        .fullScreenCover(isPresented: $showPrinted) { PalimpsestView(bookID: bookID).claudeAccessGate() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showReading = true
                } label: {
                    Label("Reading", systemImage: "textformat.size")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !library.isEPUB(bookID), library.audioInfo(for: bookID) == nil {
                        Button("The printed pages", systemImage: "doc.viewfinder") { showPrinted = true }
                    }
                    if book.convertedCount > 0 {
                        ShareLink(item: BookTextExport(book: book), subject: Text(book.title),
                                  preview: SharePreview(book.title)) {
                            Label("Share text", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button {
                        renaming = true
                    } label: {
                        Label("Edit details", systemImage: "pencil")
                    }
                    Button {
                        showShadowStudy = true
                    } label: {
                        Label("Guess the chapters", systemImage: "list.number")
                    }
                    if book.convertedCount > 0 && !library.isEPUB(bookID) {
                        Button {
                            claudeAccess(.convert([bookID], now: true, again: true))
                        } label: {
                            Label("Convert again with pictures", systemImage: "photo.on.rectangle")
                        }
                        .disabled(conversion.isConverting(bookID) || conversion.isWaiting(bookID) || library.isReconverting(bookID))
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if book.convertedCount > 0 {
                if chrome {
                    readerBar(book).transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    quietFooter(book).transition(.opacity)
                }
            }
        }
        .sheet(isPresented: $showContents) { ContentsSheet(bookID: bookID).claudeAccessGate() }
        .fullScreenCover(isPresented: $showPlayer) { PlayerView(bookID: narratorBook?.id ?? bookID, onDeleted: onDeleted).claudeAccessGate() }
        .onAppear { startReadingClock() }
        .onDisappear { commitPlace(); logReading() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { startReadingClock() } else { logReading() }
        }
        .onChange(of: player.isPlaying) { _, _ in
            // Time spent listening counts as listening; restart the reading clock whenever playback starts or stops.
            logReading()
            startReadingClock()
        }
        .sheet(item: $selecting) { SelectTextSheet(selection: $0) }
        .sheet(item: $chatOpen) { opening in
            ChatView(bookID: bookID, position: opening.position, quotedPassage: opening.quote).claudeAccessGate()
        }
        .sheet(isPresented: $showShadowStudy) { ShadowStudyView(bookID: bookID).claudeAccessGate() }
        .sheet(isPresented: $showReading) { ReadingControls() }
        .sheet(item: $viewing) { item in
            FigureViewer(
                imageURL: library.figureURL(bookID: bookID, figureID: item.figureID),
                pdfURL: library.pdfURL(for: bookID),
                pageIndex: item.pageIndex,
                caption: item.caption
            )
        }
        .sheet(isPresented: $renaming) { EditDetailsSheet(bookID: bookID) }
    }

    @ViewBuilder
    private func conversionSection(_ book: Book) -> some View {
        if !book.isFullyConverted || conversion.error(for: bookID) != nil || library.isReconverting(bookID) {
            VStack(alignment: .leading, spacing: 12) {
                Text(statusLine(book))
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(theme.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                ProgressView(value: Double(progressCount(book)), total: Double(max(book.pageCount, 1)))
                    .tint(theme.accent.color)
                    .accessibilityHidden(true)

                if let error = conversion.error(for: bookID), !conversion.isConverting(bookID) {
                    if book.isFullyConverted && !library.isReconverting(bookID) {
                        Button("Dismiss") { conversion.clearError() }
                            .frame(minHeight: 44)
                    }
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(theme.warning.color)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if conversion.isConverting(bookID) {
                    Button("Pause converting") { conversion.remove(bookID: bookID) }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .tint(theme.accent.color)
                        .frame(minHeight: 44)
                    Text("Keep Tolstoy open, or keep listening, while it converts. You can read or listen to finished pages now.")
                        .font(.footnote)
                        .foregroundStyle(theme.secondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                } else if conversion.isWaiting(bookID) {
                    Text("In line to convert. It starts when the books ahead of it finish.")
                        .font(.footnote)
                        .foregroundStyle(theme.secondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                } else if conversion.isRunning && (!book.isFullyConverted || library.isReconverting(bookID)) {
                    Button("Convert after the current book") {
                        claudeAccess(.convert([bookID], now: false))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(theme.accent.color)
                    .frame(minHeight: 44)
                } else if !book.isFullyConverted || library.isReconverting(bookID) {
                    Button(book.convertedCount == 0 ? "Convert pages" : "Continue converting") {
                        claudeAccess(.convert([bookID], now: true))
                    }
                    .buttonStyle(FilledButtonStyle(fill: theme.accent.color, label: theme.paper.color))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface.color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.top, 12)
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private func runView(book: Book, run: PageRun) -> some View {
        switch run {
        case .converted(let page):
            convertedPage(book: book, page: page)
        case .waiting(let range):
            Text(waitingLabel(range))
                .font(.system(.body, design: .serif))
                .foregroundStyle(theme.secondary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 18)
                .id(anchorID(ReadingPosition(page: range.lowerBound, chunk: 0)))
        case .failed(let page):
            Label("Page \(page.index + 1) couldn't be converted.", systemImage: "exclamationmark.circle")
                .font(.system(.body, design: .serif))
                .foregroundStyle(theme.warning.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 18)
                .id(anchorID(ReadingPosition(page: page.index, chunk: 0)))
        }
    }

    @ViewBuilder
    private func convertedPage(book: Book, page: PageText) -> some View {
        // A small page number in the margin, so the text runs on across pages like a book.
        Text("\(page.index + 1)")
            .font(.system(.caption2, design: .serif).monospacedDigit())
            .foregroundStyle(theme.secondary.color)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.top, 4)
            .padding(.trailing, -14)
            .accessibilityLabel("\(library.unitName(for: bookID)) \(page.index + 1)")
            .accessibilityAddTraits(.isHeader)

        if let text = page.text {
            let chunks = TextChunker.chunks(from: text)
            if chunks.isEmpty {
                Text("Blank page")
                    .font(.system(.subheadline, design: .serif))
                    .foregroundStyle(theme.secondary.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .id(anchorID(ReadingPosition(page: page.index, chunk: 0)))
            } else {
                // Only pages around the ebook's synced place follow the narrator, so few rows redraw.
                let near = abs(page.index - (library.book(id: bookID)?.position.page ?? -10)) <= 1
                let followAudio = narrating && near ? library.pairedAudio(forText: bookID) : nil
                let marks = startsChapter(page.index)
                    ? Rubrication.marks(for: chunks, isFigure: { FigureMarkup.token(in: $0) != nil }) : [:]
                ForEach(Array(chunks.enumerated()), id: \.offset) { offset, chunk in
                    let here = ReadingPosition(page: page.index, chunk: offset)
                    if let figure = FigureMarkup.token(in: chunk) {
                        FigureRow(
                            imageURL: library.figureURL(bookID: bookID, figureID: figure.id),
                            caption: figure.caption,
                            isCurrent: isCurrent(here),
                            style: style
                        ) {
                            viewing = FigureViewing(figureID: figure.id, caption: figure.caption, pageIndex: page.index)
                        }
                        .id(anchorID(here))
                    } else {
                        ParagraphRow(
                            text: chunk,
                            isCurrent: isCurrent(here),
                            isHighlighted: library.highlight(bookID: bookID, at: here, text: chunk) != nil,
                            bookTitle: book.title,
                            rubric: marks[offset] ?? .none,
                            follow: followAudio.map { NarratorFollow(audioID: $0, page: page.index, chunk: offset, chunks: chunks) },
                            style: style,
                            listen: { player.play(bookID: bookID, from: here) },
                            listenFromWord: { offset in player.play(bookID: bookID, from: here, atCharacter: offset) },
                            ask: { chatOpen = ChatOpening(position: here, quote: chunk) },
                            select: {
                                // 0.69.6: this paragraph with two either side, so a selection can run across them.
                                let around = chunks.indices.filter { abs($0 - offset) <= 2 }
                                    .map { chunks[$0] }.filter { FigureMarkup.token(in: $0) == nil }
                                selecting = TextSelection(paragraphs: around, focus: chunk, title: book.title,
                                                          author: library.author(of: bookID))
                            },
                            highlight: {
                                library.toggleHighlight(bookID: bookID, at: here, text: chunk)
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                            },
                            plainTap: { chrome.toggle() }
                        )
                        .id(anchorID(here))
                    }
                }
            }
        }
    }

    /// The first page of a real chapter (not "Page n"): its heading and first paragraph are rubricated (0.70.0).
    private func startsChapter(_ page: Int) -> Bool {
        guard library.sectionWord(for: bookID) == "chapter" else { return false }
        return library.sections(for: bookID).contains {
            $0.pages.lowerBound == page && $0.title != BookSections.openingTitle
        }
    }

    private func statusLine(_ book: Book) -> String {
        if let next = library.reconvertProgress[bookID] {
            return "Converting again with pictures: \(next) of \(book.pageCount) pages done"
        }
        return book.statusLine
    }

    private func progressCount(_ book: Book) -> Int {
        library.reconvertProgress[bookID] ?? book.convertedCount
    }

    /// Time on the page counts as reading only when the book isn't also playing (that counts as listening).
    /// Ribbons: pulling the reader's ribbon down saves this place as a moment.
    // MARK: Bars (0.65.0)

    private var listeningHere: Bool { (player.isActive(for: bookID) || narrating) && player.bookID != nil }

    private func footerLine(_ book: Book) -> (String, String?) {
        let here = currentPosition(book)
        let section = library.section(for: bookID, page: here.page)
        let place = library.isEPUB(bookID)
            ? (section?.section.title ?? "\(Int((Double(here.page + 1) / Double(max(book.pageCount, 1)) * 100).rounded()))%")
            : "page \(here.page + 1) of \(book.pageCount)"
        let times = ListeningTime.estimate(book: book, at: here, speed: settings.speedMultiplier, section: section?.section.pages)
        let left = times.unitLeft >= 60 ? "\(ListeningTime.short(times.unitLeft)) left in \(section == nil ? library.unitName(for: bookID) : "chapter")" : nil
        return (place, left)
    }

    /// While reading: one quiet line and a hairline of progress, with Pause (or Play) always one tap away
    /// (0.69.3). Tap the line for the bars.
    /// The controls that are always there (0.73.0, Graham, 2026-12-20: "hard to use and small"): where you are and
    /// how long is left, a thicker progress bar, and back 30 seconds, a large Play or Pause, forward 30 seconds and
    /// More (the full bar). Tapping the page still shows or hides the rest.
    private func quietFooter(_ book: Book) -> some View {
        let here = currentPosition(book)
        let playingHere = listeningHere && player.isPlaying
        return VStack(spacing: 6) {
            quietLine(book)
            HStack {
                footerSkip(-SpeechPlayer.remoteSkip)
                Spacer()
                Button {
                    Haptics.tap()
                    if listeningHere { player.toggle(bookID: player.bookID ?? bookID) }
                    else { player.play(bookID: bookID, from: here) }
                } label: {
                    Image(systemName: playingHere ? "pause.fill" : "play.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(theme.paper.color)
                        .frame(width: 64, height: 64)
                        .background(Circle().fill(theme.accent.color))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playingHere ? "Pause" : "Listen from here")
                Spacer()
                footerSkip(SpeechPlayer.remoteSkip)
                Spacer()
                Button { withAnimation(.snappy) { chrome = true } } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "ellipsis").font(.title3.weight(.semibold))
                        Text("More").font(.caption2)
                    }
                    .foregroundStyle(theme.ink.color.opacity(0.8))
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More controls")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 4)
        }
        .background(theme.paper.color.overlay(alignment: .top) { Rectangle().fill(theme.ink.color.opacity(0.08)).frame(height: 1) })
    }

    /// Back or forward 30 seconds while this book is being read aloud.
    private func footerSkip(_ seconds: Double) -> some View {
        Button {
            Haptics.tap()
            player.skip(seconds: seconds)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: seconds < 0 ? "gobackward.30" : "goforward.30").font(.title2)
                Text("30 s").font(.caption2)
            }
            .foregroundStyle(theme.ink.color.opacity(listeningHere ? 0.85 : 0.3))
            .frame(width: 56, height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!listeningHere)
        .accessibilityLabel(seconds < 0 ? "Back 30 seconds" : "Forward 30 seconds")
    }

    private func quietLine(_ book: Book) -> some View {
        let (place, left) = footerLine(book)
        let here = currentPosition(book)
        let fraction = Double(here.page + 1) / Double(max(book.pageCount, 1))
        return Button { chrome = true } label: {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    if listeningHere && player.isPlaying {
                        Circle().fill(theme.accent.color).frame(width: 7, height: 7).accessibilityHidden(true)
                        Text("Reading aloud · \(place)")
                    } else {
                        Text(place.prefix(1).uppercased() + place.dropFirst())
                    }
                    Spacer()
                    if let left { Text(left) }
                }
                .font(.subheadline)
                .foregroundStyle(theme.ink.color.opacity(0.7))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.ink.color.opacity(0.1))
                        Capsule().fill(theme.gold.color).frame(width: max(6, geo.size.width * fraction))
                    }
                }
                .frame(height: 6)
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(place)\(left.map { ", " + $0 } ?? ""). Show the reader's controls")
    }

    /// After a tap: progress, then Save, Back, Play or Pause, Chapters and Talk in one bar.
    private func readerBar(_ book: Book) -> some View {
        let (place, left) = footerLine(book)
        let here = currentPosition(book)
        let fraction = Double(here.page + 1) / Double(max(book.pageCount, 1))
        let playingHere = listeningHere && player.isPlaying
        let ink = theme.ink.color
        return VStack(spacing: 8) {
            Button { showPlayer = true } label: {
                VStack(spacing: 2) {
                    MoodWave(scores: MoodWave.evenWave, played: fraction, thumb: false, plain: theme.accent.color)
                        .frame(height: 30)
                    HStack {
                        Text(place.prefix(1).uppercased() + place.dropFirst())
                        Spacer()
                        if let left { Text(left) }
                    }
                    .font(.caption2).foregroundStyle(ink.opacity(0.65))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open the player. \(place)")
            HStack {
                barButton("Bookmark", "bookmark") { saveBookmark(book) }
                barButton("Back", "gobackward") { if listeningHere { player.skipParagraphs(-1) } }
                    .disabled(!listeningHere)
                Button {
                    Haptics.tap()
                    if listeningHere { player.toggle(bookID: player.bookID ?? bookID) }
                    else { player.play(bookID: bookID, from: here) }
                } label: {
                    Image(systemName: playingHere ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .foregroundStyle(theme.paper.color)
                        .frame(width: 56, height: 56)
                        .background(ink, in: Circle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(playingHere ? "Pause" : "Listen from here")
                barButton("Chapters", "list.bullet") { showContents = true }
                barButton("Talk", "bubble.left") { chatOpen = ChatOpening(position: here, quote: nil) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(theme.paper.color.opacity(0.97), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(Look.shared.paper ? 0 : 0.14), radius: 16, y: 4)
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    private func barButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.body)
                Text(title).font(.caption2)
            }
            .foregroundStyle(theme.ink.color.opacity(0.85))
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    private func saveBookmark(_ book: Book) {
        let here = currentPosition(book)
        library.addNote(ReadingNote(kind: .moment, position: here, text: library.passage(bookID: bookID, at: here) ?? ""), to: bookID)
        Haptics.tap(.heavy)
        UIAccessibility.post(notification: .announcement, argument: "Bookmark saved")
    }

    private func logReading() {
        defer { readingSince = nil }
        guard let since = readingSince else { return }
        let end = min(Date(), since.addingTimeInterval(2 * 3600))
        library.logReading(seconds: end.timeIntervalSince(since))
        if let book = library.book(id: bookID) { library.recordSitting(bookID: bookID, start: since, end: end, at: book.position) }
    }

    private func startReadingClock() {
        readingSince = (player.isListening(to: bookID) && player.isPlaying) ? nil : Date()
    }

    /// The spot being listened to, or the saved reading position.
    private func currentPosition(_ book: Book) -> ReadingPosition {
        player.isActive(for: bookID) ? player.position : book.position
    }

    /// True while this ebook's narrator is the one loaded in the player.
    private var narrating: Bool {
        guard let audio = library.pairedAudio(forText: bookID) else { return false }
        return player.bookID == audio
    }

    /// The narrator's audiobook, when it's the one loaded: the mini player shows and opens it.
    private var narratorBook: Book? {
        narrating ? library.pairedAudio(forText: bookID).flatMap { library.book(id: $0) } : nil
    }

    private func waitingLabel(_ range: ClosedRange<Int>) -> String {
        if range.count == 1 {
            return "Page \(range.lowerBound + 1) isn't converted yet."
        }
        return "Pages \(range.lowerBound + 1)–\(range.upperBound + 1) aren't converted yet."
    }

    private func isCurrent(_ position: ReadingPosition) -> Bool {
        if player.isActive(for: bookID) { return player.position == position }
        // Following the narrator: about where it is (the ebook's place, synced every few seconds).
        return narrating && player.isPlaying && library.book(id: bookID)?.position == position
    }

    /// "12-3" back to page 12, paragraph 3.
    static func place(fromAnchor id: String) -> ReadingPosition? {
        let parts = id.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return ReadingPosition(page: parts[0], chunk: parts[1])
    }

    private func notePlace(_ place: ReadingPosition) {
        pendingPlace = place
        placeTask?.cancel()
        placeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            commitPlace()
        }
    }

    private func commitPlace() {
        guard let place = pendingPlace else { return }
        pendingPlace = nil
        if library.book(id: bookID)?.position != place { library.setPosition(bookID: bookID, position: place) }
    }

    private func anchorID(_ position: ReadingPosition) -> String {
        "\(position.page)-\(position.chunk)"
    }

    private func scrollTarget(_ position: ReadingPosition, book: Book) -> String {
        guard book.pages.indices.contains(position.page) else { return anchorID(position) }
        let page = book.pages[position.page]
        if page.text != nil { return anchorID(position) }
        let runs = PageRun.runs(in: book.pages, givingUpAfter: ConversionQueue.maxFailuresPerPage)
        for run in runs {
            switch run {
            case .waiting(let range) where range.contains(position.page):
                return anchorID(ReadingPosition(page: range.lowerBound, chunk: 0))
            case .failed(let failed) where failed.index == position.page:
                return anchorID(ReadingPosition(page: failed.index, chunk: 0))
            default:
                break
            }
        }
        return anchorID(position)
    }
}

private struct ReaderStyle {
    var theme: ReaderTheme
    var fontSize: CGFloat
    var lineSpacing: CGFloat
    var weight: Font.Weight
}

private struct ParagraphRow: View {
    let text: String
    let isCurrent: Bool
    var isHighlighted = false
    var bookTitle = ""
    /// Rubrication at a chapter's start (0.70.0): its heading, or the paragraph with the raised initial.
    var rubric: Rubric = .none
    /// While the narrator reads this book's audiobook: what's needed to light the word being spoken (0.71.0).
    var follow: NarratorFollow? = nil
    let style: ReaderStyle
    let listen: () -> Void
    /// Double-tap a word: listen from that word (a character offset into `text`).
    var listenFromWord: (Int) -> Void = { _ in }
    var ask: () -> Void = {}
    var select: () -> Void = {}
    var highlight: () -> Void = {}
    /// 0.65.0: a tap while nothing is playing shows or hides the reader's bars.
    var plainTap: () -> Void = {}

    @Environment(SpeechPlayer.self) private var player
    @Environment(Library.self) private var library
    @Environment(NarrationSync.self) private var narration
    @State private var width: CGFloat = 0
    @State private var taps = 0

    /// The word being spoken, for read-along. Read here, not by the page, so only this row redraws word by word.
    private var spokenRange: NSRange? {
        guard isCurrent, player.spokenText == text else { return nil }
        return player.spokenRange
    }

    /// The touch-and-hold menu, kept apart so the row's body stays quick to compile (0.69.6).
    @ViewBuilder private var menu: some View {
            Button(action: listen) {
                Label("Listen from here", systemImage: "play.fill")
            }
            Button(action: highlight) {
                Label(isHighlighted ? "Remove highlight" : "Highlight", systemImage: "highlighter")
            }
            Button(action: ask) {
                Label("Talk about this passage", systemImage: "bubble.left.and.bubble.right")
            }
            // 0.69.6 (Graham, 2026-12-20): copy, share or pick out exactly the words wanted.
            Button {
                UIPasteboard.general.string = text
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            ShareLink(item: bookTitle.isEmpty ? text : "\u{201C}\(text)\u{201D}\n\n\(bookTitle)") {
                Label("Share text", systemImage: "square.and.arrow.up")
            }
            Button(action: select) {
                Label("Select text", systemImage: "selection.pin.in.out")
            }
            ShareLink(item: QuoteCardImage(text: text, bookTitle: bookTitle),
                      preview: SharePreview("Quote card", image: Image(systemName: "quote.opening"))) {
                Label("Share as a quote card", systemImage: "square.and.arrow.up")
            }
    }

    /// The paragraph as it's drawn: text, current-sentence mark, highlight and listening bar. Kept apart from the
    /// gestures so each part compiles quickly (0.69.6).
    /// The word the narrator is on, when this paragraph holds it.
    private func narratorRange(_ follow: NarratorFollow) -> NSRange? {
        guard let info = library.audioInfo(for: follow.audioID) else { return nil }
        let time = player.narratorTime
        guard let hit = narration.map(audioID: follow.audioID, chapter: info.chapter(at: time))?.word(at: time),
              hit.page == follow.page else { return nil }
        return NarratorFollow.range(in: follow.chunks, chunk: follow.chunk, word: hit.word)
    }

    @ViewBuilder
    private func styledText(_ marked: NSRange?) -> some View {
        if case .headed(let n) = rubric, n <= (text as NSString).length {
            VStack(spacing: 12) {
                Text((text as NSString).substring(to: n - 1))
                    .font(.system(size: style.fontSize * 1.3, weight: .semibold, design: .serif))
                    .foregroundStyle(style.theme.accent.color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                bodyText((text as NSString).substring(from: n), marked: marked.flatMap { $0.location >= n ? NSRange(location: $0.location - n, length: $0.length) : nil }, initial: true)
            }
        } else {
            bodyText(text, marked: marked, initial: rubric == .initial)
        }
    }

    private func bodyText(_ text: String, marked: NSRange?, initial: Bool) -> some View {
        Text(ReadAlong.rubricated(text, current: marked, red: style.theme.accent.color, gold: style.theme.gold.color,
                                  initialSize: initial ? style.fontSize * 2.4 : nil))
            .font(textFont)
            .lineSpacing(style.lineSpacing)
            .foregroundStyle(rubric == .heading ? style.theme.accent.color : style.theme.ink.color)
            .multilineTextAlignment(rubric == .heading ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: rubric == .heading ? .center : .leading)
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 10)
            .background(currentBackground)
            .overlay(alignment: .trailing) { highlightMark }
            .overlay(alignment: .leading) { listeningBar }
    }

    private var textFont: Font {
        rubric == .heading
            ? .system(size: style.fontSize * 1.3, weight: .semibold, design: .serif)
            : .system(size: style.fontSize, weight: style.weight, design: .serif)
    }

    /// 0.70.0: no coloured box behind the paragraph being read; the gold bar and the rubricated sentence show it.
    private var currentBackground: some View {
        Color.clear
    }

    @ViewBuilder private var highlightMark: some View {
        if isHighlighted {
            Image(systemName: "highlighter")
                .font(.caption)
                .foregroundStyle(style.theme.accent.color)
                .padding(.trailing, 2)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 6)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var listeningBar: some View {
        if isCurrent {
            RoundedRectangle(cornerRadius: 2)
                .fill(style.theme.gold.color)
                .frame(width: 3)
                .padding(.vertical, 8)
                .accessibilityHidden(true)
        }
    }

    /// Double-tap a word: listen from it (inside the text's padding), or from the paragraph's start.
    private func doubleTapped(at location: CGPoint) {
        let point = CGPoint(x: location.x - 12, y: location.y - 10)
        let offset = WordHit.characterIndex(in: text, at: point, width: width - 16,
                                            fontSize: style.fontSize, weight: style.weight, lineSpacing: style.lineSpacing)
        taps += 1
        if let offset { listenFromWord(offset) } else { listen() }
    }

    private var spokenLabel: String {
        (isCurrent ? "Listening. " : "") + (isHighlighted ? "Highlighted. " : "") + text
    }

    private var highlightName: String { isHighlighted ? "Remove highlight" : "Highlight" }

    var body: some View {
        if let follow, player.isPlaying {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                gestures(styledText(narratorRange(follow)))
            }
        } else {
            gestures(styledText(spokenRange))
        }
    }

    private func gestures(_ content: some View) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentShape(Rectangle())
            .sensoryFeedback(.selection, trigger: taps)
            // 0.69.3 (Graham, 2026-12-16): a single tap only shows or hides the controls, playing or not. It used to
            // move the voice to the tapped word while playing, so reaching for the controls to pause lost his place.
            // Moving the voice is deliberate: double-tap a word, or touch and hold for Listen from here.
            .onTapGesture(count: 2, perform: doubleTapped)
            .onTapGesture { plainTap() }
            .contextMenu { menu }
            // VoiceOver, Switch Control and Voice Control activate at the row's centre; listen from the paragraph's start.
            .accessibilityAction { listen() }
            .accessibilityAction(named: "Talk about this passage", ask)
            .accessibilityAction(named: "Select text", select)
            .accessibilityAction(named: highlightName, highlight)
            .accessibilityLabel(spokenLabel)
            .accessibilityAction(named: "Listen from here", listen)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .accessibilityAddTraits(rubric == .heading ? .isHeader : [])
    }
}

struct FigureViewing: Identifiable {
    let figureID: String
    let caption: String
    let pageIndex: Int
    var id: String { figureID }
}

private struct FigureRow: View {
    let imageURL: URL
    let caption: String
    let isCurrent: Bool
    let style: ReaderStyle
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = UIImage(contentsOfFile: imageURL.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                Label("Picture unavailable", systemImage: "photo")
                    .font(.footnote)
                    .foregroundStyle(style.theme.secondary.color)
            }
            if !caption.isEmpty {
                Text(caption)
                    .font(.system(size: style.fontSize * 0.82, weight: style.weight, design: .serif))
                    .italic()
                    .foregroundStyle(style.theme.secondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isCurrent ? style.theme.highlight.color : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption.isEmpty ? "Picture" : "Picture: \(caption)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the picture full size")
        .accessibilityAction(named: "Open picture", open)
        .padding(.vertical, 8)
    }
}

/// Full-size picture, pinch to zoom, with a switch to the whole original page in case the crop is off.
struct FigureViewer: View {
    let imageURL: URL
    let pdfURL: URL
    let pageIndex: Int
    let caption: String

    @Environment(\.dismiss) private var dismiss
    @State private var showWholePage = false
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var pageImage: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ScrollView([.horizontal, .vertical]) {
                    if let image = shownImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: UIScreen.main.bounds.width * scale)
                            .gesture(
                                MagnifyGesture()
                                    .onChanged { value in scale = min(max(baseScale * value.magnification, 1), 4) }
                                    .onEnded { _ in baseScale = scale }
                            )
                            .accessibilityLabel(showWholePage ? "Page \(pageIndex + 1)" : (caption.isEmpty ? "Picture" : caption))
                    } else {
                        ProgressView().padding(40)
                    }
                }
                if !caption.isEmpty && !showWholePage {
                    Text(caption)
                        .font(.system(.body, design: .serif))
                        .italic()
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                HStack(spacing: 24) {
                    Button { setZoom(scale / 1.5) } label: {
                        Image(systemName: "minus.magnifyingglass").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Zoom out")
                    .disabled(scale <= 1)
                    Button { setZoom(scale * 1.5) } label: {
                        Image(systemName: "plus.magnifyingglass").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Zoom in")
                    .disabled(scale >= 4)
                }
                if FileManager.default.fileExists(atPath: pdfURL.path) {
                Button(showWholePage ? "Show the picture" : "Show the whole page") {
                    showWholePage.toggle()
                    setZoom(1)
                    if showWholePage && pageImage == nil { loadPage() }
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .padding(.bottom, 8)
                }
            }
            .navigationTitle(showWholePage ? "Page \(pageIndex + 1)" : "Picture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func setZoom(_ value: CGFloat) {
        scale = min(max(value, 1), 4)
        baseScale = scale
    }

    private var shownImage: UIImage? {
        showWholePage ? pageImage : UIImage(contentsOfFile: imageURL.path)
    }

    private func loadPage() {
        guard let document = PDFDocument(url: pdfURL), let page = document.page(at: pageIndex) else { return }
        pageImage = PDFPageRenderer.image(for: page, maxDimension: 2400)
    }
}

/// The book's text for sharing, built only when the share sheet asks for it.
struct BookTextExport: Transferable {
    let book: Book

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { $0.book.fullText })
    }
}

/// How the conversation was opened: where the reader is, and the passage they asked about, if any.
struct ChatOpening: Identifiable {
    let id = UUID()
    let position: ReadingPosition
    let quote: String?
    var persona: ChatPersona = .author
}

/// Finds the character under a tap in a reading paragraph by laying the text out the same way SwiftUI draws it
/// (serif system font, the reader's size, weight and line spacing, the row's width).
enum WordHit {
    static func characterIndex(in text: String, at point: CGPoint, width: CGFloat, fontSize: CGFloat,
                               weight: Font.Weight, lineSpacing: CGFloat) -> Int? {
        guard width > 20, !text.isEmpty else { return nil }
        // A tap in the margin beside a line counts as that line's edge.
        let point = CGPoint(x: min(max(point.x, 0), width), y: max(point.y, 0))
        var font = UIFont.systemFont(ofSize: fontSize, weight: uiWeight(weight))
        if let serif = font.fontDescriptor.withDesign(.serif) { font = UIFont(descriptor: serif, size: fontSize) }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        let storage = NSTextStorage(string: text, attributes: [.font: font, .paragraphStyle: paragraph])
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let used = layout.usedRect(for: container)
        guard point.y <= used.maxY + lineSpacing else { return nil }
        var fraction: CGFloat = 0
        let index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        return index < (text as NSString).length ? index : nil
    }

    private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
}


/// The reader's ribbon: pull it down to save a bookmark (or tap it). It stretches as you pull and springs back.
struct BookmarkRibbon: View {
    let save: () -> Void
    @State private var pull: CGFloat = 0
    @State private var saved = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WantRibbon(place: 0, length: 26 + pull, label: false)
            .overlay(alignment: .bottom) {
                Image(systemName: saved ? "checkmark" : "bookmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.bottom, 12)
            }
            .frame(minWidth: 44, minHeight: 44, alignment: .top)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { drag in pull = max(0, min(60, drag.translation.height)) }
                .onEnded { _ in
                    if pull >= 40 { done() }
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.4)) { pull = 0 }
                })
            .onTapGesture { done() }
            .accessibilityElement()
            .accessibilityLabel("Save a bookmark here")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { done() }
    }

    private func done() {
        save()
        withAnimation { saved = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            withAnimation { saved = false }
        }
    }
}
