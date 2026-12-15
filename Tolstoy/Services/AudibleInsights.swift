import Foundation

// Audible history in Tolstoy's own numbers and Insights (0.59.0). Nothing is stored: the imported Audible history
// (Books/audible.json) is added on the fly to the reader's listening by day, finished books, and the per-book
// sittings Insights draws from. Listening there was in Audible's app, so it never overlaps Tolstoy's own time.
// An Audible title that's a book in the library joins that book; the rest appear under their Audible title.

enum AudibleInsights {
    /// "yyyy-MM-dd" (UTC, as Amazon files them) at midday, so the day doesn't shift in US time zones.
    static func date(ofDay key: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: key + " 12:00")
    }

    /// When an Audible title was finished: the day 90% was reached, else the last day heard. Nil if not finished.
    static func finishedDate(_ t: AudibleData.Title) -> Date? {
        let kind = AudibleMatcher.kind(listened: t.listened, length: t.length, saysFinished: t.finished)
        guard kind == .finished else { return nil }
        return AudibleMatcher.finishDay(daily: t.daily, length: t.length) ?? t.lastListened
    }

    /// The library book an Audible title is, by title and author: a book first, else an audiobook.
    static func match(_ t: AudibleData.Title, in books: [(id: UUID, title: String, author: String?, isAudio: Bool)]) -> UUID? {
        let fits = books.filter { TitleMatch.same($0.title, t.title) && AudibleMatcher.authorFits(t.author, $0.author) }
        return (fits.first { !$0.isAudio } ?? fits.first)?.id
    }

    /// Activity with Audible's days and finished books added. `matched` maps an Audible title's key to a library
    /// book, so a finish recorded both ways counts once (the library's own date wins).
    static func merged(_ activity: ReadingActivity, audible: AudibleData?, matched: [String: UUID]) -> ReadingActivity {
        guard let audible else { return activity }
        var out = activity
        for (day, seconds) in audible.days where seconds > 0 {
            out.days[day, default: ReadingActivity.Day()].listened += seconds
        }
        for t in audible.titles {
            guard let date = finishedDate(t) else { continue }
            let key = matched[titleKey(t)]?.uuidString ?? "audible:" + titleKey(t)
            if out.finished[key] == nil { out.finished[key] = date }
        }
        return out
    }

    /// The signs of worth an Audible title carries.
    static func signals(_ t: AudibleData.Title, sittings: [InsightsSnapshot.Stop], finished: Date?) -> InsightsSnapshot.AudibleSignals {
        var s = InsightsSnapshot.AudibleSignals()
        s.finished = finished != nil
        if let length = t.length, length > 600 { s.heardOverLength = t.listened / length }
        if let finished, let first = sittings.map(\.start).min(), finished >= first {
            s.daysToFinish = finished.timeIntervalSince(first) / 86_400
        }
        s.speed = t.speed
        s.returned = t.returned == true
        s.lastListened = t.lastListened
        return s
    }

    static func titleKey(_ t: AudibleData.Title) -> String { t.asin ?? TitleMatch.key(t.title) }

    /// Sittings made from Audible's daily listening: one per day heard, at midday, as long as that day's listening.
    /// The place reached is the running total over the book's length, when the length is known.
    static func sittings(_ t: AudibleData.Title) -> [InsightsSnapshot.Stop] {
        guard let daily = t.daily else { return [] }
        var total = 0.0
        return daily.keys.sorted().compactMap { day in
            guard let seconds = daily[day], seconds > 0, let start = date(ofDay: day) else { return nil }
            total += seconds
            let at = t.length.map { min(1, total / max($0, 1)) } ?? 0
            return InsightsSnapshot.Stop(start: start, end: start.addingTimeInterval(seconds), at: at)
        }
    }
}

extension Library {
    /// Remembered between calls: a view reads these several times a draw.
    @MainActor private static var matchedCache: (key: Int, value: [String: UUID])?
    @MainActor private static var mergedCache: (key: Int, value: ReadingActivity)?

    /// Audible titles that are books in the library, keyed as `AudibleInsights.titleKey`.
    func audibleMatchedBooks() -> [String: UUID] {
        guard let audible else { return [:] }
        var hasher = Hasher()
        hasher.combine(audible.imported)
        for book in books { hasher.combine(book.id); hasher.combine(book.title) }
        let key = hasher.finalize()
        if let cached = Self.matchedCache, cached.key == key { return cached.value }
        let value = computeAudibleMatches(audible)
        Self.matchedCache = (key, value)
        return value
    }

    private func computeAudibleMatches(_ audible: AudibleData) -> [String: UUID] {
        let mine = books.map { (id: $0.id, title: $0.title, author: author(of: $0.id), isAudio: isAudio($0.id)) }
        var out: [String: UUID] = [:]
        for t in audible.titles {
            if let id = AudibleInsights.match(t, in: mine) { out[AudibleInsights.titleKey(t)] = id }
        }
        return out
    }

    /// Listening and reading by day, and finished books, including the imported Audible history.
    var activityWithAudible: ReadingActivity {
        guard let audible else { return activity }
        let matched = audibleMatchedBooks()
        var hasher = Hasher()
        hasher.combine(activity)
        hasher.combine(audible.imported)
        hasher.combine(matched)
        let key = hasher.finalize()
        if let cached = Self.mergedCache, cached.key == key { return cached.value }
        let value = AudibleInsights.merged(activity, audible: audible, matched: matched)
        Self.mergedCache = (key, value)
        return value
    }

    /// A finished entry's title: a library book's, or an Audible title's.
    func finishedTitle(forKey key: String) -> String? {
        if let id = UUID(uuidString: key) { return book(id: id)?.title }
        guard key.hasPrefix("audible:") else { return nil }
        let k = String(key.dropFirst("audible:".count))
        return audible?.titles.first { AudibleInsights.titleKey($0) == k }?.title
    }
}
