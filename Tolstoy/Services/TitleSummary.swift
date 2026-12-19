import Foundation

/// One title across all its copies (0.62.0): where the reader is in each, how far through the title they are
/// (the furthest copy counts), whether it's started or finished, and what to do next. Worked out on the phone.
struct TitleSummary: Equatable {
    struct CopyLine: Identifiable, Equatable {
        let copy: LinkedCopy
        /// Where the reader is in this copy, in words ("chapter 16 of 21", "page 212 of 240").
        var place: String
        var fraction: Double = 0
        /// Where the copy is kept, when that matters ("In your folder · copied to this iPhone when you play it").
        var note: String?
        var id: String { copy.id }
    }

    enum Stage: Equatable { case notStarted, reading, finished(Date) }

    /// The one step the page suggests.
    enum NextStep: Equatable {
        /// Not started: begin with any copy.
        case start
        /// The paper copy is ahead of the audiobook: play the audiobook from about the same point.
        case listenFromPaper(page: Int, seconds: Double)
        /// The audiobook is ahead of the paper copy: in print that's about this page.
        case paperBehind(page: Int)
        /// Carry on where you are.
        case resume
        /// Finished: the next book in the reading order.
        case playNext(UUID)
        /// Finished, with nothing next in the order.
        case finished
    }

    struct Pace: Equatable {
        var sittings: Int
        var by: Date?
    }

    var lines: [CopyLine] = []
    var fraction: Double = 0
    var stage: Stage = .notStarted
    /// Time left at the reader's speed, when it can be worked out.
    var secondsLeft: Double?
    var audioID: UUID?
    var textID: UUID?
    /// The book the paper copy is recorded on.
    var paperID: UUID?
    var paperPage: Int?
    var paperPages: Int?
    var audioSeconds: Double?

    func line(_ kind: (LinkedCopy.Kind) -> Bool) -> CopyLine? { lines.first { kind($0.copy.kind) } }

    static func next(_ s: TitleSummary, nextInOrder: UUID?) -> NextStep {
        if case .finished = s.stage { return nextInOrder.map { .playNext($0) } ?? .finished }
        if s.stage == .notStarted { return .start }
        if let total = s.audioSeconds, total > 0,
           let paper = s.line({ $0.isPaper }), let audio = s.line({ $0 == .audiobook }) {
            if paper.fraction - audio.fraction > 0.02, let page = s.paperPage, page > 0 {
                return .listenFromPaper(page: page, seconds: min(total - 1, paper.fraction * total))
            }
            if audio.fraction - paper.fraction > 0.05, let pages = s.paperPages, pages > 0 {
                return .paperBehind(page: max(1, Int((audio.fraction * Double(pages)).rounded())))
            }
        }
        return .resume
    }

    /// How many sittings are left at the reader's usual sitting length, and roughly when that lands at the rate
    /// they've read in the last two weeks. Needs at least three sittings of two minutes or more in two months.
    static func pace(secondsLeft: Double, sittings: [Sitting], now: Date = Date(), calendar: Calendar = .current) -> Pace? {
        let day: TimeInterval = 86_400
        let recent = sittings.filter { $0.duration >= 120 && now.timeIntervalSince($0.end) < 60 * day && $0.end <= now }
        guard recent.count >= 3, secondsLeft > 0 else { return nil }
        let average = recent.map(\.duration).reduce(0, +) / Double(recent.count)
        let count = max(1, Int((secondsLeft / average).rounded(.up)))
        let fortnight = recent.filter { now.timeIntervalSince($0.end) < 14 * day }
        guard !fortnight.isEmpty else { return Pace(sittings: count, by: nil) }
        let perDay = Double(fortnight.count) / 14
        let days = Int((Double(count) / perDay).rounded(.up))
        return Pace(sittings: count, by: calendar.date(byAdding: .day, value: max(0, days - 1), to: now))
    }

