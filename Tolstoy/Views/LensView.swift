import SwiftUI

/// Lens: shelf, book and sentence as one surface at three depths. Pinch out to go deeper, in to come back, or tap the
/// depth rail on the right. Every level also has a plain button path, and VoiceOver adjusts the rail.
struct LensView: View {
    enum Depth: Int, CaseIterable {
        case shelf, book, sentence
        var title: String { ["Shelf", "Book", "Sentence"][rawValue] }
        var symbol: String { ["books.vertical", "book", "text.quote"][rawValue] }
    }

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    /// The home screen (no Done; the library lists are behind the Library button).
    var embedded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var depth: Depth = .shelf
    @State private var bookID: UUID?
    @State private var section: Int?
    @GestureState private var pinch: CGFloat = 1
    /// The sentence depth's paragraphs, worked out when the chapter changes (not on every spoken word).
    @State private var lensParagraphs: [(ReadingPosition, String)] = []

    var body: some View {
        ZStack(alignment: .trailing) {
            Group {
                switch depth {
                case .shelf: shelf
                case .book: bookDepth
                case .sentence: sentenceDepth
                }
            }
            .id(depth)
            .transition(reduceMotion ? .opacity : .scale(scale: depth == .shelf ? 1.15 : 0.85).combined(with: .opacity))
            .scaleEffect(reduceMotion ? 1 : min(max(pinch, 0.9), 1.1))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.trailing, 56)
            rail
        }
        .background(Theme.ground.ignoresSafeArea())
        .gesture(MagnifyGesture()
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { value in
                if value.magnification > 1.25 { go(deeper: true) }
                if value.magnification < 0.8 { go(deeper: false) }
            })
        .overlay(alignment: .topLeading) {
            if !embedded {
                Button("Done") { dismiss() }
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.horizontal, Spacing.l)
            }
        }
        .onAppear {
            bookID = player.bookID ?? library.mostRecentlyOpened?.id
        }
    }

    private func go(deeper: Bool) {
        let next = Depth(rawValue: depth.rawValue + (deeper ? 1 : -1))
        guard let next, next == .shelf || bookID != nil else { return }
        // Only a chapter tap picks a chapter; zooming goes to where you're reading.
        section = nil
        Haptics.tap()
        withAnimation(reduceMotion ? nil : .spring(duration: 0.45)) { depth = next }
    }

    // MARK: Rail

    private var rail: some View {
        VStack(spacing: 6) {
            ForEach(Depth.allCases, id: \.self) { d in
                Button {
                    guard d == .shelf || bookID != nil else { return }
                    section = nil
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.45)) { depth = d }
                } label: {
                    Image(systemName: d.symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(d == depth ? PlayerStyle.onIndigo : Theme.ink)
                        .frame(width: 44, height: d == depth ? 88 : 44)
                        .background(d == depth ? PlayerStyle.indigo : .clear, in: Capsule())
                }
                .accessibilityLabel(d.title)
                .accessibilityAddTraits(d == depth ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(4)
        .glass(Capsule())
        .padding(.trailing, 8)
        .onChange(of: depth) { _, d in
            UIAccessibility.post(notification: .screenChanged, argument: "\(d.title) view")
        }
    }

    // MARK: Shelf: books as bands sized by length, the current one widest

    private var shelf: some View {
        let books = library.books.sorted { ($0.id == bookID ? 0 : 1, $0.title) < ($1.id == bookID ? 0 : 1, $1.title) }
        let longest = Double(books.map(\.pageCount).max() ?? 1)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(books) { book in
                    let current = book.id == bookID
                    Button {
                        bookID = book.id
                        section = nil
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.45)) { depth = .book }
                    } label: {
                        VStack {
                            // The title runs up the spine and stops short of its ends.
                            let height = 220 + 260 * Double(book.pageCount) / longest
                            Text(book.title)
                                .font(.system(.footnote, design: .serif).weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: height - 28)
                                .rotationEffect(.degrees(-90))
                                .frame(width: current ? 64 : 44, height: height)
                        }
                        .frame(width: current ? 64 : 44, height: 220 + 260 * Double(book.pageCount) / longest)
                        .background(Paper.pigment(CoverCloth.cloth(for: book.title).cloth), in: RoundedRectangle(cornerRadius: 4))
                        .overlay(alignment: .bottom) {
                            if current { Capsule().fill(PlayerStyle.indigo).frame(height: 4).padding(6) }
                        }
                    }
                    .accessibilityLabel(book.title)
                    .accessibilityHint("Opens the book.")
                }
            }
            .padding(Spacing.l)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    // MARK: Book: chapters as bands, height by length; the current one opens into a card

    @ViewBuilder
    private var bookDepth: some View {
        if let bookID, let book = library.book(id: bookID) {
            let sections = library.sections(for: bookID)
            let here = player.isActive(for: bookID) ? player.position : book.position
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title)
                            .font(.system(.title2, design: .serif).weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .padding(.top, embedded ? 8 : 56)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(Array(sections.enumerated()), id: \.offset) { index, s in
                            let current = s.pages.contains(here.page)
                            let heard = s.pages.upperBound < here.page
                            Button {
                                // Browsing a chapter never moves your place; tapping a paragraph or Listen does.
                                section = index
                                withAnimation(reduceMotion ? nil : .spring(duration: 0.45)) { depth = .sentence }
                            } label: {
                                HStack {
                                    Text(s.title).font(.subheadline.weight(current ? .bold : .medium)).lineLimit(1)
                                    Spacer()
                                    Text("\(s.pages.count)").font(.caption.monospacedDigit())
                                        .accessibilityLabel(Plural.count(s.pages.count, "page", "pages"))
                                }
                                .foregroundStyle(heard ? PlayerStyle.onIndigo : Theme.ink)
                                .padding(.horizontal, Spacing.m)
                                .frame(maxWidth: .infinity, minHeight: max(44, min(120, CGFloat(s.pages.count) * 3)))
                                .background(heard ? AnyShapeStyle(PlayerStyle.indigo) : AnyShapeStyle(Theme.surface),
                                            in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                                    .stroke(Theme.ink.opacity(heard ? 0 : 0.25), lineWidth: 1))
                            }
                            .id(index)
                            .accessibilityValue(current ? "Listening here" : (heard ? "Heard" : ""))
                            if current {
                                currentCard(book: book).id("card")
                            }
                        }
                    }
                    .padding(Spacing.l)
                }
                .onAppear { proxy.scrollTo("card", anchor: .center) }
            }
        }
    }

    private func currentCard(book: Book) -> some View {
        VStack(spacing: Spacing.m) {
            Text(library.passage(bookID: book.id, at: player.isActive(for: book.id) ? player.position : book.position).map(VoiceSheet.firstSentence) ?? "")
                .font(.system(.body, design: .serif))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Button {
                Haptics.tap(.medium)
                player.toggle(bookID: book.id)
            } label: {
                Image(systemName: player.isListening(to: book.id) && player.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(PlayerStyle.onIndigo)
                    .frame(width: 64, height: 64)
                    .background(PlayerStyle.indigo, in: Circle())
            }
            .accessibilityLabel(player.isListening(to: book.id) && player.isPlaying ? "Pause" : "Listen")
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity)
        .glass(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.vertical, Spacing.s)
    }

    // MARK: Sentence: the text, the word pill, play docked in glass

    @ViewBuilder
    private var sentenceDepth: some View {
        if let bookID, let book = library.book(id: bookID) {
            let here = player.isActive(for: bookID) ? player.position : book.position
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.m) {
                        ForEach(lensParagraphs, id: \.0) { position, text in
                            LensParagraph(bookID: bookID, position: position, text: text).id(position)
                        }
                    }
                    .padding(.horizontal, Spacing.l)
                    .padding(.top, embedded ? 8 : 56)
                    .padding(.bottom, 120)
                }
                .onAppear {
                    lensParagraphs = paragraphs(book: book, around: here)
                    proxy.scrollTo(here, anchor: .center)
                }
                .onChange(of: player.position) { _, p in
                    // Listening moved into another chapter: follow it (unless a chapter was picked to browse).
                    if section == nil, player.isActive(for: bookID), !lensParagraphs.contains(where: { $0.0.page == p.page }) {
                        lensParagraphs = paragraphs(book: book, around: p)
                    }
                    withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(p, anchor: .center) }
                }
            }
            .overlay(alignment: .trailing) { EchoPeek(bookID: bookID) }
            .overlay(alignment: .bottom) {
                currentCard(book: book).padding(.horizontal, Spacing.l)
            }
        }
    }

    /// The paragraphs of the current chapter (or a few pages around the place, without chapters).
    /// The paragraphs of the chapter chosen in the book depth, else the current one (or a few pages around the place).
    private func paragraphs(book: Book, around here: ReadingPosition) -> [(ReadingPosition, String)] {
        guard book.pageCount > 0 else { return [] }
        let sections = library.sections(for: book.id)
        let span = section.flatMap { sections[safe: $0]?.pages }
            ?? library.section(for: book.id, page: here.page)?.section.pages
            ?? max(0, here.page - 1)...min(book.pageCount - 1, here.page + 2)
        var result: [(ReadingPosition, String)] = []
        for page in span {
            guard let text = book.pages[safe: page]?.text else { continue }
            for (i, chunk) in TextChunker.chunks(from: text).enumerated() where FigureMarkup.token(in: chunk) == nil {
                result.append((ReadingPosition(page: page, chunk: i), chunk))
            }
        }
        return result
    }
}

