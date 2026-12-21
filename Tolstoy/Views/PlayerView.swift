import AVKit
import SwiftUI

/// The book's own cover, blurred and darkened to fill the screen behind the book page and its sheets.
/// 0.64.1: the cover's colour as soft watercolour clouds, for Matte (no blurred picture, no glass, no glow).
/// Used behind the book page and Home's Keep going card. Plain under Increase Contrast.
/// 0.65.0: the book's own cover, zoomed in, cropped and very faded behind the player and the book page, drifting
/// slowly (still with Reduce Motion). Plain ground under Increase Contrast; the cloth colour when there's no picture.
struct FadedCover: View {
    let bookID: UUID
    let title: String
    /// Fades to plain ground from this far down (1 = no fade).
    var fadeFrom: Double = 1
    /// How strongly the cover shows, light and dark (Home's header is stronger than the player's).
    var strength: (light: Double, dark: Double) = (0.2, 0.26)

    @Environment(Library.self) private var library
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var drift = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Theme.ground
                if contrast != .increased {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: w * 1.6, height: h * 1.25)
                            .offset(x: drift ? -w * 0.14 : w * 0.1, y: drift ? -h * 0.05 : h * 0.03)
                            .frame(width: w, height: h)
                            .clipped()
                            .blur(radius: 2)
                            .saturation(0.85)
                            .printed()
                            .opacity(scheme == .dark ? strength.dark : strength.light)
                    } else {
                        Paper.pigment(CoverCloth.cloth(for: title).cloth).opacity(0.18)
                    }
                    if fadeFrom < 1 {
                        LinearGradient(stops: [
                            .init(color: Theme.ground.opacity(0), location: fadeFrom * 0.55),
                            .init(color: Theme.ground, location: fadeFrom),
                        ], startPoint: .top, endPoint: .bottom)
                    }
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: bookID) { image = ThumbnailCache.image(for: library.titleCoverURL(for: bookID)) }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 45).repeatForever(autoreverses: true)) { drift = true }
        }
        .onChange(of: reduceMotion) { _, on in
            // Stops at once if Reduce Motion is turned on while the screen is open.
            if on {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { drift = false }
            }
        }
    }
}

struct TitleClouds: View {
    let bookID: UUID
    let title: String
    /// Fades to plain ground from this far down (1 = no fade, for a card).
    var fadeFrom: Double = 0.62

    @Environment(Library.self) private var library
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var tint: RGB?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let dark = scheme == .dark
            let colour = Paper.pigment(tint ?? CoverCloth.cloth(for: title).cloth)
            ZStack {
                Theme.ground
                if contrast != .increased {
                    Circle().fill(colour.opacity(dark ? 0.5 : 0.42)).frame(width: w * 1.1, height: w * 1.1)
                        .blur(radius: w * 0.3).position(x: w * 0.2, y: min(h * 0.12, w * 0.3))
                    Circle().fill(colour.opacity(dark ? 0.32 : 0.3)).frame(width: w * 0.9, height: w * 0.9)
                        .blur(radius: w * 0.28).position(x: w * 0.95, y: min(h * 0.3, w * 0.7))
                    if fadeFrom < 1 {
                        LinearGradient(stops: [
                            .init(color: Theme.ground.opacity(0), location: fadeFrom * 0.55),
                            .init(color: Theme.ground, location: fadeFrom),
                        ], startPoint: .top, endPoint: .bottom)
                    }
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .accessibilityHidden(true)
        .task(id: bookID) {
            tint = CoverTint.tint(for: library.titleCoverURL(for: bookID), fallback: CoverCloth.cloth(for: title).cloth)
        }
    }
}

struct CoverBackdrop: View {
    let bookID: UUID
    let title: String
    /// 0.62.0: the book page's wash, lighter at the top (following light or dark) and plain from below the fold.
    var light = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @Environment(Library.self) private var library
    @State private var image: UIImage?

    var body: some View {
        if light {
            // 0.71.0: colour clouds from the cover, fading to the ground below the fold (the cover itself, 0.65.0 to
            // 0.70.0, competed with the page; Graham asked for the clouds back).
            TitleClouds(bookID: bookID, title: title, fadeFrom: 0.62)
        } else if Look.shared.paper {
            // Matte: plain paper, no blurred cover.
            Theme.ground.ignoresSafeArea().accessibilityHidden(true)
        } else {
            // Behind a book's sheets (under frosted glass): the same colour clouds, never the blurred cover (0.71.0).
            TitleClouds(bookID: bookID, title: title, fadeFrom: 1).ignoresSafeArea()
        }
    }