    static func paceLine(_ pace: Pace, now: Date = Date(), calendar: Calendar = .current) -> String {
        let count = pace.sittings == 1 ? "about 1 reading session" : "about \(pace.sittings) reading sessions"
        guard let by = pace.by else { return "at your pace, \(count)" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: by)).day ?? 0
        let when: String
        switch days {
        case ..<1: when = "today"
        case 1: when = "tomorrow"
        case 2...6: when = "by " + by.formatted(.dateTime.weekday(.wide))
        default: when = "by " + by.formatted(.dateTime.month(.abbreviated).day())
        }
        return "at your pace, \(count), done \(when)"
    }
}

extension Library {
    /// The id a title's page is shown under: its ebook or scan when there is one, else its audiobook.
    /// A paper-only book linked to an audiobook opens as the audiobook's page, with the paper copy on it.
    func titleID(for bookID: UUID) -> UUID {
        if isAudio(bookID), let text = pairedText(forAudio: bookID), !isPaperOnly(text), book(id: text) != nil { return text }
        if isPaperOnly(bookID), let audio = pairedAudio(forText: bookID), book(id: audio) != nil { return audio }
        return bookID
    }

    /// Every copy of the title with the reader's place in each. `withTime` also works out time left (slower).
    func titleSummary(for bookID: UUID, speed: Double, liveAudioSeconds: Double? = nil, withTime: Bool = true) -> TitleSummary {
        var s = TitleSummary()
        let copies = linkedCopies(of: bookID)
        for copy in copies {
            switch copy.kind {
            case .audiobook:
                s.audioID = copy.bookID
                let info = audioInfo(for: copy.bookID)
                let duration = info?.duration ?? 0
                let heard = liveAudioSeconds ?? info?.seconds ?? 0
                let fraction = duration > 0 ? min(1, max(0, heard / duration)) : 0
                if duration > 0 { s.audioSeconds = duration }
                var place = duration > 0 ? AudioChapters.durationLabel(duration) : "length not known yet"
                if heard > 0, let book = book(id: copy.bookID) {
                    let chapters = max(1, info?.chapters.count ?? book.pageCount)
                    place = "chapter \(min(book.position.page + 1, chapters)) of \(chapters)"
                }
                var note: String?
                if AudioStorage.shared.folderBooks[copy.bookID] != nil || AudioStorage.shared.inFolder(copy.bookID) && AudioStorage.shared.isRemoved(copy.bookID) {
                    note = "In your folder · copied to this iPhone when you play it"
                } else if AudioStorage.shared.isRemoved(copy.bookID) {
                    note = "Not on this iPhone · downloaded again when you play it"
                }
                s.lines.append(.init(copy: copy, place: place, fraction: fraction, note: note))
            case .epub, .scan:
                s.textID = copy.bookID
                guard let book = book(id: copy.bookID) else { continue }
                let started = book.position != .start
                let fraction = started && book.pageCount > 0 ? min(1, Double(book.position.page + 1) / Double(book.pageCount)) : 0
                let place: String
                if !started {
                    place = copy.kind == .scan ? "\(book.pageCount) pages" : "not started"
                } else if copy.kind == .scan {
                    place = "page \(book.position.page + 1) of \(book.pageCount)"
                } else {
                    let chapter = section(for: copy.bookID, page: book.position.page).map { " · \($0.section.title)" } ?? ""
                    place = "\(Int((fraction * 100).rounded()))%\(chapter)"
                }
                var note: String?
                if !book.isFullyConverted && copy.kind == .scan {
                    note = "\(book.convertedCount) of \(book.pageCount) pages turned into text"
                }
                s.lines.append(.init(copy: copy, place: place, fraction: fraction, note: note))
            case .paper:
                s.paperID = copy.bookID
                let paper = printCopy(copy.bookID)
                let page = paper?.page ?? 0
                s.paperPage = page > 0 ? page : nil
                s.paperPages = paper?.pages
                let fraction: Double = {
                    guard let pages = paper?.pages, pages > 0 else { return 0 }
                    return min(1, Double(page) / Double(pages))
                }()
                let place: String
                if page > 0 {
                    place = paper?.pages.map { "page \(page) of \($0)" } ?? "page \(page)"
                } else {
                    place = paper?.pages.map { "\($0) pages" } ?? "not started"
                }
                s.lines.append(.init(copy: copy, place: place, fraction: fraction))
            }
        }
        s.fraction = s.lines.map(\.fraction).max() ?? 0
        let ids = Set(copies.map(\.bookID)).union([bookID])
        if let done = ids.compactMap({ finishedDate($0) }).max() {
            s.stage = .finished(done)
        } else if s.fraction > 0.001 || ids.contains(where: { !sittings(for: $0).isEmpty }) {
            s.stage = .reading
        }
        if withTime {
            let left = max(0, 1 - s.fraction)
            if let total = s.audioSeconds {
                s.secondsLeft = total * left / max(speed, 0.1)
            } else if let textID = s.textID, let text = book(id: textID), text.convertedCount > 0 {
                s.secondsLeft = ListeningTime.estimate(book: text, at: .start, speed: speed).bookLeft * left
            }
        }
        return s
    }

