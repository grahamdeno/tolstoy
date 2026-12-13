import SwiftUI

/// Palimpsest: the original scanned page never leaves. The clean text rides over the real scan on a cream sheet; slide
/// it aside (or tap Show the page) to see the page as printed. With Anchor, the spoken word glows on the print and a
/// tap on a printed word plays from it. A filmstrip of the real pages is the scrubber. Scanned PDFs only.
struct PalimpsestView: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(NarrationSync.self) private var narration
    /// Page: the scans, with the spoken word glowing. Text: the clean text. Both: the text over the scan, slid aside
    /// page by page.
    @AppStorage("printedPagesMode") private var mode: PrintedMode = .page

    /// The paired audiobook, when its narrator is playing: the pages follow the narrator.
    private var narratorID: UUID? {
        guard let audio = library.pairedAudio(forText: bookID), player.isActive(for: audio), player.isNarrating else { return nil }
        return audio
    }

    private var narratorChapter: Int? {
        guard let audio = narratorID, let info = library.audioInfo(for: audio) else { return nil }
        return info.chapter(at: player.narratorTime)
    }

    var body: some View {
        NavigationStack {
            if let book = library.book(id: bookID) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: Spacing.xl) {
                            ForEach(0..<book.pageCount, id: \.self) { index in
                                PalimpsestPage(bookID: bookID, index: index, narrated: narratorID != nil, mode: mode)
                                    .id(index)
                            }
                        }
                        .padding(Spacing.l)
                    }
                    .background(Color(red: 0.12, green: 0.11, blue: 0.1).ignoresSafeArea())
                    .safeAreaInset(edge: .bottom) {
                        Filmstrip(bookID: bookID, count: book.pageCount, current: currentPage(book)) { page in
                            withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(page, anchor: .top) }
                        }
                    }
                    .onAppear {
                        narration.retryUnavailable()
                        proxy.scrollTo(currentPage(book), anchor: .top)
                    }
                    .task(id: narratorID) {
                        // Follow the narrator: work out this chapter and the next, and keep the spoken page in view.
                        var shown: Int?
                        while !Task.isCancelled, let audio = narratorID, let chapter = narratorChapter {
                            narration.prepare(audioID: audio, chapter: chapter)
                            narration.prepare(audioID: audio, chapter: chapter + 1)
                            if let spot = narration.map(audioID: audio, chapter: chapter)?.word(at: player.narratorTime), spot.page != shown {
                                shown = spot.page
                                withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(spot.page, anchor: .top) }
                            }
                            try? await Task.sleep(nanoseconds: 1_000_000_000)
                        }
                    }
                }
                .safeAreaInset(edge: .top) { narrationStatus }
                .navigationTitle("The printed pages")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Picker("Show", selection: $mode) {
                            ForEach(PrintedMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 210)
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }

    /// While the narrator's words are being worked out (or if they can't be), a plain line says so.
    @ViewBuilder
    private var narrationStatus: some View {
        if let audio = narratorID, let chapter = narratorChapter {
            let message: String? = {
                switch narration.status(audioID: audio, chapter: chapter) {
                case .readingPages: return "Reading this chapter's pages on your iPhone…"
                case .listening: return "Matching the narrator to the page…"
                case .unavailable(let why): return why
                case .idle, .ready: return nil
                }
            }()
            if let message {
                Text(message)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.78), in: Capsule())
                    .padding(.top, 6)
            }
        }
    }

    private func currentPage(_ book: Book) -> Int {
        if let audio = narratorID, let chapter = narratorChapter,
           let spot = narration.map(audioID: audio, chapter: chapter)?.word(at: player.narratorTime) { return spot.page }
        return player.isActive(for: bookID) ? player.position.page : book.position.page
    }
}

/// One page: the scan underneath, the text sheet on top (at its natural height, no scrolling of its own).
enum PrintedMode: String, CaseIterable {
    case page, both, text
    var title: String { rawValue.capitalized }
}

private struct PalimpsestPage: View {
    let bookID: UUID
    let index: Int
    /// Following a narrator: the print shows, and the spoken word glows on it.
    var narrated = false
    var mode: PrintedMode = .both

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(ConversionQueue.self) private var conversion
    @Environment(NarrationSync.self) private var narration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scan: UIImage?
    @State private var aside = false
    @State private var drag: CGFloat = 0
    @State private var sweep = false
    @State private var width: CGFloat = 360
    @State private var chunks: [String] = []
    @State private var reporting = false

