import SwiftUI

struct BookView: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.legibilityWeight) private var legibilityWeight

    @ScaledMetric(relativeTo: .body) private var baseSize: CGFloat = 19

    @State private var showSettings = false
    @State private var showReading = false
    @State private var renaming = false
    @State private var newTitle = ""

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
                    ForEach(runs, id: \.self) { run in
                        runView(book: book, run: run)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 28)
            }
            .background(theme.paper.color.ignoresSafeArea())
            .onAppear {
                proxy.scrollTo(scrollTarget(book.position, book: book), anchor: .top)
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
        }
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.paper.color, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(theme == .ink ? .dark : .light, for: .navigationBar)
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
                    if !book.fullText.isEmpty {
                        ShareLink(item: book.fullText, subject: Text(book.title)) {
                            Label("Share text", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button {
                        newTitle = book.title
                        renaming = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            PlayerBar(book: book)
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showReading) { ReadingControls() }
        .alert("Rename book", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Save") { library.rename(bookID: bookID, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func conversionSection(_ book: Book) -> some View {
        if !book.isFullyConverted || conversion.lastError != nil {
            VStack(alignment: .leading, spacing: 12) {
                Text(book.statusLine)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(theme.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                ProgressView(value: Double(book.convertedCount), total: Double(max(book.pageCount, 1)))
                    .tint(theme.accent.color)
                    .accessibilityHidden(true)

                if let error = conversion.lastError, !conversion.isRunning {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(theme.warning.color)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !settings.hasAPIKey {
                    Button("Add your Claude API key") { showSettings = true }
                        .buttonStyle(FilledButtonStyle(fill: theme.accent.color, label: theme.paper.color))
                } else if conversion.isConverting(bookID) {
                    Button("Pause converting") { conversion.stop() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .tint(theme.accent.color)
                        .frame(minHeight: 44)
                    Text("Keep Tolstoy open while it converts. You can start reading or listening to finished pages now.")
                        .font(.footnote)
                        .foregroundStyle(theme.secondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                } else if conversion.isWaiting(bookID) {
                    Text("In line to convert. It starts when the books ahead of it finish.")
                        .font(.footnote)
                        .foregroundStyle(theme.secondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                } else if conversion.isRunning && !book.isFullyConverted {
                    Button("Convert after the current book") {
                        conversion.enqueue([bookID])
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(theme.accent.color)
                    .frame(minHeight: 44)
                } else if !book.isFullyConverted {
                    Button(book.convertedCount == 0 ? "Convert pages" : "Continue converting") {
                        conversion.start(bookID: bookID)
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
        Text("Page \(page.index + 1)")
            .font(.system(.subheadline, design: .serif))
            .foregroundStyle(theme.secondary.color)
            .padding(.top, 22)
            .padding(.bottom, 6)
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
                ForEach(Array(chunks.enumerated()), id: \.offset) { offset, chunk in
                    let here = ReadingPosition(page: page.index, chunk: offset)
                    ParagraphRow(text: chunk, isCurrent: isCurrent(here), style: style) {
                        player.play(bookID: bookID, from: here)
                    }
                    .id(anchorID(here))
                }
            }
        }
    }

    private func waitingLabel(_ range: ClosedRange<Int>) -> String {
        if range.count == 1 {
            return "Page \(range.lowerBound + 1) isn't converted yet."
        }
        return "Pages \(range.lowerBound + 1)–\(range.upperBound + 1) aren't converted yet."
    }

    private func isCurrent(_ position: ReadingPosition) -> Bool {
        player.isActive(for: bookID) && player.position == position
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
    let style: ReaderStyle
    let listen: () -> Void

    var body: some View {
        Text(text)
            .font(.system(size: style.fontSize, weight: style.weight, design: .serif))
            .lineSpacing(style.lineSpacing)
            .foregroundStyle(style.theme.ink.color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isCurrent ? style.theme.highlight.color : .clear)
            )
            .overlay(alignment: .leading) {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(style.theme.accent.color)
                        .frame(width: 3)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: listen)
            .contextMenu {
                Button(action: listen) {
                    Label("Listen from here", systemImage: "play.fill")
                }
            }
            .accessibilityLabel(isCurrent ? "Listening. \(text)" : text)
            .accessibilityAction(named: "Listen from here", listen)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