    struct TitleSitting: Identifiable {
        let sitting: Sitting
        let bookID: UUID
        var id: UUID { sitting.id }
    }

    /// Every sitting on any copy of the title, newest first.
    func titleSittings(for bookID: UUID) -> [TitleSitting] {
        let ids = Set(linkedCopies(of: bookID).map(\.bookID)).union([bookID])
        return ids.flatMap { id in sittings(for: id).map { TitleSitting(sitting: $0, bookID: id) } }
            .sorted { $0.sitting.end > $1.sitting.end }
    }

    /// Highlights and saved moments on any copy of the title, newest first.
    func titleNotes(for bookID: UUID) -> [ReadingNote] {
        let ids = Set(linkedCopies(of: bookID).map(\.bookID)).union([bookID])
        var seen = Set<UUID>()
        return ids.flatMap { notes(for: $0) }.filter { seen.insert($0.id).inserted }.sorted { $0.createdAt > $1.createdAt }
    }

    /// The next unfinished book in the reading order that isn't a copy of this title.
    func nextInOrder(after bookID: UUID) -> UUID? {
        let ids = Set(linkedCopies(of: bookID).map(\.bookID)).union([bookID])
        return visibleWantOrder.first { id in
            !ids.contains(id) && book(id: id) != nil && !isFinished(id)
        }
    }

    /// The edition check for one title, on the phone only (no Open Library lookup). Nil when there's no ebook or
    /// scan to compare with.
    func quickEditionVerdict(for bookID: UUID) async -> EditionCheck.Verdict? {
        let copies = linkedCopies(of: bookID)
        guard copies.count > 1,
              let textID = copies.first(where: { $0.kind == .epub || $0.kind == .scan })?.bookID,
              let text = book(id: textID) else { return nil }
        var facts = EditionCheck.Facts()
        if let paperCopy = copies.first(where: { $0.kind.isPaper }), let paper = printCopy(paperCopy.bookID) {
            facts.paperISBN = paper.isbn
            facts.paperPages = paper.pages
        }
        facts.scanPages = isEPUB(textID) ? nil : text.pageCount
        facts.textChapters = sections(for: textID).count
        if let audioID = copies.first(where: { $0.kind == .audiobook })?.bookID, let info = audioInfo(for: audioID) {
            facts.audioSeconds = info.duration
            facts.audioChapters = info.chapters.count
        }
        let base = facts
        let epub: URL? = isEPUB(textID) ? store.epubURL(for: textID) : nil
        let counted: EditionCheck.Facts = await Task.detached(priority: .utility) {
            var f = base
            if text.isFullyConverted {
                f.textSeconds = ListeningTime.estimate(book: text, at: .start, speed: 1).bookLeft
            }
            f.textISBNs = epub.flatMap(ISBNFinder.epubISBN).map { [$0] }
                ?? ISBNFinder.inText(text.pages.prefix(12).compactMap(\.text))
            return f
        }.value
        return EditionCheck.verdict(counted)
    }

    /// Whether the reader marked this title's differing editions as fine (keyed like Check editions).
    func editionMarkedFine(_ bookID: UUID) -> Bool {
        let copies = linkedCopies(of: bookID)
        let key = copies.first { $0.kind == .epub || $0.kind == .scan }?.bookID ?? copies.first { $0.kind == .audiobook }?.bookID ?? bookID
        return editionOK.contains(key)
    }
}