/// One paragraph in the sentence depth: only it redraws as words are spoken.
private struct LensParagraph: View {
    let bookID: UUID
    let position: ReadingPosition
    let text: String
    @Environment(SpeechPlayer.self) private var player

    var body: some View {
        let speaking = player.isActive(for: bookID) && player.position == position
        Text(speaking && player.spokenText != nil
             ? ReadAlong.attributed(player.spokenText!, current: player.spokenRange, mark: PlayerStyle.indigo, ink: PlayerStyle.onIndigo)
             : AttributedString(text))
            .font(.system(.title3, design: .serif))
            .foregroundStyle(Theme.ink.opacity(speaking ? 1 : 0.75))
            .onTapGesture { player.play(bookID: bookID, from: position) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Listen from here") { player.play(bookID: bookID, from: position) }
    }
}

/// Echoes in Lens: a card peeks from the right edge when the passage echoes something you marked in another book.
/// Swipe left to bring it in, keep swiping for the next one, swipe right to send it back. VoiceOver: actions.
private struct EchoPeek: View {
    let bookID: UUID
    @Environment(Echoes.self) private var echoes
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var index = 0
    @State private var drag: CGFloat = 0
    @State private var open: Echoes.Echo?

    private var list: [Echoes.Echo] { echoes.matches.filter { $0.bookID != bookID } }