    private var text: String? { library.book(id: bookID)?.pages[safe: index]?.text }
    private var converting: Bool { conversion.isConverting(bookID) || conversion.isWaiting(bookID) }

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { geo in scanLayer(width: geo.size.width, height: geo.size.height) }
                .aspectRatio(scanRatio, contentMode: .fit)
            if text != nil {
                sheet
                    .frame(maxHeight: mode == .page ? 0 : nil, alignment: .top)
                    .clipped()
                    .opacity(mode == .page ? 0 : 1)
                    .offset(x: (aside ? -(width + 32) : 0) + drag)
                    .allowsHitTesting(!aside)
                    .accessibilityHidden(aside)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .gesture(DragGesture(minimumDistance: 12)
                        .onChanged { v in
                            guard abs(v.translation.width) > abs(v.translation.height) else { return }
                            drag = min(0, v.translation.width)
                        }
                        .onEnded { v in
                            let flip = -v.translation.width > width * 0.3 && abs(v.translation.width) > abs(v.translation.height)
                            withAnimation(reduceMotion ? nil : .snappy) {
                                if flip { aside = true }
                                drag = 0
                            }
                            if aside { library.findAnchors(for: bookID, page: index) }
                        })
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: text != nil)
        .overlay(alignment: .topTrailing) {
            if text != nil {
                HStack(spacing: 6) {
                Menu {
                    Button("Report this page", systemImage: "exclamationmark.bubble") { reporting = true }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.78), in: Circle())
                }
                .accessibilityLabel("Page \(index + 1) options")
                // Solid and dark, so it reads on paper and on print alike.
                if mode == .both {
                Button(aside ? "Show the text" : "Show the page") {
                    withAnimation(reduceMotion ? nil : .snappy) { aside.toggle() }
                    if aside { library.findAnchors(for: bookID, page: index) }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(.black.opacity(0.78), in: Capsule())
                }
                }
                .padding(8)
            }
        }
        .sheet(isPresented: $reporting) { ReportPageSheet(bookID: bookID, page: index) }
        .task(id: index) {
            scan = await ScanRenderer.shared.image(url: library.pdfURL(for: bookID), page: index)
        }
        .onAppear {
            chunks = text.map { TextChunker.chunks(from: $0) } ?? []
            apply(mode)
            if narrated, text != nil, mode != .text { aside = true; library.findAnchors(for: bookID, page: index) }
        }
        .onChange(of: mode) { _, new in withAnimation(reduceMotion ? nil : .snappy) { apply(new) } }
        .onChange(of: narrated) { _, on in
            if on, text != nil, mode != .text { withAnimation { aside = true }; library.findAnchors(for: bookID, page: index) }
        }
        .onChange(of: text) { _, new in
            chunks = new.map { TextChunker.chunks(from: $0) } ?? []
            if mode != .both { apply(mode) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Page \(index + 1)")
    }

    /// Page shows the scan (the text slid aside); Text shows the text; Both leaves it to the reader, page by page.
    private func apply(_ mode: PrintedMode) {
        guard text != nil else { return }
        switch mode {
        case .page: aside = true; library.findAnchors(for: bookID, page: index)
        case .text: aside = false
        case .both: break
        }
    }

    private var scanRatio: CGFloat {
        guard let scan, scan.size.height > 0 else { return 0.7 }
        return scan.size.width / scan.size.height
    }

    /// The printed page, with the spoken word glowing, and tap-to-play on printed words.
    @ViewBuilder
    private func scanLayer(width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if let scan {
                Image(uiImage: scan).resizable().scaledToFit()
                    .accessibilityLabel("Original page \(index + 1)")
            } else {
                Rectangle().fill(Color(red: 0.93, green: 0.9, blue: 0.84))
            }
            if text == nil, converting {
                // The page wakes up: a light passes over the scan while it's being turned into text.
                LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: height * 0.18)
                    .offset(y: sweep ? height * 0.85 : 0)
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: true)) { sweep = true }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if text == nil {
                Text(converting ? "Being turned into text" : "Not converted yet")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.7), in: Capsule())
                    .padding(10)
            }
            if aside, narrated, let anchors = library.anchors(for: bookID, page: index) {
                // The narrator's word, refreshed several times a second.
                TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                    if let glow = narratorGlow(anchors) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(PlayerStyle.indigoLight.color.opacity(glow.exact ? 0.35 : 0.18))
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.6), lineWidth: 1))
                            .frame(width: glow.rect.width * width + 4, height: glow.rect.height * height + 4)
                            .offset(x: glow.rect.minX * width - 2, y: glow.rect.minY * height - 2)
                            .allowsHitTesting(false)
                    }
                }
            } else if aside, let anchors = library.anchors(for: bookID, page: index), let glow = currentGlow(anchors) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(PlayerStyle.indigoLight.color.opacity(glow.exact ? 0.35 : 0.18))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.6), lineWidth: 1))
                    .frame(width: glow.rect.width * width + 4, height: glow.rect.height * height + 4)
                    .offset(x: glow.rect.minX * width - 2, y: glow.rect.minY * height - 2)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: glow.rect)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { point in
            guard aside, let anchors = library.anchors(for: bookID, page: index),
                  let hit = anchors.word(near: CGPoint(x: point.x / width, y: point.y / height)),
                  let chunk = chunks[safe: hit.chunk] else { return }
            let offset = Anchoring.words(in: chunk)[safe: hit.word]?.offset ?? 0
            Haptics.tap()
            player.play(bookID: bookID, from: ReadingPosition(page: index, chunk: hit.chunk), atCharacter: offset)
        }
    }

    /// The narrator's word on this page, from the matched narration.
    private func narratorGlow(_ anchors: PageAnchors) -> (rect: CGRect, exact: Bool)? {
        guard let audio = library.pairedAudio(forText: bookID), let info = library.audioInfo(for: audio) else { return nil }
        let time = player.narratorTime
        guard let spot = narration.map(audioID: audio, chapter: info.chapter(at: time))?.word(at: time), spot.page == index else { return nil }
        return anchors.glow(word: spot.word)
    }

    /// The spoken word's glow, when this page is the one being read.
    private func currentGlow(_ anchors: PageAnchors) -> (rect: CGRect, exact: Bool)? {
        guard player.isActive(for: bookID), player.position.page == index,
              let start = anchors.chunkStarts[safe: player.position.chunk],
              let chunk = chunks[safe: player.position.chunk] else { return nil }
        let word = Anchoring.wordIndex(in: chunk, at: player.spokenRange?.location ?? 0)
        let glow = anchors.glow(word: start + word)
        // Few printed words matched (old type, columns): show whole lines rather than wrong words.
        guard let glow else { return nil }
        return anchors.matchRate < 0.4 ? (CGRect(x: 0.04, y: glow.rect.minY, width: 0.92, height: glow.rect.height), false) : glow
    }

    /// The clean text on a cream sheet, the paragraph being read marked.
    private var sheet: some View {
        VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(chunks.enumerated()), id: \.offset) { offset, chunk in
                    let current = player.isActive(for: bookID) && player.position == ReadingPosition(page: index, chunk: offset)
                    Text(FigureMarkup.token(in: chunk).map { "[\($0.caption)]" } ?? chunk)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Color(red: 0.14, green: 0.11, blue: 0.09))
                        .padding(.leading, 8)
                        .overlay(alignment: .leading) {
                            if current { Rectangle().fill(PlayerStyle.indigoLight.color).frame(width: 3) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onTapGesture { player.play(bookID: bookID, from: ReadingPosition(page: index, chunk: offset)) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction(named: "Listen from here") {
                            player.play(bookID: bookID, from: ReadingPosition(page: index, chunk: offset))
                        }
                }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(red: 0.98, green: 0.96, blue: 0.91), in: RoundedRectangle(cornerRadius: 4))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }
}

/// The real pages, small, as the scrubber.
private struct Filmstrip: View {
    let bookID: UUID
    let count: Int
    let current: Int
    let go: (Int) -> Void
    @Environment(Library.self) private var library

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(0..<count, id: \.self) { page in
                        FilmstripFrame(url: library.pdfURL(for: bookID), page: page, current: page == current)
                            .id(page)
                            .onTapGesture { go(page) }
                            .accessibilityLabel("Page \(page + 1)")
                            .accessibilityAddTraits(page == current ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
            }
            .frame(height: 76)
            .glass(Rectangle())
            .onAppear { proxy.scrollTo(current, anchor: .center) }
        }
    }
}

private struct FilmstripFrame: View {
    let url: URL
    let page: Int
    let current: Bool
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else { Color.white.opacity(0.15) }
        }
        .frame(width: 40, height: 58)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(current ? PlayerStyle.indigoDark.color : .clear, lineWidth: 2))
        .frame(minWidth: 44, minHeight: 60)
        .task(id: page) {
            image = await ScanRenderer.shared.image(url: url, page: page, maxDimension: 160)
        }
    }
}
