import Foundation
import NaturalLanguage

/// Insights: what the reader's own data says, worked out on the phone (nothing is sent anywhere).
/// The snapshot is gathered on the main actor; everything else runs off it.
struct InsightsSnapshot: Sendable {
    struct Stop: Sendable { var start: Date; var end: Date; var at: Double }
    struct Message: Sendable { var date: Date; var text: String }
    struct BookInfo: Sendable {
        var id: UUID
        var title: String
        var author: String?
        var added: Date
        var finished: Date?
        var sittings: [Stop] = []
        var notes: [(at: Double, text: String)] = []
        var readerMessages: [Message] = []
        var shadowAnswers = 0
        var mood: [Double] = []

        var started: Date? { sittings.map(\.start).min() }
        var hours: Double { sittings.reduce(0) { $0 + max(0, $1.end.timeIntervalSince($1.start)) } / 3600 }
    }

    var books: [BookInfo]
    /// Seconds by "weekday-hour" (weekday 1 is Sunday).
    var slots: [String: Double]
    var now: Date
}

extension Library {
    /// Everything Insights needs, read from the phone. Sittings, chats, shadow studies and moods are read off the
    /// main thread; notes come from memory.
    func insightsSnapshot() async -> InsightsSnapshot {
        struct Base: Sendable { var id: UUID; var title: String; var author: String?; var added: Date; var finished: Date?
                                var pageCount: Int; var notes: [(at: Double, text: String)] }
        let finishedDates = activity.finished
        let bases: [Base] = books.filter { kind(of: $0) == .book }.map { book in
            let pages = max(1, book.pageCount)
            let notes = notes(for: book.id).map { (at: min(1, (Double($0.position.page) + 0.5) / Double(pages)), text: $0.text) }
            return Base(id: book.id, title: book.title, author: author(of: book.id), added: book.createdAt,
                        finished: finishedDates[book.id.uuidString], pageCount: pages, notes: notes)
        }
        let store = self.store
        let slots = activity.slots ?? [:]
        return await Task.detached(priority: .userInitiated) {
            let infos = bases.map { base -> InsightsSnapshot.BookInfo in
                var info = InsightsSnapshot.BookInfo(id: base.id, title: base.title, author: base.author,
                                                     added: base.added, finished: base.finished)
                info.notes = base.notes
                info.sittings = store.loadSittings(for: base.id).map {
                    .init(start: $0.start, end: $0.end, at: min(1, (Double($0.to.page) + 0.5) / Double(base.pageCount)))
                }
                info.readerMessages = store.loadChat(for: base.id).messages
                    .filter { $0.speaker == .reader }.map { .init(date: $0.date, text: $0.text) }
                info.shadowAnswers = store.loadShadowStudy(for: base.id)?.entries.filter { !$0.skipped }.count ?? 0
                info.mood = store.loadMood(for: base.id)?.coverLine ?? []
                return info
            }
            return InsightsSnapshot(books: infos, slots: slots, now: Date())
        }.value
    }
}

/// The calculations behind each Insights view. Pure functions of the snapshot, so they're tested directly.
enum Insights {
    static let day: TimeInterval = 86_400
    static let week: TimeInterval = 7 * 86_400

    private static func weekStarts(count: Int, now: Date, calendar: Calendar = .current) -> [Date] {
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        return (0..<count).reversed().compactMap { calendar.date(byAdding: .weekOfYear, value: -$0, to: thisWeek) }
    }

    // MARK: Kanban: cumulative flow and cycle time

    struct FlowPoint: Identifiable, Sendable {
        var id: Date { week }
        var week: Date
        var upNext: Int
        var inProgress: Int
        var finished: Int
    }

    /// At the end of each week: books waiting, books started and not finished, books finished.
    static func flow(_ s: InsightsSnapshot, weeks: Int = 16) -> [FlowPoint] {
        weekStarts(count: weeks, now: s.now).map { start in
            let t = start.addingTimeInterval(week)
            var up = 0, open = 0, done = 0
            for b in s.books where b.added <= t {
                if let f = b.finished, f <= t { done += 1 }
                else if let st = b.started, st <= t { open += 1 }
                else { up += 1 }
            }
            return FlowPoint(week: start, upNext: up, inProgress: open, finished: done)
        }
    }

    /// Days from the first sitting to finishing, for finished books that have both.
    static func cycleTimes(_ s: InsightsSnapshot) -> [Double] {
        s.books.compactMap { b in
            guard let f = b.finished, let st = b.started, f > st else { return nil }
            return f.timeIntervalSince(st) / day
        }.sorted()
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let v = values.sorted(), m = v.count / 2
        return v.count % 2 == 1 ? v[m] : (v[m - 1] + v[m]) / 2
    }

    // MARK: Book river

    struct RiverPoint: Identifiable, Sendable {
        var id: String { "\(book)-\(week.timeIntervalSince1970)" }
        var week: Date
        var book: String
        var minutes: Double
    }

