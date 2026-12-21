import SwiftUI
import AVFoundation

/// Home (from 0.51.0; 0.64.0 layout): what you need at a glance. Keep going as a small book page (cover wash, ring,
/// Listen, Read, In print, Talk; Catch up when your paper copy is ahead), Also reading, Needs you, Short on time?,
/// In progress, Up next and This week. Sections with nothing to say don't show. Everything here is worked out on the phone.
struct HomeView: View {
    /// Opens the You tab (This week's details).
    var openYou: () -> Void = {}
    /// Opens the Library tab (shelf suggestions are reviewed there).
    var openLibrary: () -> Void = {}
    /// 0.67.0: the + on Home opens Add a book on the Library.
    var addBook: () -> Void = {}
    /// Opens the full player for the book that's loaded.
    var openPlayer: (UUID) -> Void = { _ in }

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(SpeechPlayer.self) private var player
    @Environment(ConversionQueue.self) private var conversion
    @Environment(ShelfSuggestionQueue.self) private var shelfSuggestions

    @State private var path: [LibraryRoute] = []
    @State private var route = AudioRoute.current()
    @State private var chapterTitle: String?
    /// 0.69.1: the narrator's name from the audiobook's tags, when it has one.
    @State private var narratorName: String?
    @State private var chapterLeft: Double?
    @State private var bookLeft: Double?
    @State private var narrated = false
    @State private var linkable: [(text: UUID, audio: UUID)] = []
    /// Audible books of the reader's own not in Tolstoy as audiobooks yet (0.61.3).
    @State private var notBackedUp = 0
    @State private var goBackup = false
    /// Audiobooks that could link by themselves with their only matching copy, and the last links made (0.61.10).
    @State private var linkReady = 0
    /// 0.68.0: books in the reader's folder that aren't in Tolstoy, found when Home opens.
    @State private var folderFound: AudioStorage.FolderScan?
    /// 0.73.0: numbered pieces that came in as books of their own.
    @State private var looseParts = 0
    @State private var showingParts = false
    @State private var showingFolderScan: AudioStorage.FolderScan?
    @State private var linkedNow: [(audio: UUID, text: UUID)] = []
    @State private var unsolvedEditions = 0
    @State private var lastChat: LastChat?
    @State private var chatOpen: LastChat?
    @State private var goTalk = false
    @State private var goLibraryChat = false
    @State private var goShort = false
    @State private var goEditions = false
    @State private var goMissing = false
    @State private var tidying = false
    @State private var showingJobs = false
    @State private var showingTidy = false
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 0.64.0: the book picked from Also reading.
    @State private var picked: UUID?