    private var standard: some View {
        // Color.clear takes the screen's size; the image is drawn on top of it and clipped, so a wide or tall
        // cover can never make the page wider than the screen.
        Color.clear.ignoresSafeArea().overlay {
            if let image, !reduceTransparency {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 60, opaque: true)
                    .scaleEffect(1.4)
                    .printed()
            } else {
                Paper.pigment(CoverCloth.cloth(for: title).cloth)
            }
        }
        .clipped()
        .overlay {
            // Dark enough at the top that light text stays readable even over a white scanned page.
            LinearGradient(
                stops: light ? [
                    .init(color: Theme.ground.opacity(reduceTransparency ? 0.8 : 0.6), location: 0),
                    .init(color: Theme.ground.opacity(reduceTransparency ? 0.85 : 0.72), location: 0.35),
                    .init(color: Theme.ground, location: 0.62),
                ] : [
                    .init(color: Theme.ground.opacity(0.84), location: 0),
                    .init(color: Theme.ground.opacity(0.9), location: 0.4),
                    .init(color: Theme.ground, location: 0.68),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: bookID) { image = ThumbnailCache.image(for: library.titleCoverURL(for: bookID)) }
    }
}

/// A small bar with the book, its progress, back a paragraph, play or pause, and Talk. Tapping it opens the player.
struct MiniPlayer: View {
    let book: Book
    var openPlayer: () -> Void
    var talk: () -> Void
    var canTalk = true

    @Environment(SpeechPlayer.self) private var player
    @Environment(Library.self) private var library

    private var active: Bool { player.isActive(for: book.id) }
    private var playing: Bool { active && player.isPlaying }
    private var position: ReadingPosition { active ? player.position : book.position }

    /// 0.55.0: an audiobook moves with the time played, not a chapter at a time; text books by page.
    private var progress: Double {
        if let info = library.audioInfo(for: book.id), info.duration > 0 {
            let seconds = active && player.isNarrating ? player.audioSeconds : info.seconds
            return info.duration > 0 ? min(max(seconds / info.duration, 0), 1) : 0
        }
        return min(Double(position.page + 1) / Double(max(book.pageCount, 1)), 1)
    }

    private var placeLabel: String {
        if library.hasChapters(book.id), let found = library.section(for: book.id, page: position.page) {
            return found.section.title
        }
        return "\(library.unitName(for: book.id)) \(position.page + 1)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: openPlayer) {
                HStack(spacing: 12) {
                    BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 36)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(book.title) · \(placeLabel)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        ProgressView(value: progress)
                            .tint(Theme.gold)
                            .accessibilityValue("\(Int((progress * 100).rounded()))% through")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open the player. \(book.title), \(placeLabel)")

            Button {
                if active { player.skipParagraphs(-1) }
            } label: {
                Image(systemName: player.isNarrating && active ? "gobackward.15" : "gobackward")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .foregroundStyle(Theme.ink)
            .disabled(!active)
            .accessibilityLabel(player.isNarrating && active ? "Back 15 seconds" : "Back one paragraph")

            Button { Haptics.tap(); player.toggle(bookID: book.id) } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.body.weight(.bold))
                    .foregroundStyle(Theme.ground)
                    .frame(width: 44, height: 44)
                    .background(Theme.ink, in: Circle())
            }
            .disabled(book.convertedCount == 0)
            .accessibilityLabel(playing ? "Pause" : "Listen")

            if canTalk { talkButton }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.hairline.opacity(0.4), lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var talkButton: some View {
        Button(action: talk) {
            Text("Talk")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Ask about this part")
    }
}

/// Which sheet the player has open.
enum PlayerSheet: String, Identifiable {
    case contents, notes, timer, speed, voice, shadow, reading, details, log, find, pair, cover, copies, print, google, edit, edition, narrator
    var id: String { rawValue }
}

/// The full player, laid out like the best audiobook apps: the cover over its own blurred colors, the sentence
/// being read, quick sheets, a scrubber for the page or chapter, and the controls people reach for most.
struct PlayerView: View {
    let bookID: UUID
    /// Set when there is a reader to open behind the player.
    var onReadAlong: (() -> Void)?
    /// Set when the screen behind the player should close after the book is deleted.
    var onDeleted: (() -> Void)?

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss

    @State private var sheet: PlayerSheet?
    @State private var chatOpen: ChatOpening?
    @State private var showingBound = false
    @State private var saved = false
    @State private var clipOpen = false
    @State private var resumeAfterClip = false
    /// Cleared once the listener picks a place or closes the offer.
    @State private var dozedHandled = false
    @State private var nightGlass = false
    @State private var followPages = false
    @State private var choosingVoice = false
    @State private var nightGlassAfterSheet = false
    @State private var scrub: Double?
    @State private var confirmReconvert = false
    @State private var confirmDelete = false

    /// The next book in the reading order, skipping this one and its linked copy.
    private var nextBook: Book? {
        let here: Set<UUID> = Set([bookID, library.partner(of: bookID)].compactMap { $0 })
        return library.visibleWantOrder.lazy.filter { !here.contains($0) && !library.isPaperOnly($0) }
            .compactMap { library.book(id: $0) }.first
    }

