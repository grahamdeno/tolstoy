import Foundation

/// A passage the reader highlighted, or a moment they saved while listening. Kept in the book's notes.json.
struct ReadingNote: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case highlight, moment }

    var id: UUID = UUID()
    var kind: Kind
    var position: ReadingPosition
    var text: String
    var note: String?
    var createdAt: Date = Date()
    /// 0.68.0: who said the quoted words when the note came from a chat ("Gogol", "Carl Jung"); nil for the book's own
    /// words. Optional, so notes saved before read as they always did.
    var from: String?
}

/// A spoiler-free recap and the people met so far, written by Claude from the pages up to `throughPage`.
/// Kept in the book's recap.json so reopening the book costs nothing.
struct StorySoFar: Codable, Hashable {
    struct Person: Codable, Hashable, Identifiable {
        var name: String
        var note: String
        var id: String { name }
    }

    var throughPage: Int
    var recap: String
    var people: [Person]
    var createdAt: Date = Date()

    /// Reads Claude's JSON reply: {"recap": "...", "people": [{"name": "...", "note": "..."}]}.
    /// Text around the JSON is ignored. Returns nil if there is no usable recap.
    static func parse(_ reply: String, throughPage: Int) -> StorySoFar? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let recap = (object["recap"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !recap.isEmpty
        else { return nil }
        var seen = Set<String>()
        let people: [Person] = ((object["people"] as? [[String: Any]]) ?? []).compactMap { entry in
            guard let name = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, seen.insert(name.lowercased()).inserted else { return nil }
            let note = (entry["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Person(name: name, note: note)
        }
        return StorySoFar(throughPage: throughPage, recap: recap, people: Array(people.prefix(24)))
    }
}

/// Time spent listening and reading per day, and when books were finished. Kept in Books/activity.json.
/// Only on the phone. There are no streaks: nothing here is ever counted against the reader.
struct ReadingActivity: Codable, Hashable {
    struct Day: Codable, Hashable {
        var listened: Double = 0
        var read: Double = 0
        var total: Double { listened + read }
    }

    /// Keyed "yyyy-MM-dd" in the phone's calendar.
    var days: [String: Day] = [:]
    /// Book ID (uuidString) to the date it was finished.
    var finished: [String: Date] = [:]
    /// Seconds by day of week and hour, keyed "weekday-hour" (weekday 1 is Sunday), for the "when you read" chart.
    /// Recorded from 0.19.0 on; optional so older activity.json files still read.
    var slots: [String: Double]?

    static func slotKey(weekday: Int, hour: Int) -> String { "\(weekday)-\(hour)" }

    static func key(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Adds time to a day. Negative or absurd amounts (over four hours in one go) are ignored.
    mutating func add(listened: Double = 0, read: Double = 0, on date: Date = Date(), calendar: Calendar = .current) {
        let l = (0...14_400).contains(listened) ? listened : 0
        let r = (0...14_400).contains(read) ? read : 0
        guard l > 0 || r > 0 else { return }
        let k = Self.key(for: date, calendar: calendar)
        var day = days[k] ?? Day()
        day.listened += l
        day.read += r
        days[k] = day
        let c = calendar.dateComponents([.weekday, .hour], from: date)
        let slot = Self.slotKey(weekday: c.weekday ?? 1, hour: c.hour ?? 0)
        var all = slots ?? [:]
        all[slot, default: 0] += l + r
        slots = all
    }

    struct DayEntry: Identifiable, Hashable {
        var date: Date
        var day: Day
        var id: Date { date }
    }

    /// The seven days ending on `date`, oldest first.
    func week(endingOn date: Date = Date(), calendar: Calendar = .current) -> [DayEntry] {
        (0..<7).reversed().compactMap { back in
            guard let d = calendar.date(byAdding: .day, value: -back, to: date) else { return nil }
            return DayEntry(date: d, day: days[Self.key(for: d, calendar: calendar)] ?? Day())
        }
    }

    func today(_ date: Date = Date(), calendar: Calendar = .current) -> Day {
        days[Self.key(for: date, calendar: calendar)] ?? Day()
    }

    func finishedCount(inYearOf date: Date = Date(), calendar: Calendar = .current) -> Int {
        let year = calendar.component(.year, from: date)
        return finished.values.filter { calendar.component(.year, from: $0) == year }.count
    }

    /// Total listening and reading seconds in the year of `date`.
    func yearTotals(of date: Date = Date(), calendar: Calendar = .current) -> Day {
        let prefix = String(format: "%04d-", calendar.component(.year, from: date))
        return days.filter { $0.key.hasPrefix(prefix) }.values.reduce(into: Day()) {
            $0.listened += $1.listened
            $0.read += $1.read
        }
    }
}

/// Rough listening times from word counts. Apple's voices speak about 165 words a minute at 1×.
enum ListeningTime {
    static let wordsPerMinute: Double = 165

    static func words(in text: String) -> Int {
        FigureMarkup.plainText(text).split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    /// Word counts for whole pages, remembered so the player can redraw often without recounting the book.
    static func cachedWords(in text: String) -> Int { WordCountCache.shared.words(in: text) }

    /// Paragraph counts for whole pages, remembered the same way (for the chapter-wide scrubber).
    static func cachedParagraphs(in text: String) -> Int { WordCountCache.paragraphs.count(in: text) }

    /// "31 h", "45 min": for a stat that must fit one short line.
    static func short(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60) h" : "\(max(minutes, seconds > 0 ? 1 : 0)) min"
    }

    static func seconds(words: Int, speed: Double) -> Double {
        Double(words) / (wordsPerMinute * max(speed, 0.1)) * 60
    }

    /// Seconds already heard and still to come on the current page or chapter, and left in the whole book.
    /// Pages not converted yet are counted at the average length of the converted ones.
    /// `section` is the chapter's pages; nil means just the current page.
    static func estimate(book: Book, at position: ReadingPosition, speed: Double, section: ClosedRange<Int>? = nil)
        -> (unitDone: Double, unitLeft: Double, bookLeft: Double) {
        var converted = 0, convertedWords = 0
        for page in book.pages { if let t = page.text { converted += 1; convertedWords += cachedWords(in: t) } }
        let average = converted > 0 ? Double(convertedWords) / Double(converted) : 0
        func pageWords(_ i: Int) -> Double { book.pages[safe: i]?.text.map { Double(cachedWords(in: $0)) } ?? average }

        let span = section ?? position.page...position.page
        var unitDone = 0.0, unitLeft = 0.0
        for i in span where i < position.page { unitDone += pageWords(i) }
        if let text = book.pages[safe: position.page]?.text {
            for (i, chunk) in TextChunker.chunks(from: text).enumerated() {
                if i < position.chunk { unitDone += Double(words(in: chunk)) } else { unitLeft += Double(words(in: chunk)) }
            }
        }
        for i in span where i > position.page { unitLeft += pageWords(i) }
        var laterWords = 0.0
        for page in book.pages where page.index > position.page { laterWords += pageWords(page.index) }
        let currentLeft: Double = {
            guard let text = book.pages[safe: position.page]?.text else { return 0 }
            return TextChunker.chunks(from: text).enumerated().reduce(0) { $0 + ($1.offset >= position.chunk ? Double(words(in: $1.element)) : 0) }
        }()
        let rate = wordsPerMinute * max(speed, 0.1) / 60
        return (unitDone / rate, unitLeft / rate, (currentLeft + laterWords) / rate)
    }

    /// "8:40" under an hour, "1 h 5 m" or "38 h" over it.
    static func label(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 3600 { return String(format: "%d:%02d", s / 60, s % 60) }
        let h = s / 3600, m = (s % 3600) / 60
        return h >= 10 || m == 0 ? "\(h) h" : "\(h) h \(m) m"
    }
}

/// The sleep timer's choices.
enum SleepTimerChoice: Hashable {
    case off
    case minutes(Int)
    case endOfUnit
}

/// Remembers page word counts, keyed by the text's length and its two ends (enough to tell pages apart).
final class WordCountCache: @unchecked Sendable {
    static let shared = WordCountCache(counter: ListeningTime.words(in:))
    static let paragraphs = WordCountCache(counter: { TextChunker.chunks(from: $0).count })
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private let counter: (String) -> Int

    init(counter: @escaping (String) -> Int) { self.counter = counter }

    func words(in text: String) -> Int { count(in: text) }

    func count(in text: String) -> Int {
        let key = "\(text.utf8.count)|\(text.prefix(48))|\(text.suffix(48))"
        lock.lock()
        if let hit = counts[key] { lock.unlock(); return hit }
        lock.unlock()
        let n = counter(text)
        lock.lock()
        if counts.count > 20_000 { counts.removeAll() }
        counts[key] = n
        lock.unlock()
        return n
    }
}

/// One line in a book's listen log: what happened, when, and where in the book. Kept in the book's log.json
/// (the most recent 300), only on the phone, so a reader who dozed off or skipped too far can go back.
struct ListenEvent: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case play, pause, moved, timerStopped, finished
        /// Drift: the place when the quiet check went unanswered, just before the sleep timer stopped.
        case drifted
        /// 0.69.4: taken off Now reading with Not now (back on the shelf), with the place it was left at.
        case shelved
    }

    var id: UUID = UUID()
    var kind: Kind
    var date: Date = Date()
    var position: ReadingPosition
    /// Where listening was before a move.
    var from: ReadingPosition?

    static let keep = 300

    var title: String {
        switch kind {
        case .play: return "Play"
        case .pause: return "Pause"
        case .moved: return "Moved to a new place"
        case .drifted: return "Drifted off here"
        case .timerStopped: return "Sleep timer stopped"
        case .finished: return "Finished the book"
        case .shelved: return "Put back on the shelf"
        }
    }
}

/// After the sleep timer ends a session, the places a listener might want to go back to.
struct DozedOff: Equatable {
    /// Where the timer stopped the book.
    var stopped: ReadingPosition
    /// Where the listener last pressed play or moved, before the timer stopped it. Nil if that's the same place.
    var lastTouched: ReadingPosition?
    var stoppedAt: Date
    /// Where the Drift check went unanswered, if it ran.
    var drifted: ReadingPosition? = nil

    /// Only when the newest event is the timer stopping, within the last `window` (default 18 hours).
    static func find(in log: [ListenEvent], now: Date = Date(), window: TimeInterval = 18 * 3600) -> DozedOff? {
        guard let newest = log.first, newest.kind == .timerStopped,
              now.timeIntervalSince(newest.date) < window else { return nil }
        // Newest first: the first play or move after the timer event is the last thing the listener did.
        let touched = log.dropFirst().first { $0.kind == .play || $0.kind == .moved }?.position
        // (A drift mark is never "touched": the listener didn't answer.)
        // The drift mark is recorded just before the timer stops, so it is the next event if it belongs to this stop.
        let next = log.dropFirst().first
        let drift = next?.kind == .drifted ? next?.position : nil
        return DozedOff(stopped: newest.position,
                        lastTouched: touched == newest.position ? nil : touched,
                        stoppedAt: newest.date,
                        drifted: drift == newest.position ? nil : drift)
    }
}
