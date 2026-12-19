import SwiftUI

/// What opens when you tap a cover: one page per title (0.62.0), over its own cover, washed light. Progress across
/// every copy, the four things you do most, one suggested next step, each copy and where you are in it, your notes,
/// the story so far, talks and chapters, and your history with the book.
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
    @State private var printTarget: PlayerTarget?
    @State private var nextBook: UUID?
    @State private var edition: EditionCheck.Verdict?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // 0.62.0: one page per title. An audiobook with an ebook opens as the ebook's page, a paper-only book
        // linked to an audiobook as the audiobook's, so every copy leads to the same page.
        let shown = library.titleID(for: bookID)
        if shown != bookID {
            BookPageView(bookID: shown)
        } else if library.isPaperOnly(bookID) {
            // A book owned only on paper has no file to read or play.
            PrintBookView(bookID: bookID)
        } else if let book = library.book(id: bookID) {
            content(book)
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
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The copy Talk and the shadow study use (0.69.5): converted text first, then the audiobook, then this book.
    private var talkID: UUID {
        let s = summary()
        if let text = s.textID, (library.book(id: text)?.convertedCount ?? 0) > 0 { return text }
        return s.audioID ?? bookID
    }

    private func summary() -> TitleSummary {
        let audio = isAudio ? bookID : narratorID
        let live: Double? = audio.flatMap { player.isActive(for: $0) ? player.audioSeconds : nil }
        return library.titleSummary(for: bookID, speed: settings.speedMultiplier, liveAudioSeconds: live)
    }

    private func content(_ book: Book) -> some View {
        let position = here(book)
        let s = summary()
        let next = TitleSummary.next(s, nextInOrder: library.nextInOrder(after: bookID))
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(book, summary: s)
                actionRow(book, summary: s, position: position)
                nextCard(book, summary: s, step: next, position: position)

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

                if !book.isFullyConverted || conversion.isConverting(bookID), !isAudio {
                    conversionCard(book)
                }
                // Only when some pages were hard to read on the iPhone: that's when Claude helps.
                if !library.onPhone(for: bookID).unsure.isEmpty, !conversion.isConverting(bookID) {
                    onPhoneCard(book)
                }
                if showWidgetTip, book.convertedCount > 0 {
                    OneTimeTip(tip: .widget)
                }

                // Finished: your notes come first, then the bound volume.
                if case .finished = s.stage {
                    notesSection
                    BoundView(bookID: bookID)
                    copiesSection(s)
                } else {
                    copiesSection(s)
                    notesSection
                }
                inThisBook(book, summary: s, position: position)
                historySection(book, position: position)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background { CoverBackdrop(bookID: bookID, title: book.title, light: true) }
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        // 0.69.1: no grey band under the status bar over the cover.
        .noTopScrollEdge()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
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
            } else if active {
                MiniPlayer(book: book, openPlayer: { openPlayer(bookID) }, talk: {
                    chatOpen = ChatOpening(position: here(book), quote: nil)
                }, canTalk: !isAudio)
            }
        }
        .navigationDestination(isPresented: $readAlong) {
            // Closing the book page also closes the reader above it.
            BookView(bookID: bookID, onDeleted: { dismiss() })
        }
        .navigationDestination(item: $nextBook) { id in
            BookPageView(bookID: id)
        }
        .fullScreenCover(item: $playerTarget) { target in
            PlayerView(bookID: target.id, onReadAlong: isAudio ? nil : { readAlong = true }, onDeleted: { dismiss() })
                .claudeAccessGate()
        }
        .sheet(isPresented: $findingEdition) { FindEditionSheet(bookID: bookID).bookSheetStyle(bookID: bookID) }
        .sheet(isPresented: $editingDetails) { EditDetailsSheet(bookID: bookID) }
        .sheet(item: $chatOpen) { opening in
            ChatView(bookID: talkID, position: opening.position, quotedPassage: opening.quote,
                     initialPersona: opening.persona).claudeAccessGate()
        }
        .sheet(isPresented: $showShadowStudy) { ShadowStudyEntry(bookID: talkID).bookSheetStyle(bookID: bookID).claudeAccessGate() }
        .sheet(isPresented: $showContents) { ContentsSheet(bookID: bookID).bookSheetStyle(bookID: bookID).claudeAccessGate() }
        .sheet(isPresented: $notesOpen) { NotesView(bookID: bookID) }
        .sheet(item: $moreSheet) { which in which.view(bookID: bookID) }
        .sheet(item: $printTarget) { target in PlayerSheet.print.view(bookID: target.id) }
        .bookActionAlerts(bookID: bookID, confirmReconvert: $confirmReconvert, confirmDelete: $confirmDelete) {
            dismiss()
        }
        .onAppear {
            showWidgetTip = settings.hasShownTip(Tip.playerVoice.rawValue)
            library.markOpened(bookID)
            authorName = library.chat(for: bookID).authorName
        }
        .task(id: bookID) { edition = await library.quickEditionVerdict(for: bookID) }
    }

    @State private var notesOpen = false
    /// Decided once per visit, so the widget tip waits for a visit after the player has been seen.
    @State private var showWidgetTip = false

    // MARK: Header

    private func header(_ book: Book, summary s: TitleSummary) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        return VStack(alignment: .leading, spacing: 14) {
            layout {
                ZStack {
                    Circle().inset(by: 4.5).stroke(Theme.ink.opacity(0.12), lineWidth: 9)
                    Circle().inset(by: 4.5)
                        .trim(from: 0, to: s.stage == .notStarted ? 0 : max(0.01, isFinishedStage(s) ? 1 : s.fraction))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    BookCover(title: book.title, pdfURL: library.titleCoverURL(for: bookID), width: 66)
                }
                .frame(width: 136, height: 136)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(bigLine(s))
                        .font(.system(.largeTitle, design: .default).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    ForEach(smallLines(s), id: \.self) { line in
                        Text(line).font(.subheadline).foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.system(.title, design: .serif).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let author = library.author(of: bookID) ?? authorName, !author.isEmpty {
                    Text(author).font(.body).foregroundStyle(Theme.secondary)
                }
            }
        }
        .padding(.top, 8)
    }

    private func isFinishedStage(_ s: TitleSummary) -> Bool {
        if case .finished = s.stage { return true }
        return false
    }

    private func bigLine(_ s: TitleSummary) -> String {
        switch s.stage {
        case .finished: return "Finished"
        case .notStarted: return "Not started"
        case .reading: return "\(Int((s.fraction * 100).rounded()))%"
        }
    }

    private func smallLines(_ s: TitleSummary) -> [String] {
        switch s.stage {
        case .finished(let date):
            var lines = [date.formatted(date: .abbreviated, time: .omitted)]
            let notes = library.titleNotes(for: bookID).count
            if notes > 0 { lines.append(Plural.count(notes, "note", "notes")) }
            return lines
        case .notStarted:
            var lines: [String] = []
            if let total = s.audioSeconds { lines.append("\(ListeningTime.short(total)) to listen") }
            if let pages = s.paperPages { lines.append("\(pages) pages in print") }
            if lines.isEmpty, let left = s.secondsLeft { lines.append("about \(ListeningTime.label(left))") }
            return lines
        case .reading:
            var lines: [String] = []
            if s.lines.count > 1 { lines.append("across your copies") }
            if let left = s.secondsLeft, left > 0 {
                lines.append("about \(ListeningTime.label(left)) to go")
                let sittings = library.titleSittings(for: bookID).map(\.sitting)
                if let pace = TitleSummary.pace(secondsLeft: left, sittings: sittings) {
                    lines.append(TitleSummary.paceLine(pace))
                }
            }
            return lines
        }
    }

    // MARK: Actions

    private struct Action: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let run: () -> Void
    }

    private func actions(_ book: Book, summary s: TitleSummary, position: ReadingPosition) -> [Action] {
        var out: [Action] = []
        let hasText = s.textID == bookID && book.convertedCount > 0
        if s.audioID != nil || hasText {
            out.append(Action(id: "listen", title: "Listen", symbol: "headphones") { listen(book, summary: s, position: position) })
        }
        if hasText {
            out.append(Action(id: "read", title: "Read", symbol: "book") { readAlong = true })
        }
        if let paper = s.paperID {
            out.append(Action(id: "print", title: "Paper", symbol: "book.closed") { printTarget = PlayerTarget(id: paper) })
        }
        // 0.69.5 (Graham, 2026-12-19): Talk always opens the author chat. With no ebook it used to open the shadow
        // study, and on a paper copy that dead-ended at "Convert the first pages". The chat runs on the copy with the
        // most in it: the text, else the audiobook (its chapter names and place), else this one.
        if hasText || library.kind(of: book) == .book {
            out.append(Action(id: "ask", title: "Talk", symbol: "bubble.left") {
                chatOpen = ChatOpening(position: hasText ? position : (s.audioID.flatMap { library.book(id: $0)?.position } ?? position),
                                       quote: nil, persona: .author)
            })
        }
        out.append(Action(id: "note", title: "Notes", symbol: "pencil") { notesOpen = true })
        return Array(out.prefix(4))
    }

    private func actionRow(_ book: Book, summary s: TitleSummary, position: ReadingPosition) -> some View {
        let list = actions(book, summary: s, position: position)
        let columns = typeSize.isAccessibilitySize ? 2 : max(list.count, 1)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, action in
                let primary = index == 0
                Button(action: action.run) {
                    VStack(spacing: 6) {
                        Image(systemName: action.symbol).font(.title3).accessibilityHidden(true)
                        Text(action.title).font(.footnote.weight(.semibold))
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(primary ? Theme.onAccent : Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .padding(.vertical, 4)
                    .background(primary ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surface.opacity(0.72)),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func listen(_ book: Book, summary s: TitleSummary, position: ReadingPosition) {
        if let audio = s.audioID {
            if !(player.isActive(for: audio) && player.isPlaying) {
                let textAhead = (s.line { $0 == .epub || $0 == .scan }?.fraction ?? 0) > (s.line { $0 == .audiobook }?.fraction ?? 0)
                if s.textID == bookID, textAhead, let start = library.narratorStart(forText: bookID) {
                    player.playNarrator(bookID: start.audioID, atSeconds: start.seconds)
                } else if let audioBook = library.book(id: audio) {
                    player.play(bookID: audio, from: audioBook.position)
                }
            }
            openPlayer(audio)
        } else {
            if !(active && player.isPlaying) { player.play(bookID: bookID, from: position) }
            openPlayer(bookID)
        }
    }

    // MARK: Next

    private func nextCard(_ book: Book, summary s: TitleSummary, step: TitleSummary.NextStep, position: ReadingPosition) -> some View {
        let (label, text, primary, secondary) = nextWords(book, summary: s, step: step)
        return VStack(alignment: .leading, spacing: 12) {
            Text(label).font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(Theme.ground.opacity(0.75))
            Text(text).font(.title3).foregroundStyle(Theme.ground).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { nextButtons(primary, secondary, book: book, summary: s, step: step, position: position) }
                VStack(spacing: 8) { nextButtons(primary, secondary, book: book, summary: s, step: step, position: position) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func nextButtons(_ primary: String?, _ secondary: String?, book: Book, summary s: TitleSummary,
                             step: TitleSummary.NextStep, position: ReadingPosition) -> some View {
        if let primary {
            Button { runNext(step, primary: true, book: book, summary: s, position: position) } label: {
                Text(primary).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.ground, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        if let secondary {
            Button { runNext(step, primary: false, book: book, summary: s, position: position) } label: {
                Text(secondary).font(.body).foregroundStyle(Theme.ground)
                    .padding(.horizontal, 16).frame(minHeight: 46)
                    .overlay(Capsule().stroke(Theme.ground.opacity(0.4), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    private func nextWords(_ book: Book, summary s: TitleSummary, step: TitleSummary.NextStep)
        -> (String, String, String?, String?) {
        let paperName = s.line { $0.isPaper }?.copy.name.lowercased() ?? "paper copy"
        switch step {
        case .start:
            let names = s.lines.map { $0.copy.name.lowercased() }
            if names.count > 1 {
                return ("START", "Start with any copy. Your place shows here for each one.",
                        s.audioID != nil ? "Start listening" : (s.textID == bookID ? "Start reading" : "Paper copy"),
                        s.audioID != nil && s.textID == bookID ? "Read" : (s.audioID != nil && s.paperID != nil ? "Paper copy" : nil))
            }
            return ("START", "Ready when you are.",
                    s.audioID != nil || s.textID == bookID ? "Start listening" : "Paper copy",
                    s.textID == bookID && book.convertedCount > 0 ? "Read" : nil)
        case .listenFromPaper(let page, _):
            return ("NEXT", "Your \(paperName) is ahead, at page \(page). Pick up the audiobook there?",
                    "Listen from about p. \(page)", audioPlace(s))
        case .paperBehind(let page):
            return ("NEXT", "You've heard further than you've read in print. In your \(paperName) that's about page \(page).",
                    "Keep listening", "Mark p. \(page)")
        case .resume:
            if let audio = s.line({ $0 == .audiobook }), audio.fraction > 0 {
                return ("NEXT", "Pick up at \(audio.place).", "Keep listening",
                        s.textID == bookID && book.convertedCount > 0 ? "Read" : nil)
            }
            if let text = s.line({ $0 == .epub || $0 == .scan }), text.fraction > 0 {
                return ("NEXT", "Pick up at \(text.place).", "Keep reading", "Listen")
            }
            if let paper = s.line({ $0.isPaper }) {
                return ("NEXT", "You're at \(paper.place) in print.", "Log a sitting", nil)
            }
            return ("NEXT", "Carry on where you left off.", "Continue", nil)
        case .playNext(let id):
            let title = library.book(id: id)?.title ?? "the next book"
            return ("PLAY NEXT", "Next in your reading order: \(title).", "Open \(title)", nil)
        case .finished:
            return ("FINISHED", "Nothing else is waiting in your reading order.", "Choose what's next", nil)
        }
    }

    private func audioPlace(_ s: TitleSummary) -> String? {
        guard let audio = s.line({ $0 == .audiobook }), audio.fraction > 0, audio.place.hasPrefix("chapter") else { return nil }
        return audio.place.components(separatedBy: " of ").first?.capitalized
    }

    private func runNext(_ step: TitleSummary.NextStep, primary: Bool, book: Book, summary s: TitleSummary, position: ReadingPosition) {
        switch step {
        case .start:
            if primary {
                if s.audioID != nil || s.textID == bookID { listen(book, summary: s, position: position) }
                else if let paper = s.paperID { printTarget = PlayerTarget(id: paper) }
            } else if s.audioID != nil && s.textID == bookID {
                readAlong = true
            } else if let paper = s.paperID {
                printTarget = PlayerTarget(id: paper)
            }
        case .listenFromPaper(_, let seconds):
            guard let audio = s.audioID else { return }
            if primary { player.playNarrator(bookID: audio, atSeconds: seconds) }
            else if let audioBook = library.book(id: audio) { player.play(bookID: audio, from: audioBook.position) }
            openPlayer(audio)
        case .paperBehind(let page):
            if primary { listen(book, summary: s, position: position) }
            else if let paper = s.paperID {
                library.logPrint(bookID: paper, minutes: 0, upTo: page)
            }
        case .resume:
            let audioStarted = (s.line({ $0 == .audiobook })?.fraction ?? 0) > 0
            let textStarted = (s.line({ $0 == .epub || $0 == .scan })?.fraction ?? 0) > 0
            if audioStarted {
                if primary { listen(book, summary: s, position: position) } else { readAlong = true }
            } else if textStarted {
                if primary { readAlong = true } else { listen(book, summary: s, position: position) }
            } else if let paper = s.paperID {
                printTarget = PlayerTarget(id: paper)
            } else {
                listen(book, summary: s, position: position)
            }
        case .playNext(let id):
            nextBook = library.titleID(for: id)
        case .finished:
            dismiss()
        }
    }

    // MARK: Copies

    private func copiesSection(_ s: TitleSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Your copies")
            ForEach(s.lines) { line in
                Button { openCopy(line.copy) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: line.copy.symbol).foregroundStyle(Theme.accent).frame(width: 24)
                            .padding(.top, 2).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.copy.name).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(line.place).font(.subheadline).foregroundStyle(Theme.secondary)
                            if let note = line.note {
                                Text(note).font(.footnote).foregroundStyle(Theme.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 8)
                        if line.fraction > 0 {
                            Text("\(Int((line.fraction * 100).rounded()))%").font(.subheadline.monospacedDigit())
                                .foregroundStyle(Theme.accent)
                        }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.secondary).padding(.top, 4).accessibilityHidden(true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(line.copy.name), \(line.place)\(line.note.map { ", " + $0 } ?? "")")
            }
            // The copy this title is missing, if any: one search, free first.
            if !library.isPaperOnly(bookID), library.partner(of: bookID) == nil {
                missingRow(isAudio ? "Ebook" : "Audiobook", isAudio ? "book" : "headphones",
                           detail: "Not in your library", action: "Get") { findingEdition = true }
            }
            if s.paperID == nil, library.book(id: bookID).map({ library.kind(of: $0) == .book }) == true {
                missingRow("On paper", "book.closed", detail: "Have it in print? Add it here", action: "Add") {
                    printTarget = PlayerTarget(id: s.textID ?? s.audioID ?? bookID)
                }
            }
            editionLine
        }
    }

    private func missingRow(_ name: String, _ symbol: String, detail: String, action: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Theme.secondary).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(Theme.secondary)
                    Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Text(action).font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name): \(detail). \(action)")
    }

    @ViewBuilder private var editionLine: some View {
        if library.linkedCopies(of: bookID).count > 1 {
            if library.editionMarkedFine(bookID) {
                Label("You marked these editions as fine", systemImage: "checkmark.seal")
                    .font(.footnote).foregroundStyle(Theme.accent).padding(.horizontal, 4)
            } else if let edition {
                switch edition {
                case .same:
                    Label("Same edition across your copies", systemImage: "checkmark.seal")
                        .font(.footnote).foregroundStyle(Theme.accent).padding(.horizontal, 4)
                case .different(let reasons):
                    Label("Different editions. \(reasons.first ?? "")", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.warning).padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                case .unknown:
                    EmptyView()
                }
            }
        }
    }

    private func openCopy(_ copy: LinkedCopy) {
        switch copy.kind {
        case .audiobook: openPlayer(copy.bookID)
        case .epub, .scan:
            if copy.bookID == bookID { readAlong = true } else { nextBook = copy.bookID }
        case .paper: printTarget = PlayerTarget(id: copy.bookID)
        }
    }

    // MARK: Notes

    @ViewBuilder private var notesSection: some View {
        let notes = library.titleNotes(for: bookID)
        if let newest = notes.first {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    sectionTitle("Your notes · \(notes.count)")
                    Spacer()
                    Button("See all") { notesOpen = true }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                Button { notesOpen = true } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(newest.text).font(.system(.body, design: .serif)).foregroundStyle(Theme.ink)
                            .lineLimit(5).multilineTextAlignment(.leading)
                        if let own = newest.note, !own.isEmpty {
                            Text(own).font(.subheadline).foregroundStyle(Theme.ink).lineLimit(3)
                        }
                        Text("\(newest.kind == .highlight ? "Highlight" : "Saved moment") · \(newest.createdAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(Theme.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: In this book

    private func inThisBook(_ book: Book, summary s: TitleSummary, position: ReadingPosition) -> some View {
        let sections = library.sections(for: bookID)
        let now = BookSections.index(of: position.page, in: sections) ?? 0
        let hasText = s.textID == bookID && book.convertedCount > 0
        let isBook = library.kind(of: book) == .book
        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("In this book")
            if hasText, !isFinishedStage(s) {
                StorySoFarCard(bookID: bookID)
            }
            VStack(spacing: 0) {
                if hasText {
                    rowButton("Talks", detail: talksLine()) {
                        chatOpen = ChatOpening(position: position, quote: nil, persona: .author)
                    }
                }
                if isBook {
                    rowButton("Shadow study", detail: library.shadowStudy(for: bookID) != nil ? "continue" : "guess what each chapter holds") {
                        showShadowStudy = true
                    }
                }
                if !sections.isEmpty {
                    rowButton("Chapters", detail: "\(sections.count) · you're in \(now + 1)") { showContents = true }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func talksLine() -> String {
        let chat = library.chat(for: bookID)
        let replies = chat.messages.filter { $0.speaker == .persona }
        guard let last = chat.messages.last else { return "ask the author or Jung" }
        let author = ChatPersona.author.displayName(authorName: authorName)
        let withAuthor = replies.filter { ($0.persona ?? .author) == .author }.count
        let withJung = replies.filter { $0.persona == .jung }.count
        var parts: [String] = []
        if withAuthor > 0 { parts.append("\(withAuthor) with \(author == "The author" ? "the author" : author)") }
        if withJung > 0 { parts.append("\(withJung) with Jung") }
        parts.append("last \(last.date.formatted(date: .abbreviated, time: .omitted))")
        return parts.joined(separator: " · ")
    }

    private func rowButton(_ title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body).foregroundStyle(Theme.ink)
                    Text(detail).font(.subheadline).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline.opacity(0.35)).frame(height: 1).padding(.leading, 14) }
    }

    // MARK: History

    @ViewBuilder
    private func historySection(_ book: Book, position: ReadingPosition) -> some View {
        let all = library.titleSittings(for: bookID).filter { $0.sitting.duration >= 60 }
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("History")
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(all.prefix(5))) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(entry.sitting.start.formatted(.dateTime.month(.abbreviated).day()))
                                .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondary)
                                .frame(minWidth: 56, alignment: .leading)
                            Text("\(historyVerb(entry.bookID)) \(ListeningTime.short(entry.sitting.duration))")
                                .font(.subheadline).foregroundStyle(Theme.ink)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                let own = library.sittings(for: bookID)
                if own.contains(where: { $0.duration >= 60 }), !library.isFinished(bookID) {
                    StrataView(sittings: own,
                               progress: Double(position.page + 1) / Double(max(book.pageCount, 1)),
                               moments: library.notes(for: bookID).filter { $0.kind == .moment }.map(\.createdAt)) { sitting in
                        goBack = sitting
                    }
                    .frame(height: 120)
                    Text("Touch and hold, then drag across to find a sitting; let go to go back there.")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            .confirmationDialog(goBack.map { "Go back to \(SittingLog.label($0))?" } ?? "",
                                isPresented: Binding(get: { goBack != nil }, set: { if !$0 { goBack = nil } }),
                                titleVisibility: .visible, presenting: goBack) { sitting in
                Button("Go back there") { player.go(to: sitting.to, in: bookID) }
            }
        }
    }

    private func historyVerb(_ id: UUID) -> String {
        if library.isAudio(id) { return "Listened" }
        if library.isPaperOnly(id) { return "Read in print" }
        return "Read"
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.headline).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 4)
    }

    private func openPlayer(_ id: UUID) {
        playerTarget = PlayerTarget(id: id)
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
                Button("Convert \(Plural.count(unsure.count, "hard page", "hard pages")) with Claude · \(ConvertCost.short(ConvertCost.estimate(pages: unsure.count, model: settings.model)))") {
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

}