    /// End of book (0.53.0): finished, and the next book one tap away.
    @ViewBuilder
    private var finishedCard: some View {
        VStack(spacing: 8) {
            Label("Finished", systemImage: "checkmark.seal")
                .font(.headline)
                .foregroundStyle(Theme.ink)
            if let next = nextBook {
                Button {
                    Haptics.tap()
                    if let start = library.narratorStart(forText: next.id) {
                        player.playNarrator(bookID: start.audioID, atSeconds: start.seconds)
                    } else {
                        player.play(bookID: next.id)
                    }
                    dismiss()
                } label: {
                    Label("Play next: \(next.title)", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.tolstoyPrimary)
                .accessibilityHint("Starts the next book in your reading order")
            }
            // 0.61.0: the finished book's page, where its bound volume is.
            Button("See the bound volume") { showingBound = true }
                .buttonStyle(.tolstoyQuiet)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
    }

    var body: some View {
        if let book = library.book(id: bookID) {
            content(book)
        }
    }

    private var active: Bool { player.isActive(for: bookID) }
    private var audio: AudioInfo? { library.audioInfo(for: bookID) }
    private func position(_ book: Book) -> ReadingPosition { active ? player.position : book.position }
    /// Where the narrator is, in seconds.
    private var seconds: Double { active ? player.audioSeconds : (audio?.seconds ?? 0) }
    private func unit(_ book: Book) -> String { library.sectionWord(for: bookID).capitalized }

    /// "Chapter 5 of 28 · page 412 of 1,296", not counting the opening pages as a chapter.
    @State private var screenHeight: CGFloat = 780

    private func chapterLine(found: (index: Int, section: BookSection), page: Int, pageCount: Int) -> String {
        if audio != nil { return "Chapter \(found.index + 1) of \(pageCount)" }
        let pageText = "page \(page + 1) of \(pageCount)"
        if found.section.title == BookSections.openingTitle { return pageText.capitalized }
        let hasOpening = library.sections(for: bookID).first?.title == BookSections.openingTitle
        let number = found.index + (hasOpening ? 0 : 1)
        return "Chapter \(number) of \(library.chapterCount(for: bookID)) · \(pageText)"
    }

    private func content(_ book: Book) -> some View {
        let here = position(book)
        let found = library.section(for: bookID, page: here.page)
        let span = found?.section.pages ?? here.page...here.page
        let times = ListeningTime.estimate(book: book, at: here, speed: settings.speedMultiplier, section: span)
        let layout = SectionScrub.layout(book: book, pages: span)
        let chaptered = library.hasChapters(bookID)

        return ZStack {
            ScrollView {
                VStack(spacing: 18) {
                    topBar(book)
                    // 0.64.1: sized to the screen so the whole player fits without scrolling; the title's chosen cover.
                    BookCover(title: book.title, pdfURL: library.titleCoverURL(for: bookID),
                              width: min(200, max(96, (screenHeight - (audio == nil ? 640 : 560)) * 0.72)))
                        .lift(opacity: 0.35, radius: 22, y: 14)
                        .padding(.top, 4)

                    VStack(spacing: 8) {
                        // 0.63.0: the book's title, then where you are in it.
                        Text(book.title)
                            .font(.system(.title2, design: .serif).weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .accessibilityAddTraits(.isHeader)
                        // 0.64.1: the chapter once ("Chapter 21 of 22", not "Chapter 21" then "Chapter 21 of 22").
                        let genericTitle = found.map { $0.section.title.lowercased().hasPrefix("chapter") || $0.section.title.isEmpty } ?? false
                        Text(chaptered ? (genericTitle && found != nil ? chapterLine(found: found!, page: here.page, pageCount: book.pageCount) : (found?.section.title ?? ""))
                             : "\(library.unitName(for: bookID)) \(here.page + 1) of \(book.pageCount)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.ink.opacity(0.85))
                            .multilineTextAlignment(.center)
                        if settings.moodWords, let mood = moodScore(at: here) {
                            HStack(spacing: 8) {
                                Text("\(MoodPalette.word(mood)) now")
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 28)
                                    .overlay(Capsule().stroke(MoodPalette.color(mood), lineWidth: 2))
                                // What's coming: "Turns tense in 4 min", from the mood ahead in this chapter.
                                if let turn = library.mood(for: bookID)?.turn(after: here, in: book,
                                                                                 lastPage: found?.section.pages.upperBound ?? here.page) {
                                    let minutes = max(1, Int((ListeningTime.seconds(words: turn.words, speed: settings.speedMultiplier) / 60).rounded()))
                                    Text("Turns \(turn.word.lowercased()) in \(minutes) min")
                                        .foregroundStyle(Theme.ink.opacity(0.85))
                                }
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .accessibilityElement(children: .combine)
                        }
                        if chaptered, let found, !genericTitle {
                            Text(chapterLine(found: found, page: here.page, pageCount: book.pageCount))
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Theme.ink.opacity(0.85))
                        }
                        if audio == nil {
                            LiveSentence(bookID: bookID, here: here) {
                                player.savePlaceNow()
                                dismiss()
                                onReadAlong?()
                            }
                            OneTimeTip(tip: .playerVoice)
                            EchoChip(bookID: bookID)
                        } else if let partner = library.pairedText(forAudio: bookID), !library.isPaperOnly(partner), let onReadAlong {
                            Button {
                                player.savePlaceNow()
                                library.syncPairedText(fromAudio: bookID)
                                dismiss()
                                onReadAlong()
                            } label: {
                                Label("Read from here", systemImage: "book")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 44)
                            }
                            .tint(Theme.ink)
                            .accessibilityHint("Opens the ebook in the same chapter, at about the same point.")
                        }
                        // A paired scanned PDF: follow the narrator word by word on the real pages.
                        if audio != nil, let textID = library.pairedText(forAudio: bookID), !library.isEPUB(textID),
                           !library.isPaperOnly(textID) {
                            Button { followPages = true } label: {
                                Label("Follow on the page", systemImage: "doc.viewfinder")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 44)
                            }
                            .tint(Theme.ink)
                            .accessibilityHint("Shows the printed pages with the narrator's words lit up.")
                        }
                        if active, player.notice == SpeechPlayer.endOfBook {
                            finishedCard
                        } else if active, let notice = player.notice {
                            Text(notice)
                                .font(.footnote)
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.center)
                        }
                    }
                    // 0.63.0: no panel; the backdrop is washed toward the ground under the text so it keeps its contrast.
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)

                    if audio == nil, !dozedHandled, !(active && player.isPlaying),
                       let dozed = DozedOff.find(in: library.listenLog(for: bookID)) {
                        dozedCard(dozed, book: book)
                    }
                    Spacer(minLength: 0)
                    // The controls sit together at the foot of the screen.
                    VStack(spacing: 10) {
                        if let audio {
                            audioScrubber(audio)
                        } else {
                            scrubber(book, here: here, layout: layout, times: times)
                        }
                        controls(book)
                        bottomRow(book)
                    }
                    .padding(.top, 8)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .frame(minHeight: screenHeight)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }

            if saved {
                Text("Saved to notes")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PlayerStyle.onIndigo)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(PlayerStyle.indigo, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)
                    .transition(.opacity)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .fontDesign(.rounded)
        .background {
            ZStack {
                // 0.65.0: the cover, faded, cropped and drifting. Mood colours (a setting) keep the colour clouds and
                // the sitting layers instead.
                // 0.71.0 (Graham, 2026-12-20): colour clouds again, not the faded cover. Mood colours (a setting) add
                // the passage's mood and the sitting layers.
                CloudBackdrop(bookID: bookID, title: book.title, mood: settings.moodColours ? moodScore(at: here) : nil)
                if settings.moodColours {
                    StrataBackdrop(sittings: library.sittings(for: bookID), playing: active && player.isPlaying)
                }
                // 0.63.0: washed light toward the ground from the middle down, where the text and controls sit.
                // 0.64.1: only the lower half, so the clouds behind the cover keep their colour.
                LinearGradient(stops: [
                    .init(color: Theme.ground.opacity(0), location: 0.45),
                    .init(color: Theme.ground.opacity(0.45), location: 0.7),
                    .init(color: Theme.ground.opacity(0.7), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        }
        // 0.63.0: the wave follows the mood whenever there's text, so it's scored (on the phone) whenever the player opens.
        .onAppear { library.refreshMood(for: library.pairedText(forAudio: bookID) ?? bookID) }
        .onChange(of: book.convertedCount) { _, _ in library.refreshMood(for: bookID) }
        .sheet(isPresented: $clipOpen, onDismiss: {
            if resumeAfterClip, active, !player.isPlaying { player.toggle(bookID: bookID) }
            resumeAfterClip = false
        }) {
            ClipSheet(bookID: bookID)
        }
        .sheet(item: $sheet, onDismiss: {
            // Night Glass opens after the Timer sheet closes, never on top of it.
            if nightGlassAfterSheet { nightGlassAfterSheet = false; nightGlass = true }
        }) { which in which.view(bookID: bookID, clouds: true) }
        .fullScreenCover(isPresented: $nightGlass) { NightGlassView(bookID: bookID) }
        .fullScreenCover(isPresented: $followPages) {
            if let textID = library.pairedText(forAudio: bookID) { PalimpsestView(bookID: textID).claudeAccessGate() }
        }
        .sheet(isPresented: $choosingVoice, onDismiss: { settings.markTipShown("chooseVoice") }) {
            VoiceSheet(firstListen: true, sampleText: library.passage(bookID: bookID, at: book.position))
                .presentationDetents([.medium, .large])
        }
        .task {
            // Before the very first listen, once: choose a voice. Not for anyone who has listened before, or has a voice.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            if audio == nil, settings.voiceIdentifier == nil, !settings.hasShownTip("chooseVoice"), !active,
               library.books.allSatisfy({ library.listenLog(for: $0.id).isEmpty }) {
                choosingVoice = true
            } else if !settings.hasShownTip("chooseVoice"), library.books.contains(where: { !library.listenLog(for: $0.id).isEmpty }) {
                settings.markTipShown("chooseVoice")
            }
        }
        .onChange(of: player.sleepTimer) { old, new in
            // Starting a sleep timer can open Night Glass on its own (a setting under Sleep timer).
            // Only when the reader starts it from the Timer sheet, not when a shake restarts a stopped timer.
            if old == .off, new != .off, settings.nightGlassWithTimer, active, sheet == .timer {
                nightGlassAfterSheet = true
                sheet = nil
            }
        }
        .bookActionAlerts(bookID: bookID, confirmReconvert: $confirmReconvert, confirmDelete: $confirmDelete) {
            // Close the screen behind first; the player goes with it. With nothing behind, just close the player.
            if let onDeleted { onDeleted() } else { dismiss() }
        }
        .sheet(isPresented: $showingBound) {
            // A linked set's finish is kept on the ebook, so its volume is there.
            let finishedID = library.pairedText(forAudio: bookID) ?? bookID
            NavigationStack {
                BookPageView(bookID: finishedID)
                    .navigationDestination(for: LibraryRoute.self) { route in
                        switch route {
                        case .book(let id): BookPageView(bookID: id)
                        case .reader(let id): BookView(bookID: id, onDeleted: { showingBound = false })
                        case .collection(.mostWanted): WantListView()
                        case .collection(let filter): CollectionView(filter: filter)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showingBound = false } }
                    }
            }
        }
        .sheet(item: $chatOpen) { opening in
            // A narrator's questions go to its ebook, where the text is.
            ChatView(bookID: library.pairedText(forAudio: bookID) ?? bookID, position: opening.position, quotedPassage: opening.quote,
                     initialPersona: opening.persona).claudeAccessGate()
        }
    }

    // MARK: Pieces

    private func topBar(_ book: Book) -> some View {
        HStack(alignment: .center, spacing: 4) {
            topControl("chevron.down", "Close") { dismiss() }
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                AirPlayButton()
                    .frame(width: 44, height: 36)
                    .accessibilityLabel("Speaker")
                Text("Speaker")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .accessibilityHidden(true)
            }
            .frame(minWidth: 64)
            Menu {
                BookMoreItems(bookID: bookID, open: { sheet = $0 },
                              askReconvert: { confirmReconvert = true }, askDelete: { confirmDelete = true },
                              ask: askAction, bedtime: { nightGlass = true })
            } label: {
                topLabel("ellipsis", "More")
            }
            .foregroundStyle(Theme.ink)
        }
        .padding(.top, 8)
    }

    private func topControl(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { topLabel(symbol, title) }
            .foregroundStyle(Theme.ink)
    }

    private func topLabel(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 32)
                .glass(Capsule())
            Text(title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .frame(minWidth: 64, minHeight: 44)
    }

    private func scrubber(_ book: Book, here: ReadingPosition, layout: [(page: Int, count: Int)],
                          times: (unitDone: Double, unitLeft: Double, bookLeft: Double)) -> some View {
        let count = layout.reduce(0) { $0 + $1.count }
        let current = SectionScrub.offset(of: here, in: layout)
        return VStack(spacing: 6) {
            if count > 1 {
                let shown = scrub ?? Double(min(current, count - 1))
                ThickScrubber(
                    value: shown, range: 0...Double(count - 1), step: 1,
                    label: "Place in this \(unit(book).lowercased())",
                    valueText: "Paragraph \(Int(shown) + 1) of \(count)" + (moodScore(at: here).map { ", \(MoodPalette.spoken($0))" } ?? ""),
                    onDrag: { scrub = $0 },
                    onCommit: { value in
                        player.go(to: SectionScrub.position(at: Int(value), in: layout), in: bookID)
                        scrub = nil
                    },
                    onCancel: { scrub = nil },
                    ribbon: ribbon(span: layout.isEmpty ? nil : layout[0].page...layout[layout.count - 1].page, count: count))
            } else {
                Capsule().fill(Theme.secondary.opacity(0.22)).frame(height: 10).frame(height: 44).accessibilityHidden(true)
            }
            HStack {
                Text(ListeningTime.label(times.unitDone))
                Spacer()
                Text("\(ListeningTime.label(times.bookLeft)) left in book")
                Spacer()
                Text("-" + ListeningTime.label(times.unitLeft))
            }
            .font(.footnote.weight(.medium).monospacedDigit())
            .foregroundStyle(Theme.ink.opacity(0.85))
            .accessibilityElement(children: .combine)
        }
    }

    private func controls(_ book: Book) -> some View {
        HStack {
            iconButton("backward.end.fill", size: 22, label: "Previous \(unit(book).lowercased())") {
                if active { player.previousPage() } else { move(book, pages: -1) }
            }
            Spacer()
            iconButton(audio == nil ? "gobackward" : "gobackward.15", size: 30,
                       label: audio == nil ? "Back one paragraph" : "Back 15 seconds") {
                if active { player.skipParagraphs(-1) } else { move(book, paragraphs: -1) }
            }
            Spacer()
            Button { Haptics.tap(.medium); player.toggle(bookID: bookID) } label: {
                Image(systemName: player.isListening(to: bookID) && player.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(PlayerStyle.onIndigo)
                    .frame(width: 84, height: 84)
                    .background(PlayerStyle.indigo, in: Circle())
                    .shadow(color: Look.shared.paper ? .clear : PlayerStyle.indigo.opacity(0.45), radius: 18, y: 8)
            }
            .disabled(book.convertedCount == 0)
            .accessibilityLabel(active && player.isPlaying ? "Pause" : "Listen")
            Spacer()
            iconButton(audio == nil ? "goforward" : "goforward.15", size: 30,
                       label: audio == nil ? "Forward one paragraph" : "Forward 15 seconds") {
                if active { player.skipParagraphs(1) } else { move(book, paragraphs: 1) }
            }
            Spacer()
            iconButton("forward.end.fill", size: 22, label: "Next \(unit(book).lowercased())") {
                if active { player.nextPage() } else { move(book, pages: 1) }
            }
        }
    }

    private func iconButton(_ name: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 52, height: 52)
        }
        .accessibilityLabel(label)
    }

    /// After the sleep timer: start from where it stopped, where the listener last touched, or the chapter.
    private func dozedCard(_ dozed: DozedOff, book: Book) -> some View {
        let chapterStart = library.section(for: bookID, page: dozed.lastTouched?.page ?? dozed.stopped.page)
            .map { ReadingPosition(page: $0.section.pages.lowerBound, chunk: 0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("You dozed off?")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { withAnimation { dozedHandled = true } } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .foregroundStyle(Theme.ink)
                .accessibilityLabel("Close")
            }
            Text("The sleep timer stopped the book \(dozed.stoppedAt.formatted(.relative(presentation: .named))). Pick up from:")
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
            if let drifted = dozed.drifted {
                dozedChoice("Where you drifted off", drifted)
            }
            if let touched = dozed.lastTouched, touched != dozed.drifted {
                dozedChoice("Where you were before", touched)
            }
            dozedChoice("Where the timer stopped", dozed.stopped)
            if let chapterStart, chapterStart != dozed.stopped, chapterStart != dozed.lastTouched {
                dozedChoice("The start of the \(library.sectionWord(for: bookID))", chapterStart)
            }
        }
        .padding(Spacing.l)
        .chrome()
    }

    private func dozedChoice(_ title: String, _ place: ReadingPosition) -> some View {
        Button(title) {
            library.setPosition(bookID: bookID, position: place)
            withAnimation { dozedHandled = true }
            player.play(bookID: bookID, from: place)
        }
        .buttonStyle(.tolstoySecondary)
    }

    /// Atmosphere's score where listening is, when mood colours are on.
    private func moodScore(at here: ReadingPosition) -> Double? {
        guard settings.moodColours, audio == nil else { return nil }
        return library.mood(for: bookID)?.score(at: here)
    }

    /// The chapter's mood wave whenever the scores line up with the paragraphs (0.63.0: no longer only with mood colours).
    private func ribbon(span: ClosedRange<Int>?, count: Int) -> [Double]? {
        guard let span, let mood = library.mood(for: bookID) else { return nil }
        let scores = mood.scores(pages: span)
        return scores.count == count ? scores : nil
    }

    /// 0.63.0: a narrated audiobook's chapter mood, borrowed from its linked ebook's matching chapter. Only when both
    /// have the same number of chapters, so the mood is never drawn from the wrong chapter.
    private func audioRibbon(_ audio: AudioInfo, chapter: Int) -> [Double]? {
        guard let textID = library.pairedText(forAudio: bookID), let mood = library.mood(for: textID) else { return nil }
        let sections = library.sections(for: textID)
        guard sections.count == audio.chapters.count, let section = sections[safe: chapter] else { return nil }
        let scores = mood.scores(pages: section.pages)
        return scores.count > 1 ? scores : nil
    }

    /// One row for everything else: Speed, Timer, Chapters, Clip and Notes. Each opens one thing.
    private func bottomRow(_ book: Book) -> some View {
        HStack(alignment: .top, spacing: 4) {
            bottomButton(title: "Speed", value: AppSettings.speedLabel(settings.speedMultiplier)) { sheet = .speed }
            bottomButton(title: timerTitle, systemImage: "moon.zzz", highlighted: player.sleepTimer != .off) { sheet = .timer }
            bottomButton(title: "Chapters", systemImage: "list.bullet") { sheet = .contents }
            bottomButton(title: "Clip", systemImage: "quote.opening") {
                resumeAfterClip = active && player.isPlaying
                if resumeAfterClip { player.toggle(bookID: bookID) }
                clipOpen = true
            }
            // 0.61.0: Notes directly; Ask, Voice, Listen log and About are in the one book menu at the top.
            bottomButton(title: "Notes", systemImage: "note.text") { sheet = .notes }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
        .padding(.top, 4)
    }

    private var timerTitle: String {
        guard player.sleepTimer != .off, let left = player.sleepRemaining else { return "Timer" }
        return ListeningTime.label(left)
    }

    /// Ask about this, opened where the reader or the narrator is; nil for an audiobook with no linked ebook.
    private var askAction: (() -> Void)? {
        guard let book = library.book(id: bookID) else { return nil }
        if !library.isAudio(bookID) {
            return { chatOpen = ChatOpening(position: position(book), quote: nil) }
        }
        guard let textID = library.pairedText(forAudio: bookID) else { return nil }
        return {
            library.syncPairedText(fromAudio: bookID)
            chatOpen = ChatOpening(position: library.book(id: textID)?.position ?? .start, quote: nil)
        }
    }

    private func bottomButton(title: String, systemImage: String? = nil, value: String? = nil,
                              highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                if let value {
                    Text(value).font(.headline.monospacedDigit())
                } else if let systemImage {
                    Image(systemName: systemImage).font(.title3)
                }
                Text(title).font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Theme.ink)
            .symbolVariant(highlighted ? .fill : .none)
            .fontWeight(highlighted ? .bold : .regular)
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .accessibilityLabel(value.map { "\(title), \($0)" } ?? title)
        .accessibilityShowsLargeContentViewer {
            Image(systemName: systemImage ?? "speedometer")
            Text(value.map { "\(title) \($0)" } ?? title)
        }
    }

    // MARK: Actions

    /// The narrator's place within the chapter, by time.
    private func audioScrubber(_ audio: AudioInfo) -> some View {
        let chapter = audio.chapter(at: seconds)
        let start = audio.start(of: chapter), end = max(audio.end(of: chapter), start + 1)
        let speed = max(settings.speedMultiplier, 0.1)
        return VStack(spacing: 6) {
            ThickScrubber(
                value: min(max(scrub ?? seconds, start), end), range: start...end, step: 15,
                label: "Place in this chapter",
                valueText: "\(ListeningTime.label((scrub ?? seconds) - start)) of \(ListeningTime.label(end - start))",
                onDrag: { scrub = $0 },
                onCommit: { value in
                    player.seek(toSeconds: value, in: bookID)
                    scrub = nil
                },
                onCancel: { scrub = nil },
                ribbon: audioRibbon(audio, chapter: chapter))
            HStack {
                Text(ListeningTime.label(max(0, (scrub ?? seconds) - start)))
                Spacer()
                Text("\(ListeningTime.label(max(0, audio.duration - seconds) / speed)) left in book")
                Spacer()
                Text("-" + ListeningTime.label(max(0, end - (scrub ?? seconds)) / speed))
            }
            .font(.footnote.weight(.medium).monospacedDigit())
            .foregroundStyle(Theme.ink.opacity(0.85))
            .accessibilityElement(children: .combine)
        }
    }

    private func move(_ book: Book, pages: Int = 0, paragraphs: Int = 0) {
        if let audio {
            // Not playing: move the saved place by chapters or 15 seconds.
            let chapter = audio.chapter(at: audio.seconds)
            let target: Double
            if paragraphs != 0 {
                target = audio.seconds + Double(paragraphs) * SpeechPlayer.narratorSkip
            } else if pages > 0 {
                target = audio.start(of: min(chapter + 1, audio.chapters.count - 1))
            } else {
                target = audio.seconds - audio.start(of: chapter) > 3 ? audio.start(of: chapter) : audio.start(of: max(chapter - 1, 0))
            }
            library.setAudioSeconds(target, for: bookID)
            return
        }
        let here = book.position
        let target: ReadingPosition
        if paragraphs != 0 {
            target = SpeechPlayer.position(book: book, from: here, movingParagraphs: paragraphs)
        } else if pages > 0 {
            target = SpeechPlayer.nextSectionStart(in: library.sections(for: bookID), from: here) ?? here
        } else {
            target = SpeechPlayer.previousSectionStart(in: library.sections(for: bookID), from: here)
        }
        library.setPosition(bookID: bookID, position: target)
    }

    private func saveMoment(_ book: Book) {
        // A narrator with its ebook (0.53.0): save on the ebook, at the synced place, with that passage.
        // 0.64.1: only a real ebook or scan; a paper-only copy has no text, so the moment stays on the audiobook.
        if let textID = library.pairedText(forAudio: bookID), !library.isPaperOnly(textID) {
            library.syncPairedText(fromAudio: bookID)
            if let text = library.book(id: textID) {
                let passage = library.passage(bookID: textID, at: text.position) ?? ""
                library.addNote(ReadingNote(kind: .moment, position: text.position, text: passage), to: textID)
            }
        } else {
            let here = position(book)
            var text = library.passage(bookID: bookID, at: here) ?? ""
            // An audiobook with no text: say where it was ("Chapter 21 · 12:04 in"), so the note isn't blank.
            if let audio, text.trimmingCharacters(in: .whitespacesAndNewlines).count < 40 {
                let seconds = active ? player.audioSeconds : audio.seconds
                let chapter = audio.chapter(at: seconds)
                let into = Int(max(0, seconds - audio.start(of: chapter)))
                let name = audio.chapters[safe: chapter]?.title ?? "Chapter \(chapter + 1)"
                text = "\(name) · \(into / 60):\(String(format: "%02d", into % 60)) in"
            }
            library.addNote(ReadingNote(kind: .moment, position: here, text: text), to: bookID)
        }
        withAnimation { saved = true }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(notification: .announcement, argument: "Saved to notes")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { saved = false }
        }
    }
}

/// The sentence being spoken with its current word lit. Its own view, so only it redraws word by word.
private struct LiveSentence: View {
    let bookID: UUID
    let here: ReadingPosition
    let open: () -> Void