    struct LastChat: Identifiable {
        let id = UUID()
        /// Nil for the conversation about the whole library.
        let bookID: UUID?
        let persona: ChatPersona
        let who: String
        let title: String
        let text: String
        let date: Date
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                // 0.61.11: lazy, as the Library is, so switching to Home doesn't hold up the tab bar's animation.
                LazyVStack(alignment: .leading, spacing: 0) {
                    // 0.64.0: a small date line and today's time in place of the big title.
                    HStack(alignment: .firstTextBaseline) {
                        Text(Date(), format: .dateTime.weekday(.wide).month(.wide).day())
                        Spacer()
                        if let today = todaySeconds, today >= 60 { Text("\(ListeningTime.short(today)) today") }
                        if !library.books.isEmpty {
                            Button(action: addBook) {
                                Image(systemName: "plus")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Add a book")
                        }
                    }
                    .font(.subheadline).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 20).padding(.top, 8)
                    .accessibilityElement(children: .contain)
                    if let book = current {
                        header("Keep going", "play")
                        keepGoing(book).padding(.horizontal, 16)
                        alsoReading(book)
                    } else if library.books.isEmpty {
                        header("Start", "plus")
                        Button { addBook() } label: {
                            Label("Add your first book", systemImage: "doc.badge.plus").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.tolstoyPrimary)
                        .padding(.horizontal, 16)
                        Text("An audiobook you own, or a book you have as a file.")
                            .font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 20).padding(.top, 6)
                    }
                    if let book = current, !library.isPaperOnly(book.id) {
                        header("Short on time?", "clock")
                        timeChips(book).padding(.horizontal, 16)
                    }
                    whatsNew
                    upNext
                    thisWeek
                    tidyPrompt
                }
                .padding(.bottom, 24)
                // 0.66.0: the book's cover behind the top of Home, like a profile picture; the card sits on glass
                // over it. It scrolls with the page and fades to the ground above Needs you.
                .background(alignment: .top) {
                    if let book = current {
                        // Starts far above the screen so a pull-down never shows its top edge (design review).
                        // 0.71.0 (Graham, 2026-12-20): colour clouds from the book's cover again, not the cover itself.
                        TitleClouds(bookID: book.id, title: book.title, fadeFrom: 1)
                            .overlay(alignment: .top) {
                                // Ground-coloured wash from far above the screen down to just under the date line,
                                // so the date reads on the cover. 0.69.4: it runs up under the status bar too; it
                                // used to start at the date line, which left the clock's strip brighter than the
                                // page (Graham's "strip at the top").
                                LinearGradient(stops: [
                                    .init(color: Theme.ground.opacity(0.3), location: 0),
                                    .init(color: Theme.ground.opacity(0.3), location: 0.8),
                                    .init(color: Theme.ground.opacity(0), location: 1),
                                ], startPoint: .top, endPoint: .bottom)
                                    .frame(height: 600)
                            }
                            .frame(height: 960)
                            .mask(LinearGradient(stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.74),
                                .init(color: .clear, location: 1),
                            ], startPoint: .top, endPoint: .bottom))
                            .offset(y: -480)
                            .allowsHitTesting(false)
                    }
                }
            }
            .background(Theme.ground.ignoresSafeArea())
            // 0.69.1: no soft band at the top edge over the cover (iOS 26 draws one under the status bar).
            .noTopScrollEdge()
            .navigationTitle("Home")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .book(let id): BookPageView(bookID: id)
                case .collection(.mostWanted): WantListView()
                case .collection(let filter): CollectionView(filter: filter)
                case .reader(let id): BookView(bookID: id, onDeleted: { path = [] })
                }
            }
            .navigationDestination(isPresented: $goTalk) { TalkView(embedded: true, preselect: current?.id).claudeAccessGate() }
            .navigationDestination(isPresented: $goShort) { ShortReadsView() }
            .navigationDestination(isPresented: $goBackup) { AudibleBackupView() }
            .onChange(of: goBackup) { _, open in if !open { Task { await lookForWork() } } }
            .navigationDestination(isPresented: $goEditions) { EditionsView().claudeAccessGate() }
            .navigationDestination(isPresented: $goMissing) { MissingAudiobooksView().claudeAccessGate() }
            .onChange(of: goMissing) { _, open in if !open { Task { await lookForWork() } } }
            .sheet(isPresented: $tidying) { TidyTitlesSheet() }
            .sheet(item: $showingFolderScan, onDismiss: { Task { await lookForWork() } }) { FolderScanSheet(scan: $0) }
            .sheet(isPresented: $showingParts, onDismiss: { Task { await lookForWork() } }) { LoosePartsSheet() }
            .sheet(isPresented: $showingTidy) {
                NavigationStack {
                    ScrollView { needsYou.padding(.vertical, 12) }
                        .background(Theme.ground)
                        .navigationTitle("Tidy up")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingTidy = false } } }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showingJobs) {
                NavigationStack {
                    ScrollView { JobsPanel().padding(16) }
                        .background(Theme.ground)
                        .navigationTitle("In progress")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingJobs = false } } }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $chatOpen, onDismiss: { loadChat() }) { c in
                if let id = c.bookID {
                    ChatView(bookID: id, position: nil, quotedPassage: nil, initialPersona: c.persona).claudeAccessGate()
                }
            }
            .sheet(item: $printFor) { target in PlayerSheet.print.view(bookID: target.id) }
            .onChange(of: player.bookID) { _, _ in picked = nil }
            .navigationDestination(isPresented: $goLibraryChat) { LibraryChatView().claudeAccessGate() }
            .onChange(of: goLibraryChat) { _, open in if !open { loadChat() } }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
                route = AudioRoute.current()
            }
            .task(id: placeKey) { await measure() }
            .task(id: library.books.count) { await lookForWork(onAppear: true) }
            .task(id: library.audible?.imported) {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                notBackedUp = library.audibleNotBackedUp.count
        looseParts = LooseParts.groups(library: library, storage: AudioStorage.shared).reduce(0) { $0 + $1.bookIDs.count }
            }
            .onAppear { route = AudioRoute.current(); loadChat() }
        }
    }

    // MARK: The book you're in

    /// The book being listened to (its ebook when linked), or else the one opened most recently that's on Now reading.
    private var current: Book? {
        // 0.64.0: a book picked from Also reading leads until another is played.
        if let picked, let book = library.book(id: picked), !library.isFinished(picked) { return book }
        if let id = player.bookID {
            let textID = library.pairedText(forAudio: id) ?? id
            if let book = library.book(id: textID), !library.isFinished(textID) { return book }
        }
        return library.shelfBooks
            .filter { library.isReadingNow($0.id) && library.lastOpened[$0.id] != nil }
            .max { (library.lastOpened[$0.id] ?? .distantPast) < (library.lastOpened[$1.id] ?? .distantPast) }
    }

    private var placeKey: String {
        guard let book = current else { return "" }
        let audio = library.pairedAudio(forText: book.id).flatMap { library.audioInfo(for: $0)?.seconds } ?? 0
        return "\(book.id)-\(book.position.page)-\(book.position.chunk)-\(Int(audio / 30))"
    }

    private func keepGoing(_ book: Book) -> some View {
        let listening = player.isListening(to: book.id) && player.isPlaying
        let canRead = !library.isAudio(book.id) && !library.isPaperOnly(book.id) && book.convertedCount > 0
        let summary = library.titleSummary(for: book.id, speed: 1, withTime: false)
        return VStack(alignment: .leading, spacing: 14) {
            Button {
                // The book that's loaded opens its player; otherwise its page.
                if let loaded = player.bookID, player.isListening(to: book.id) { openPlayer(loaded) } else { path = [.book(book.id)] }
            } label: {
                HStack(spacing: 14) {
                    CoverRing(bookID: book.id, title: book.title, fraction: summary.fraction, size: 96)
                    VStack(alignment: .leading, spacing: 4) {
                        // 0.69.1: the main title only; "Thus Spake Zarathustra: A Book for All and None" shows its part
                        // before the colon (the full title is on the book page and read by VoiceOver).
                        Text(TitleText.main(book.title)).font(.system(.title3, design: .serif).weight(.semibold))
                            .foregroundStyle(Theme.ink).lineLimit(2)
                        Text(statusLine).font(.footnote).foregroundStyle(Theme.ink.opacity(0.8))
                        if let audioID = library.isAudio(book.id) ? book.id : library.pairedAudio(forText: book.id),
                           AudioStorage.shared.folderBooks[audioID] != nil {
                            Text("In your folder · copied when you play it").font(.footnote).foregroundStyle(Theme.ink.opacity(0.8))
                        } else if let paper = summary.line({ $0.isPaper }), paperAhead(book) == nil {
                            // The paper copy's page when logged; otherwise just that you have it on paper too.
                            // Not when Catch up below already names the page (design review).
                            Text("\(voiceLine) · " + (paper.fraction > 0
                                 ? "your \(paper.copy.name.lowercased()) is at \(paper.place.components(separatedBy: " of ").first ?? paper.place)"
                                 : "also in \(paper.copy.name.lowercased())"))
                                .font(.footnote).foregroundStyle(Theme.ink.opacity(0.8))
                        } else {
                            Text(voiceLine).font(.footnote).foregroundStyle(Theme.ink.opacity(0.8))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(book.title), \(statusLine)")
            .accessibilityValue("\(Int((summary.fraction * 100).rounded())) percent")
            .accessibilityHint(player.bookID != nil && player.isListening(to: book.id) ? "Opens the player" : "Opens the book's page")

            let actions = cardActions(book, listening: listening, canRead: canRead, summary: summary)
            // Four across; two by two at the largest text sizes so labels are never cut (design review).
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                     count: typeSize.isAccessibilitySize ? 2 : max(actions.count, 1)), spacing: 8) {
                ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                    Button(action: action.run) {
                        VStack(spacing: 4) {
                            Image(systemName: action.symbol).font(.title3).accessibilityHidden(true)
                            Text(action.title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(index == 0 ? Theme.onAccent : Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .background(index == 0 ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.ink.opacity(0.07)),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            if index != 0 {
                                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.hairline, lineWidth: 1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(action.title)
                }
            }
            if let name = route.name, actions.first?.title != "Listen" {
                Label("\(name) connected", systemImage: route.isCar ? "car" : "headphones")
                    .font(.footnote).foregroundStyle(Theme.ink.opacity(0.8))
            }
            if let ahead = paperAhead(book) {
                HStack(spacing: 8) {
                    Text("Your \(ahead.format) is ahead, at page \(ahead.page)").font(.subheadline).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Catch up") { catchUp(book, to: ahead.fraction) }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityHint("Moves your ebook and narrator to where you are on paper")
                }
            }
        }
        .padding(16)
        // 0.67.0: solid paper over the faded cover behind (Graham chose solid over glass, 2026-12-16), so text
        // never sits on a moving picture. A soft lift outside Matte; Matte draws no shadow.
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.large, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        .lift(opacity: 0.12, radius: 18, y: 6)
    }

    private struct CardAction {
        let title: String
        let symbol: String
        let run: () -> Void
    }

    /// The same buttons as the book page, in the same order: Listen (or Pause), Read, In print, Talk.
    private func cardActions(_ book: Book, listening: Bool, canRead: Bool, summary: TitleSummary) -> [CardAction] {
        var out: [CardAction] = []
        if listening {
            out.append(CardAction(title: "Pause", symbol: "pause.fill") { player.toggle(bookID: player.bookID ?? book.id) })
        } else if summary.audioID != nil || canRead {
            out.append(CardAction(title: "Listen", symbol: "headphones") { listen(book) })
        }
        if canRead {
            out.append(CardAction(title: "Read", symbol: "book") { path = [.reader(book.id)] })
        }
        if let paper = summary.paperID {
            out.append(CardAction(title: "On paper", symbol: "book.closed") { printFor = PrintTarget(id: paper) })
        }
        if canRead {
            out.append(CardAction(title: "Talk", symbol: "bubble.left") {
                chatOpen = LastChat(bookID: book.id, persona: .author, who: "", title: book.title, text: "", date: Date())
            })
        }
        return Array(out.prefix(4))
    }

    struct PrintTarget: Identifiable { let id: UUID }
    @State private var printFor: PrintTarget?

    /// One line: where you are and how long is left ("Chapter 16 · 1 h 35 m left").
    private var statusLine: String {
        var parts: [String] = []
        if let chapterTitle, !chapterTitle.isEmpty { parts.append(chapterTitle) }
        if let bookLeft, bookLeft >= 60 { parts.append("\(ListeningTime.short(bookLeft)) left") }
        return parts.isEmpty ? "Pick up where you left off" : parts.joined(separator: " · ")
    }

    /// Today's listening and reading, from the reader's own activity.
    private var todaySeconds: Double? {
        library.activityWithAudible.days[ReadingActivity.key(for: Date())]?.total
    }

    // MARK: Also reading

    /// Other books on Now reading, last opened first: small covers with rings; tap one to bring it into the card.
    @ViewBuilder
    private func alsoReading(_ book: Book) -> some View {
        let here = Set([book.id, library.partner(of: book.id)].compactMap { $0 })
        let others = library.shelfBooks
            .filter { library.isReadingNow($0.id) && !here.contains($0.id) && library.titleID(for: $0.id) == $0.id }
            .sorted { (library.lastOpened[$0.id] ?? .distantPast) > (library.lastOpened[$1.id] ?? .distantPast) }
            .prefix(8)
        if !others.isEmpty {
            Text("Also reading · tap one to bring it up")
                .font(.caption).foregroundStyle(Theme.ink.opacity(0.75))
                .padding(.horizontal, 20).padding(.top, 14)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Array(others)) { other in
                        Button { withAnimation(.snappy) { picked = other.id } } label: {
                            CoverRing(bookID: other.id, title: other.title,
                                      fraction: library.titleSummary(for: other.id, speed: 1, withTime: false).fraction, size: 60)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(other.title)
                        .accessibilityValue("\(Int((library.titleSummary(for: other.id, speed: 1, withTime: false).fraction * 100).rounded())) percent")
                        .accessibilityHint("Shows this book in Keep going")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 2)
            }
            .padding(.top, 6)

        }
    }

    private var chapterLine: String {
        var parts: [String] = []
        if let chapterTitle, !chapterTitle.isEmpty { parts.append(chapterTitle) }
        if let chapterLeft, chapterLeft >= 60 { parts.append("\(ListeningTime.short(chapterLeft)) left in chapter") }
        return parts.isEmpty ? "Pick up where you left off" : parts.joined(separator: " · ")
    }

    private func progress(_ book: Book) -> Double {
        if let audioID = library.isAudio(book.id) ? book.id : library.pairedAudio(forText: book.id),
           let info = library.audioInfo(for: audioID), info.duration > 0 {
            return info.duration > 0 ? min(1, info.seconds / info.duration) : 0
        }
        guard book.pageCount > 0 else { return library.printCopy(book.id)?.fraction ?? 0 }
        return min(1, Double(book.position.page + 1) / Double(book.pageCount))
    }

    private func listen(_ book: Book, minutes: Int? = nil) {
        Haptics.tap()
        if player.isListening(to: book.id) {
            if !player.isPlaying { player.toggle(bookID: player.bookID ?? book.id) }
        } else if library.isAudio(book.id) {
            player.play(bookID: book.id)
        } else if let start = library.narratorStart(forText: book.id) {
            player.playNarrator(bookID: start.audioID, atSeconds: start.seconds)
        } else {
            player.play(bookID: book.id)
        }
        if let minutes { player.setSleepTimer(.minutes(minutes)) }
    }

    /// The paper copy's place, when it's further on than the ebook.
    private func paperAhead(_ book: Book) -> (page: Int, format: String, fraction: Double)? {
        guard !library.isAudio(book.id), book.pageCount > 1 else { return nil }
        let holder = [book.id, library.partner(of: book.id)].compactMap { $0 }.first { library.printCopy($0) != nil }
        guard let holder, let copy = library.printCopy(holder), !copy.paperOnly, let page = copy.page, let f = copy.fraction else { return nil }
        let mine = Double(book.position.page + 1) / Double(book.pageCount)
        return f > mine + 0.02 ? (page, copy.format.title.lowercased(), f) : nil
    }

    private func catchUp(_ book: Book, to fraction: Double) {
        let target = min(book.pageCount - 1, max(0, Int((fraction * Double(book.pageCount)).rounded(.down))))
        library.setPosition(bookID: book.id, position: ReadingPosition(page: target, chunk: 0))
        Haptics.success()
        UIAccessibility.post(notification: .announcement, argument: "Moved to page \(target + 1)")
    }

    /// "Read by Thomas Common" for a narrated audiobook with a name in its tags, "Audiobook" without one, or "iPhone voice".
    private var voiceLine: String {
        guard narrated else { return "iPhone voice" }
        return narratorName.map { "Read by \($0)" } ?? "Audiobook"
    }

    private func measure() async {
        guard let book = current else { return }
        if let audioID = library.isAudio(book.id) ? book.id : library.pairedAudio(forText: book.id),
           let info = library.audioInfo(for: audioID) {
            let chapter = info.chapter(at: info.seconds)
            chapterTitle = info.chapters[safe: chapter].map { TitleText.chapter($0.title) }
            chapterLeft = max(0, info.end(of: chapter) - info.seconds)
            bookLeft = max(0, info.duration - info.seconds)
            narrated = !library.madeAudio.contains(audioID)
            if narrated, let url = library.audioFileURL(for: audioID) {
                narratorName = await NarratorFinder.narrator(of: url, author: library.author(of: audioID))
            } else {
                narratorName = nil
            }
            return
        }
        narrated = false
        let section = library.section(for: book.id, page: book.position.page)?.section
        chapterTitle = section.map { TitleText.chapter($0.title) }
        narratorName = nil
        guard book.convertedCount > 0 else { chapterLeft = nil; bookLeft = nil; return }
        let snapshot = book
        let range = section?.pages
        let result = await Task.detached(priority: .utility) {
            ListeningTime.estimate(book: snapshot, at: snapshot.position, speed: 1, section: range)
        }.value
        chapterLeft = result.unitLeft
        bookLeft = result.bookLeft
    }

    // MARK: Talk

    private var talk: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { goTalk = true } label: {
                HStack {
                    Text("Ask about your reading…").foregroundStyle(Theme.secondary)
                    Spacer()
                    Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(Theme.ink)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .background(Theme.ink.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Talk")
            .accessibilityHint("Pick a book, your library or your notes to talk about")
            if let c = lastChat {
                Button { if c.bookID == nil { goLibraryChat = true } else { chatOpen = c } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "bubble.left").foregroundStyle(Theme.secondary).frame(width: 28).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(c.who) · \(c.title)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(c.text).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Continue talking with \(c.who) about \(c.title)")
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// The most recent conversation: about the book you're in, or about your whole library, whichever is newer.
    private func loadChat() {
        var best: LastChat?
        if let book = current {
            let chat = library.store.loadChat(for: book.id)
            if let last = chat.messages.last(where: { $0.speaker == .persona }) {
                let persona = last.persona ?? .author
                best = LastChat(bookID: book.id, persona: persona,
                                who: persona.displayName(authorName: chat.authorName ?? library.author(of: book.id)),
                                title: book.title, text: last.text.replacingOccurrences(of: "\n", with: " "), date: last.date)
            }
        }
        if let last = library.store.loadLibraryChat().last(where: { !$0.fromReader }), last.date > (best?.date ?? .distantPast) {
            best = LastChat(bookID: nil, persona: .author, who: "Claude", title: "your library",
                            text: last.text.replacingOccurrences(of: "\n", with: " "), date: last.date)
        }
        lastChat = best
    }

    // MARK: I have…

    private func timeChips(_ book: Book) -> some View {
        HStack(spacing: 8) {
            chip("Listen for 15 min") { listen(book, minutes: 15) }
                .accessibilityHint("Listens for 15 minutes, then stops")
            chip("Something short") { goShort = true }
                .accessibilityHint("Shows your unfinished books with the least time left")
        }
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: Tidy up

    /// Maintenance stays off Home until someone asks. One quiet row opens the list.
    private var tidyCount: Int {
        var count = 0
        if folderFound != nil { count += 1 }
        if looseParts > 0 { count += 1 }
        if linkReady > 0 { count += 1 }
        if !linkedNow.isEmpty { count += 1 }
        if notBackedUp > 0 { count += 1 }
        if !linkable.isEmpty { count += 1 }
        if unsolvedEditions > 0 { count += 1 }
        if library.titlesToTidy.count > 0 { count += 1 }
        if shelfSuggestions.pending.count > 0 { count += 1 }
        return count
    }

    @ViewBuilder
    private var tidyPrompt: some View {
        if tidyCount > 0 {
            Button { showingTidy = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "checklist").foregroundStyle(Theme.secondary).frame(width: 24).accessibilityHidden(true)
                    Text("Tidy up").foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(tidyCount)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 22)
            .accessibilityLabel("Tidy up, \(tidyCount)")
        }
    }

    @ViewBuilder
    private var needsYou: some View {
        let titles = library.titlesToTidy.count
        let shelves = shelfSuggestions.pending.count
        if tidyCount > 0 {
            VStack(spacing: 0) {
                if let scan = folderFound {
                    needRow("folder", "\(Plural.count(scan.count, "book", "books")) in your folder \(scan.count == 1 ? "isn't" : "aren't") in Tolstoy yet", "Add") {
                        showingTidy = false
                        showingFolderScan = scan
                    }
                }
                if looseParts > 0 {
                    needRow("square.stack.3d.up.slash", "\(Plural.count(looseParts, "numbered part", "numbered parts")) came in as separate books", "Review") {
                        showingTidy = false
                        showingParts = true
                    }
                }
                if linkReady > 0 {
                    needRow("link.badge.plus", "\(Plural.count(linkReady, "audiobook matches", "audiobooks match")) your other copies", "Link") {
                        linkedNow = library.autoLinkAudiobooks()
                        linkReady = 0
                        Haptics.success()
                    }
                }
                if !linkedNow.isEmpty {
                    needRow("checkmark.circle", "Linked \(Plural.count(linkedNow.count, "audiobook", "audiobooks"))", "Undo") {
                        library.undoAutoLinks(linkedNow)
                        linkedNow = []
                        linkReady = library.autoLinkAudiobooks(apply: false).count
                    }
                }
                if notBackedUp > 0 {
                    needRow("icloud.and.arrow.up", "\(Plural.count(notBackedUp, "Audible book", "Audible books")) not backed up", "See") {
                        showingTidy = false
                        goBackup = true
                    }
                }
                if !linkable.isEmpty {
                    needRow("link", "\(Plural.count(linkable.count, "audiobook", "audiobooks")) to link", "Review") {
                        showingTidy = false
                        goMissing = true
                    }
                }
                if unsolvedEditions > 0 {
                    needRow("exclamationmark.triangle", unsolvedEditions == 1 ? "1 edition doesn't match" : "\(unsolvedEditions) editions don't match", "Review") {
                        showingTidy = false
                        goEditions = true
                    }
                }
                if titles > 0 {
                    needRow("pencil", titles == 1 ? "1 title looks like a file name" : "\(titles) titles look like file names", "Tidy") {
                        showingTidy = false
                        tidying = true
                    }
                }
                if shelves > 0 {
                    needRow("sparkles", "\(Plural.count(shelves, "suggested shelf", "suggested shelves"))", "Review") {
                        showingTidy = false
                        openLibrary()
                    }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
        }
    }

    private func needRow(_ symbol: String, _ title: String, _ action: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Theme.secondary).frame(width: 24).accessibilityHidden(true)
                Text(title).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                Text(action).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title). \(action)")
    }

    /// 0.73.1: coming back to Home doesn't redo this every time (it reads the whole library and lists the folder);
    /// at most every two minutes unless the library changed or a sheet that fixes something just closed.
    @MainActor private static var lastLook: (at: Date, books: Int)?

    private func lookForWork(onAppear: Bool = false) async {
        if onAppear, let last = Self.lastLook, last.books == library.books.count, Date().timeIntervalSince(last.at) < 120 { return }
        Self.lastLook = (Date(), library.books.count)
        // 0.61.11: after the tab has finished switching, so the work below doesn't stall the tab bar's animation.
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        notBackedUp = library.audibleNotBackedUp.count
        // Authors from the reader's own Audible export first, so the links below can check them.
        library.fillAudiobookAuthorsFromAudible()
        linkReady = library.autoLinkAudiobooks(apply: false).count
        linkable = library.booksMissingAudiobooks.compactMap { b -> (text: UUID, audio: UUID)? in
            library.audiobookYouHave(for: b.id).map { (text: b.id, audio: $0) }
        }
        let rows = await library.editionRows(online: false)
        unsolvedEditions = rows.filter { row in
            if case .different = row.verdict { return !row.markedFine } else { return false }
        }.count
        if let scan = await AudioStorage.shared.scanFolder(), scan.count > 0, scan.signature != settings.folderScanDismissed {
            folderFound = scan
        } else {
            folderFound = nil
        }
    }

    // MARK: What's new

    @ViewBuilder
    private var whatsNew: some View {
        let jobs = JobQueue.shared
        let downloads = Array(jobs.downloads.suffix(3).reversed())
        let making = AudiobookMaker.shared.job
        let converting = conversion.activeBookID.flatMap { library.book(id: $0) }
        if !downloads.isEmpty || making != nil || converting != nil {
            HStack {
                header("In progress", "arrow.down.circle")
                Spacer()
                Button("Manage") { showingJobs = true }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 8)
                    .frame(minHeight: 44)
                    .accessibilityHint("Shows everything running, with Stop on each")
            }
            VStack(spacing: 0) {
                ForEach(downloads) { job in
                    switch job.state {
                    case .done(let line, let id):
                        newRow("checkmark.circle", line, fraction: nil) { path = [.book(id)] }
                    case .failed(let why):
                        newRow("exclamationmark.circle", "\(job.title): \(why)", fraction: nil, run: nil)
                    case .duplicate(_, let existing):
                        newRow("questionmark.circle", "\(job.title): you already have it", fraction: nil) { path = [.book(existing)] }
                    case .downloading, .adding:
                        newRow("arrow.down.circle", "\(job.title) downloading", fraction: job.fraction, run: nil)
                    }
                }
                if let making, let book = library.book(id: making.bookID) {
                    newRow("waveform", "Making \(book.title) · chapter \(making.done + 1) of \(making.total)",
                           fraction: making.total > 0 ? Double(making.done) / Double(making.total) : nil, run: nil)
                }
                if let converting {
                    newRow("text.viewfinder", "Converting \(converting.title)",
                           fraction: converting.pageCount > 0 ? Double(converting.convertedCount) / Double(converting.pageCount) : nil) {
                        path = [.book(converting.id)]
                    }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
        }
    }

    private func newRow(_ symbol: String, _ title: String, fraction: Double?, run: (() -> Void)?) -> some View {
        Button { run?() } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Image(systemName: symbol).foregroundStyle(Theme.secondary).frame(width: 24).accessibilityHidden(true)
                    Text(title).font(.subheadline).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                    if let fraction { Text("\(Int(fraction * 100))%").font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondary) }
                    else if run != nil { Text("Open").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent) }
                }
                if let fraction { ProgressView(value: fraction).tint(Theme.ink).accessibilityHidden(true) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(run == nil)
    }

    // MARK: Up next

    @ViewBuilder
    private var upNext: some View {
        let next = library.visibleWantOrder.lazy.filter { $0 != current?.id }.compactMap { library.book(id: $0) }.prefix(3)
        if !next.isEmpty {
            header("Up next", "list.number")
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(next)) { book in
                    NavigationLink(value: LibraryRoute.book(book.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 96)
                                .coverMarks(book)
                            Text(book.title).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
                        }
                        .frame(width: 96, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(book.title)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: This week

    @ViewBuilder
    private var thisWeek: some View {
        let week = WeekSummary(activity: library.activityWithAudible)
        if week.total > 0 {
            header("This week", "calendar")
            Button(action: openYou) {
                HStack(spacing: 10) {
                    Text(week.line).font(.subheadline).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(week.days.enumerated()), id: \.offset) { _, value in
                            RoundedRectangle(cornerRadius: 2).fill(Theme.secondary.opacity(0.6))
                                .frame(width: 5, height: max(2, 22 * value / max(week.days.max() ?? 1, 1)))
                        }
                    }
                    .frame(height: 22)
                    .accessibilityHidden(true)
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary).accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .accessibilityHint("Opens your reading insights")
        }
    }

    /// 0.64.0: plain headings, no icons.
    private func header(_ title: String, _ symbol: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Where sound is going: headphones or CarPlay make Listen the first choice on Home.
struct AudioRoute: Equatable {
    var name: String?
    var isCar = false

    static func current() -> AudioRoute {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if outputs.contains(where: { $0.portType == .carAudio }) { return AudioRoute(name: "CarPlay", isCar: true) }
        let personal: [AVAudioSession.Port] = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
        if let out = outputs.first(where: { personal.contains($0.portType) }) { return AudioRoute(name: out.portName) }
        return AudioRoute(name: nil)
    }
}

/// The last seven days of listening and reading, and when in the day most of it happened.
struct WeekSummary {
    let days: [Double]
    let total: Double
    let line: String

    init(activity: ReadingActivity, now: Date = Date(), calendar: Calendar = .current) {
        let days: [Double] = (0..<7).reversed().map { back in
            let date = calendar.date(byAdding: .day, value: -back, to: now) ?? now
            return activity.days[ReadingActivity.key(for: date, calendar: calendar)]?.total ?? 0
        }
        self.days = days
        total = days.reduce(0, +)
        var parts: [String: Double] = [:]
        for (key, seconds) in activity.slots ?? [:] {
            guard let hour = key.split(separator: "-").last.flatMap({ Int($0) }) else { continue }
            let part = hour < 5 ? "late at night" : hour < 12 ? "mornings" : hour < 17 ? "afternoons" : hour < 21 ? "evenings" : "late at night"
            parts[part, default: 0] += seconds
        }
        let time = ListeningTime.short(total)
        if let top = parts.max(by: { $0.value < $1.value })?.key {
            line = "\(time) this week, mostly \(top)"
        } else {
            line = "\(time) this week"
        }
    }
}

/// 0.64.0: a cover inside a progress ring, as on the book page.
struct CoverRing: View {
    let bookID: UUID
    let title: String
    let fraction: Double
    var size: CGFloat = 96

    @Environment(Library.self) private var library

    var body: some View {
        let line = max(4, size / 16)
        ZStack {
            // 0.65.0: drawn inside its frame, so a scrolling row never trims the ring.
            Circle().inset(by: line / 2).stroke(Theme.ink.opacity(0.14), lineWidth: line)
            Circle().inset(by: line / 2)
                .trim(from: 0, to: fraction > 0 ? max(0.01, min(fraction, 1)) : 0)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            BookCover(title: title, pdfURL: library.titleCoverURL(for: bookID), width: size * 0.42)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("\(Int((fraction * 100).rounded())) percent through")
    }
}