    /// Minutes per week for the books with the most time in the period; the rest together as "Other books".
    static func river(_ s: InsightsSnapshot, weeks: Int = 12, top: Int = 5) -> [RiverPoint] {
        let starts = weekStarts(count: weeks, now: s.now)
        guard let first = starts.first else { return [] }
        func minutes(_ b: InsightsSnapshot.BookInfo, from: Date, to: Date) -> Double {
            b.sittings.filter { $0.start >= from && $0.start < to }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 60
        }
        let end = s.now.addingTimeInterval(week)
        let ranked = s.books.map { ($0, minutes($0, from: first, to: end)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        guard !ranked.isEmpty else { return [] }
        let shown = ranked.prefix(top).map(\.0)
        let rest = ranked.dropFirst(top).map(\.0)
        var points: [RiverPoint] = []
        for w in starts {
            let to = w.addingTimeInterval(week)
            for b in shown { points.append(.init(week: w, book: b.title, minutes: minutes(b, from: w, to: to))) }
            if !rest.isEmpty {
                points.append(.init(week: w, book: "Other books", minutes: rest.reduce(0) { $0 + minutes($1, from: w, to: to) }))
            }
        }
        return points
    }

    // MARK: Worth-it matrix

    struct WorthPoint: Identifiable, Sendable {
        var id: UUID
        var title: String
        var hours: Double
        /// Highlights and saved moments, the reader's own messages in conversations, and shadow study answers.
        var value: Int
    }

    static func worth(_ s: InsightsSnapshot) -> [WorthPoint] {
        s.books.compactMap { b in
            let h = b.hours
            guard h >= 0.25 else { return nil }
            return WorthPoint(id: b.id, title: b.title, hours: h, value: b.notes.count + b.readerMessages.count + b.shadowAnswers)
        }
    }

    // MARK: Reading clock

    /// Minutes for each weekday (1 Sunday ... 7 Saturday) and hour.
    static func clock(_ s: InsightsSnapshot) -> [[Double]] {
        (1...7).map { d in (0..<24).map { h in (s.slots["\(d)-\(h)"] ?? 0) / 60 } }
    }

    // MARK: Books at once

    struct WeekLoad: Identifiable, Sendable {
        var id: Date { week }
        var week: Date
        var open: Int
        var hours: Double
    }

    /// For each week with any time: how many books had a sitting, and the hours spent.
    static func load(_ s: InsightsSnapshot, weeks: Int = 26) -> [WeekLoad] {
        weekStarts(count: weeks, now: s.now).compactMap { w in
            let to = w.addingTimeInterval(week)
            var open = 0, seconds = 0.0
            for b in s.books {
                let these = b.sittings.filter { $0.start >= w && $0.start < to }
                if !these.isEmpty { open += 1; seconds += these.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } }
            }
            return open > 0 ? WeekLoad(week: w, open: open, hours: seconds / 3600) : nil
        }
    }

    /// The number of books at once with the most hours on average, from at least two weeks of each.
    static func bestLoad(_ weeks: [WeekLoad]) -> (books: Int, hours: Double)? {
        let grouped = Dictionary(grouping: weeks, by: \.open).filter { $0.value.count >= 2 }
        guard grouped.count >= 2 else { return nil }
        return grouped.map { ($0.key, $0.value.reduce(0) { $0 + $1.hours } / Double($0.value.count)) }.max { $0.1 < $1.1 }
    }

    // MARK: Stall map

    struct StallRow: Identifiable, Sendable {
        var id: UUID
        var title: String
        var stops: [Double]
    }

    /// Unfinished books with at least two sittings, most recent first, and where their sittings ended.
    static func stalls(_ s: InsightsSnapshot, limit: Int = 12) -> [StallRow] {
        s.books.filter { $0.finished == nil && $0.sittings.count >= 2 }
            .sorted { ($0.sittings.map(\.end).max() ?? .distantPast) > ($1.sittings.map(\.end).max() ?? .distantPast) }
            .prefix(limit)
            .map { StallRow(id: $0.id, title: $0.title, stops: $0.sittings.map(\.at)) }
    }

    /// The tenth of the way through where books' last stops gather, when it clearly stands out across five or more books.
    static func stallBand(_ rows: [StallRow]) -> ClosedRange<Double>? {
        let lasts = rows.compactMap { $0.stops.last }.filter { $0 < 0.95 }
        guard lasts.count >= 5 else { return nil }
        var bins = Array(repeating: 0, count: 10)
        for v in lasts { bins[min(9, Int(v * 10))] += 1 }
        guard let peak = bins.indices.max(by: { bins[$0] < bins[$1] }),
              Double(bins[peak]) >= max(3, 2 * Double(lasts.count) / 10) else { return nil }
        return Double(peak) / 10 ... Double(peak + 1) / 10
    }

    // MARK: Idea map and conversation threads

    struct IdeaNode: Identifiable, Sendable { var id: String { name }; var name: String; var highlights: Int }
    struct IdeaLink: Identifiable, Sendable { var id: String { a + "|" + b }; var a: String; var b: String; var echoes: Int }

    static func cosine(_ x: [Double], _ y: [Double]) -> Double {
        var dot = 0.0, nx = 0.0, ny = 0.0
        for i in 0..<min(x.count, y.count) { dot += x[i] * y[i]; nx += x[i] * x[i]; ny += y[i] * y[i] }
        return nx > 0 && ny > 0 ? dot / (nx.squareRoot() * ny.squareRoot()) : 0
    }

    /// Authors (or titles, when there's no author) linked by how many of their highlights echo each other.
    /// Uses Apple's on-device sentence embedding; at most 40 highlights per author.
    static func ideaMap(_ s: InsightsSnapshot, similarity: Double = 0.62) -> (nodes: [IdeaNode], links: [IdeaLink]) {
        var byName: [String: [String]] = [:]
        for b in s.books {
            let name = (b.author?.isEmpty == false ? b.author! : b.title)
            byName[name, default: []] += b.notes.map(\.text).filter { $0.count >= 40 }
        }
        byName = byName.filter { !$0.value.isEmpty }
        guard byName.count >= 2, let sample = byName.values.first?.first, let model = Echoes.embedding(for: sample) else {
            return (byName.map { IdeaNode(name: $0.key, highlights: $0.value.count) }, [])
        }
        let vectors: [String: [[Double]]] = byName.mapValues { $0.prefix(40).compactMap { Echoes.vector(model, $0) } }
        let names = vectors.keys.sorted()
        var links: [IdeaLink] = []
        for i in names.indices {
            for j in names.indices where j > i {
                var n = 0
                for x in vectors[names[i]]! { for y in vectors[names[j]]! where cosine(x, y) >= similarity { n += 1 } }
                if n > 0 { links.append(IdeaLink(a: names[i], b: names[j], echoes: n)) }
            }
        }
        let nodes = names.map { IdeaNode(name: $0, highlights: byName[$0]!.count) }
        return (nodes, links)
    }

    struct Thread: Identifiable, Sendable {
        var id: String { label }
        var label: String
        var asked: [(date: Date, book: String)]
    }

    /// The reader's own questions that come back: messages alike in meaning, asked on two or more days.
    static func threads(_ s: InsightsSnapshot, similarity: Double = 0.72, limit: Int = 5) -> [Thread] {
        let asked = s.books.flatMap { b in b.readerMessages.filter { $0.text.count >= 15 }.map { (b.title, $0) } }
        guard asked.count >= 2, let model = Echoes.embedding(for: asked[0].1.text) else { return [] }
        let items = asked.suffix(400).compactMap { pair in Echoes.vector(model, pair.1.text).map { (pair.0, pair.1, $0) } }
        var clusters: [(centre: [Double], members: [(String, InsightsSnapshot.Message)])] = []
        for (book, message, v) in items {
            if let i = clusters.indices.first(where: { cosine(clusters[$0].centre, v) >= similarity }) {
                clusters[i].members.append((book, message))
            } else {
                clusters.append((v, [(book, message)]))
            }
        }
        let calendar = Calendar.current
        return clusters
            .filter { Set($0.members.map { calendar.startOfDay(for: $0.1.date) }).count >= 2 }
            .sorted { $0.members.count > $1.members.count }
            .prefix(limit)
            .map { c in
                let shortest = c.members.map(\.1.text).min { $0.count < $1.count } ?? ""
                let label = shortest.count > 60 ? String(shortest.prefix(57)) + "…" : shortest
                return Thread(label: label, asked: c.members.map { ($0.1.date, $0.0) }.sorted { $0.date < $1.date })
            }
    }

    // MARK: Findings

    /// Up to three plain sentences from whichever views have something to say. Never a count against the reader.
    static func findings(_ s: InsightsSnapshot) -> [String] {
        var out: [String] = []
        if let typical = median(cycleTimes(s)), cycleTimes(s).count >= 3 {
            out.append("You usually finish a book about \(Int(typical.rounded())) days after you start it.")
        }
        if let best = bestLoad(load(s)) {
            out.append("Your best weeks come with \(best.books) \(best.books == 1 ? "book" : "books") on the go.")
        }
        let grid = clock(s)
        if let top = (0..<7).flatMap({ d in (0..<24).map { (d, $0, grid[d][$0]) } }).max(by: { $0.2 < $1.2 }), top.2 >= 30 {
            let day = Calendar.current.weekdaySymbols[top.0]
            let part = top.1 < 12 ? "mornings" : top.1 < 17 ? "afternoons" : top.1 < 21 ? "evenings" : "nights"
            out.append("You read and listen most on \(day) \(part).")
        }
        if let band = stallBand(stalls(s)) {
            out.append("Books most often lose you about \(Int(band.lowerBound * 100))% of the way in.")
        }
        if let top = worth(s).filter({ $0.hours >= 1 }).max(by: { Double($0.value) / $0.hours < Double($1.value) / $1.hours }),
           top.value >= 3 {
            out.append("\(top.title) gave you the most to think about for the time spent.")
        }
        return Array(out.prefix(3))
    }
}