    @Environment(SpeechPlayer.self) private var player
    @Environment(Library.self) private var library

    var body: some View {
        let text: AttributedString? = {
            if player.isActive(for: bookID), let spoken = player.spokenText {
                return ReadAlong.attributed(spoken, current: player.spokenRange, mark: PlayerStyle.indigo, ink: PlayerStyle.onIndigo)
            }
            return library.passage(bookID: bookID, at: here).map { AttributedString($0) }
        }()
        if let text {
            Button(action: open) {
                VStack(spacing: 6) {
                    Text(text)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.ink.opacity(0.95))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                    Text("Read along")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Read along")
            .accessibilityHint("Opens the text, following the voice")
        }
    }
}

/// The current word, lit inside the words being spoken.
enum ReadAlong {
    static func attributed(_ text: String, current: NSRange?, mark: Color, ink: Color) -> AttributedString {
        var result = AttributedString(text)
        guard let current, let range = Range(current, in: text),
              let lower = AttributedString.Index(range.lowerBound, within: result),
              let upper = AttributedString.Index(range.upperBound, within: result) else { return result }
        result[lower..<upper].backgroundColor = mark
        result[lower..<upper].foregroundColor = ink
        return result
    }
}

/// Apple's speaker and AirPlay picker.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .label
        view.activeTintColor = UIColor(PlayerStyle.indigo)
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// Maps the scrubber across a whole chapter: every paragraph of every converted page in it, in order.
enum SectionScrub {
    static func layout(book: Book, pages: ClosedRange<Int>) -> [(page: Int, count: Int)] {
        pages.compactMap { i in
            guard let text = book.pages[safe: i]?.text else { return nil }
            return (i, max(ListeningTime.cachedParagraphs(in: text), 1))
        }
    }