    var body: some View {
        Group {
            if settings.echoes, !list.isEmpty {
                let echo = list[min(index, list.count - 1)]
                VStack(alignment: .leading, spacing: 4) {
                    Text("Echo · \(min(index, list.count - 1) + 1) of \(list.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PlayerStyle.indigo)
                    Text(echo.bookTitle).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(echo.note.text)
                        .font(.system(.footnote, design: .serif))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(5)
                }
                .padding(Spacing.m)
                .frame(width: 250, alignment: .leading)
                .chrome(radius: 22)
                .offset(x: (shown ? -12 : 200) + drag)
                .gesture(DragGesture(minimumDistance: 12)
                    .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { drag = v.translation.width } }
                    .onEnded { v in
                        let w = v.translation.width
                        withAnimation(reduceMotion ? nil : .snappy) {
                            if w < -50, !list.isEmpty { if shown { index = (index + 1) % list.count } else { shown = true } }
                            if w > 50 { shown = false }
                            drag = 0
                        }
                    })
                .onTapGesture { if shown { open = echo } else { withAnimation(reduceMotion ? nil : .snappy) { shown = true } } }
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows a passage you marked in another book.")
                .accessibilityAction(named: "Next echo") { guard !list.isEmpty else { return }; index = (index + 1) % list.count; shown = true }
                .accessibilityAction(named: "Read it") { open = echo }
                .transition(.move(edge: .trailing))
            }
        }
        .onChange(of: echoes.matches) { _, _ in index = 0; shown = false }
        .sheet(isPresented: Binding(get: { open != nil }, set: { if !$0 { open = nil } })) {
            if let open { EchoSheet(echo: open).presentationDetents([.medium, .large]) }
        }
    }
}
