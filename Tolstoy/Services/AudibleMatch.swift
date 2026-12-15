import Foundation

/// Audible history against your library (from 0.52.0): which of your books Audible says you finished, and which
/// you've started. Worked out on the phone; nothing changes until the reader applies it, and Undo puts it back.
struct AudibleMatch: Identifiable, Equatable {
    enum Kind: Equatable { case finished, started }
    /// The book to mark: its ebook or scan when linked, else the book itself.
    let id: UUID
    let title: String
    let audibleTitle: String
    let listened: Double
    let length: Double?
    let date: Date?
    let kind: Kind
    /// Why: Audible said so, or how much was heard.
    let why: String
}

enum AudibleMatcher {
    /// Finished when Audible says so, or when at least 90% of the book's length was heard.
    static func kind(listened: Double, length: Double?, saysFinished: Bool?) -> AudibleMatch.Kind? {
        if saysFinished == true { return .finished }
        if let length, length > 600, listened >= 0.9 * length { return .finished }
        if listened >= 120 { return .started }
        return nil
    }

    /// The day the listening, added up day by day, first reached 90% of the length: the day it was finished,
    /// even if parts were replayed later. Nil without a daily record or a length.
    static func finishDay(daily: [String: Double]?, length: Double?) -> Date? {
        guard let daily, let length, length > 0 else { return nil }
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.timeZone = TimeZone(identifier: "UTC")
        parse.dateFormat = "yyyy-MM-dd HH:mm"
        var total = 0.0
        for day in daily.keys.sorted() {
            total += daily[day] ?? 0
            if total >= 0.9 * length { return parse.date(from: day + " 12:00") }
        }
        return nil
    }

    static func authorFits(_ audible: String?, _ mine: String?) -> Bool {
        guard let audible, let mine, !audible.isEmpty, !mine.isEmpty else { return true }
        let a = Set(TitleMatch.key(audible).split(separator: " ")), b = Set(TitleMatch.key(mine).split(separator: " "))
        return !a.isDisjoint(with: b)
    }
}

extension Library {
    @MainActor
    func audibleMatches() async -> [AudibleMatch] {
        guard let data = audible else { return [] }
        struct Candidate: Sendable { let id: UUID; let title: String; let text: Book?; let audioLength: Double?; let length: Double? }
        var out: [AudibleMatch] = []
        var used = Set<UUID>()
        var needText: [(index: Int, title: AudibleData.Title, candidate: Candidate)] = []
        var pending: [(title: AudibleData.Title, candidate: Candidate)] = []
        for t in data.titles {
            guard let book = books.first(where: { kind(of: $0) == .book && TitleMatch.same($0.title, t.title)
                                                    && AudibleMatcher.authorFits(t.author, author(of: $0.id)) })
                    ?? books.first(where: { kind(of: $0) == .book && TitleMatch.similar($0.title, t.title)
                                             && t.author != nil && AudibleMatcher.authorFits(t.author, author(of: $0.id)) })
            else { continue }
            let target = isAudio(book.id) ? (pairedText(forAudio: book.id) ?? book.id) : book.id
            guard !isFinished(target), used.insert(target).inserted, let targetBook = self.book(id: target) else { continue }
            let audioID: UUID? = isAudio(target) ? target : pairedAudio(forText: target)
            let audioLength = audioID.flatMap { audioInfo(for: $0)?.duration }
            let text: Book? = (!isAudio(target) && !isPaperOnly(target) && targetBook.convertedCount > 0) ? targetBook : nil
            let candidate = Candidate(id: target, title: targetBook.title, text: text, audioLength: audioLength, length: t.length)
            if t.length == nil, audioLength == nil, text != nil { needText.append((pending.count, t, candidate)) }
            pending.append((t, candidate))
        }
        // Count the text's length only where nothing else gives one.
        let counted: [Int: Double] = await Task.detached(priority: .utility) {
            var lengths: [Int: Double] = [:]
            for item in needText { if let text = item.candidate.text {
                lengths[item.index] = ListeningTime.estimate(book: text, at: .start, speed: 1).bookLeft
            } }
            return lengths
        }.value
        for (i, item) in pending.enumerated() {
            let length = item.title.length ?? item.candidate.audioLength ?? counted[i]
            guard let kind = AudibleMatcher.kind(listened: item.title.listened, length: length, saysFinished: item.title.finished) else { continue }
            let why: String
            if item.title.finished == true { why = "Audible says finished" }
            else if let length, length > 0 { why = "\(Int(min(100, item.title.listened / length * 100)))% heard on Audible" }
            else { why = "\(ListeningTime.short(item.title.listened)) heard on Audible" }
            // Finished: the export's own date when it says so; otherwise the day 90% was reached; otherwise the last listen.
            let date: Date? = kind == .finished && item.title.finished != true
                ? (AudibleMatcher.finishDay(daily: item.title.daily, length: length) ?? item.title.lastListened)
                : item.title.lastListened
            out.append(AudibleMatch(id: item.candidate.id, title: item.candidate.title, audibleTitle: item.title.title,
                                    listened: item.title.listened, length: length, date: date,
                                    kind: kind, why: why))
        }
        return out.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Marks finished (on the day last heard) or puts on Now reading. Returns what to undo.
    func applyAudible(_ matches: [AudibleMatch], dates: [UUID: Date] = [:]) -> [UUID] {
        var changed: [UUID] = []
        for m in matches {
            switch m.kind {
            case .finished:
                setFinished(m.id, true, at: dates[m.id] ?? m.date ?? Date())
                changed.append(m.id)
            case .started:
                if lastOpened[m.id] == nil { markOpened(m.id, at: m.date ?? Date()) }
            }
        }
        return changed
    }

    /// 0.61.2: on import, library books heard on Audible in the last `days` days and not finished go on Now reading
    /// by themselves (books taken off with Not now stay off). Returns each book and when it was last opened before,
    /// for Undo.
    @MainActor
    func putRecentAudibleOnNowReading(within days: Int = 14, now: Date = Date()) async -> [(id: UUID, title: String, before: Date?)] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        var changed: [(id: UUID, title: String, before: Date?)] = []
        for m in await audibleMatches() where m.kind == .started {
            guard let date = m.date, date >= cutoff, !notNow.contains(m.id), !isFinished(m.id) else { continue }
            let before = lastOpened[m.id]
            guard before.map({ $0 < date }) ?? true else { continue }
            markOpened(m.id, at: date)
            changed.append((m.id, m.title, before))
        }
        return changed
    }

    /// Undo for the above: puts back when each book was last opened (or none).
    func undoRecentAudible(_ changed: [(id: UUID, title: String, before: Date?)]) {
        for item in changed { restoreOpened(item.id, to: item.before) }
    }

    func undoAudible(_ ids: [UUID]) {
        for id in ids { setFinished(id, false) }
    }
}
