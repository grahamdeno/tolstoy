import SwiftUI
import AVFoundation

/// Home (from 0.51.0): what you need at a glance. Keep going (Listen leads when headphones or CarPlay are
/// connected; Catch up when your paper copy is ahead), Talk, I have…, Needs you, What's new, Up next and
/// This week. Sections with nothing to say don't show. Everything here is worked out on the phone.
struct HomeView: View {
    /// Opens the You tab (This week's details).
    var openYou: () -> Void = {}
    /// Opens the Library tab (shelf suggestions are reviewed there).
    var openLibrary: () -> Void = {}
    /// Opens the full player for the book that's loaded.
    var openPlayer: (UUID) -> Void = { _ in }

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(ConversionQueue.self) private var conversion
    @Environment(ShelfSuggestionQueue.self) private var shelfSuggestions

    @State private var path: [LibraryRoute] = []
    @State private var route = AudioRoute.current()
    @State private var chapterTitle: String?
    @State private var chapterLeft: Double?
    @State private var bookLeft: Double?
    @State private var narrated = false
    @State private var linkable: [(text: UUID, audio: UUID)] = []
    /// Audible books of the reader's own not in Tolstoy as audiobooks yet (0.61.3).
    @State private var notBackedUp = 0
    @State private var goBackup = false
    /// Audiobooks that could link by themselves with their only matching copy, and the last links made (0.61.10).
    @State private var linkReady = 0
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
                    Text(Date(), format: .dateTime.weekday(.wide))
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 20)
                    if let book = current {
                        header("Keep going", "play")
                        keepGoing(book).padding(.horizontal, 16)
                    } else if library.books.isEmpty {
                        header("Start", "plus")
                        Button { openLibrary() } label: {
                            Label("Add your first book", systemImage: "doc.badge.plus").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.tolstoyPrimary)
                        .padding(.horizontal, 16)
                        Text("PDFs, EPUBs, audiobooks or books on paper, from the Library.")
                            .font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 20).padding(.top, 6)
                    }
                    header("Talk", "bubble.left.and.bubble.right")
                    talk.padding(.horizontal, 16)
                    if let book = current, !library.isPaperOnly(book.id) {
                        header("I have…", "clock")
                        timeChips(book).padding(.horizontal, 16)
                    }
                    needsYou
                    whatsNew
                    upNext
                    thisWeek
                }
                .padding(.bottom, 24)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Home")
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
            .navigationDestination(isPresented: $goLibraryChat) { LibraryChatView().claudeAccessGate() }
            .onChange(of: goLibraryChat) { _, open in if !open { loadChat() } }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
                route = AudioRoute.current()
            }
            .task(id: placeKey) { await measure() }
            .task(id: library.books.count) { await lookForWork() }
            .task(id: library.audible?.imported) {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                notBackedUp = library.audibleNotBackedUp.count
            }
            .onAppear { route = AudioRoute.current(); loadChat() }
        }
    }

    // MARK: The book you're in

    /// The book being listened to (its ebook when linked), or else the one opened most recently that's on Now reading.
    private var current: Book? {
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
        return VStack(alignment: .leading, spacing: 12) {
            if let name = route.name {
                Label("\(name) connected", systemImage: route.isCar ? "car" : "headphones")
                    .font(.subheadline).foregroundStyle(Theme.accent)
            }
            Button {
                // The book that's loaded opens its player; otherwise its page.
                if let loaded = player.bookID, player.isListening(to: book.id) { openPlayer(loaded) } else { path = [.book(book.id)] }
            } label: {
                HStack(spacing: 14) {
                    BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 66).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title).font(.system(.title3, design: .serif)).foregroundStyle(Theme.ink).lineLimit(3)
                        Text(chapterLine).font(.footnote).foregroundStyle(Theme.secondary)
                        // 0.61.11: an audiobook still in the reader's folder has no length yet.
                        if let audioID = library.isAudio(book.id) ? book.id : library.pairedAudio(forText: book.id),
                           AudioStorage.shared.folderBooks[audioID] != nil {
                            Label("In your folder · copied when you play it", systemImage: "icloud.and.arrow.down")
                                .font(.footnote).foregroundStyle(Theme.secondary)
                        } else if let bookLeft {
                            Label("\(narrated ? "Narrator" : "Your voice") · \(ListeningTime.short(bookLeft)) left",
                                  systemImage: narrated ? "headphones" : "waveform")
                                .font(.footnote).foregroundStyle(Theme.secondary)
                        }
                        ProgressView(value: progress(book)).tint(Theme.ink).accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            ButtonRow {
                if listening {
                    Button { player.toggle(bookID: player.bookID ?? book.id) } label: { Label("Pause", systemImage: "pause.fill") }
                        .buttonStyle(.tolstoyPrimary)
                } else if route.name != nil || !canRead {
                    Button { listen(book) } label: { Label("Listen", systemImage: "play.fill") }
                        .buttonStyle(.tolstoyPrimary)
                } else {
                    Button { listen(book) } label: { Label("Listen", systemImage: "play.fill") }
                        .buttonStyle(.tolstoySecondary)
                }
                if canRead {
                    Button { path = [.reader(book.id)] } label: { Label("Read", systemImage: "book") }
                        .buttonStyle(.tolstoySecondary)
                }
            }
            if let ahead = paperAhead(book) {
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "arrow.left.arrow.right").foregroundStyle(Theme.secondary).accessibilityHidden(true)
                    Text("Your \(ahead.format) is ahead, at page \(ahead.page)").font(.subheadline).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Catch up") { catchUp(book, to: ahead.fraction) }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityHint("Moves your ebook and narrator to where you are on paper")
                }
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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

    private func measure() async {
        guard let book = current else { return }
        if let audioID = library.isAudio(book.id) ? book.id : library.pairedAudio(forText: book.id),
           let info = library.audioInfo(for: audioID) {
            let chapter = info.chapter(at: info.seconds)
            chapterTitle = info.chapters[safe: chapter]?.title
            chapterLeft = max(0, info.end(of: chapter) - info.seconds)
            bookLeft = max(0, info.duration - info.seconds)
            narrated = !library.madeAudio.contains(audioID)
            return
        }
        narrated = false
        let section = library.section(for: book.id, page: book.position.page)?.section
        chapterTitle = section?.title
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
            chip("15 min", "then stops") { listen(book, minutes: 15) }
                .accessibilityHint("Listens for 15 minutes, then stops")
            chip("Something short", "least time left") { goShort = true }
                .accessibilityHint("Shows your unfinished books with the least time left")
        }
    }

    private func chip(_ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(.caption2).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: Needs you

    @ViewBuilder
    private var needsYou: some View {
        let titles = library.titlesToTidy.count
        let shelves = shelfSuggestions.pending.count
        if !linkable.isEmpty || unsolvedEditions > 0 || titles > 0 || shelves > 0 || notBackedUp > 0 || linkReady > 0 || !linkedNow.isEmpty {
            header("Needs you", "hand.point.up.left")
            VStack(spacing: 0) {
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
                        goBackup = true
                    }
                }
                if !linkable.isEmpty {
                    needRow("link", "\(Plural.count(linkable.count, "audiobook", "audiobooks")) to link", "Review") {
                        goMissing = true
                    }
                }
                if unsolvedEditions > 0 {
                    needRow("exclamationmark.triangle", unsolvedEditions == 1 ? "1 edition doesn't match" : "\(unsolvedEditions) editions don't match", "Review") {
                        goEditions = true
                    }
                }
                if titles > 0 {
                    needRow("pencil", titles == 1 ? "1 title looks like a file name" : "\(titles) titles look like file names", "Tidy") {
                        tidying = true
                    }
                }
                if shelves > 0 {
                    needRow("sparkles", "\(Plural.count(shelves, "suggested shelf", "suggested shelves"))", "Review") {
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

    private func lookForWork() async {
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

    private func header(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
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