    static func offset(of position: ReadingPosition, in layout: [(page: Int, count: Int)]) -> Int {
        var offset = 0
        for entry in layout {
            if entry.page == position.page { return offset + min(position.chunk, entry.count - 1) }
            if entry.page > position.page { return offset }
            offset += entry.count
        }
        return max(offset - 1, 0)
    }

    static func position(at offset: Int, in layout: [(page: Int, count: Int)]) -> ReadingPosition {
        var left = max(offset, 0)
        for entry in layout {
            if left < entry.count { return ReadingPosition(page: entry.page, chunk: left) }
            left -= entry.count
        }
        guard let last = layout.last else { return .start }
        return ReadingPosition(page: last.page, chunk: last.count - 1)
    }
}

extension EnvironmentValues {
    /// True inside a book's sheets, which sit on frosted glass over the book's cover.
    @Entry var glassSheet: Bool = false
}

/// A screen's ground: the solid theme color, or nothing inside a glass sheet so the frosted cover shows.
struct SheetGround: View {
    @Environment(\.glassSheet) private var glass
    var body: some View {
        if glass { Color.clear } else { Theme.ground.ignoresSafeArea() }
    }
}

/// Behind the player's sheets: the player's colour clouds under frosted glass (solid with Reduce Transparency).
struct CloudSheetBackdrop: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency || Look.shared.paper {
            Theme.ground.ignoresSafeArea()
        } else {
            ZStack {
                CloudBackdrop(bookID: bookID, title: library.book(id: bookID)?.title ?? "")
                Rectangle().fill(.regularMaterial).ignoresSafeArea()
            }
        }
    }
}

/// Behind a book's sheets: its blurred cover under frosted glass.
struct BookSheetBackdrop: View {
    let bookID: UUID
    @Environment(Library.self) private var library

    var body: some View {
        if Look.shared.paper {
            Theme.ground.ignoresSafeArea()
        } else {
            ZStack {
                CoverBackdrop(bookID: bookID, title: library.book(id: bookID)?.title ?? "")
                Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            }
            .environment(\.colorScheme, .dark)
        }
    }
}

extension View {
    /// Frosted glass over the book's cover, for the sheets a book opens. From the player (`clouds`), the sheets
    /// match it: light or dark with the phone, frosted over the same colour clouds.
    @ViewBuilder
    func bookSheetStyle(bookID: UUID, clouds: Bool = false) -> some View {
        if clouds {
            self
                .scrollContentBackground(.hidden)
                .environment(\.glassSheet, true)
                .presentationBackground { CloudSheetBackdrop(bookID: bookID) }
                .presentationCornerRadius(28)
        } else {
            self
                .scrollContentBackground(.hidden)
                .environment(\.glassSheet, true)
                // The glass is dark in light and dark appearance alike, so the text is set for dark (Matte: paper).
                .darkUnlessPaper()
                .presentationBackground { BookSheetBackdrop(bookID: bookID) }
                .presentationCornerRadius(28)
        }
    }
}
