import Foundation

/// Your Audible data, from the copy Amazon sends when asked ("Request your data", Audible). Read on the phone only:
/// titles and authors in your Audible library, and how long you listened, by day and by title. Kept in
/// `Books/audible.json`. Audible books themselves can't be played here (they're copy-protected).
struct AudibleData: Codable, Equatable {
    struct Title: Codable, Equatable, Hashable {
        var title: String
        var author: String?
        var asin: String?
        var listened: Double = 0       // seconds
        var lastListened: Date?
        /// From 0.52.0, when the export says: finished (or 95% or more complete), and the book's length in seconds.
        var finished: Bool?
        var length: Double?
        /// Seconds heard by day ("yyyy-MM-dd", UTC), from 0.52.0, to find the day a book was finished.
        var daily: [String: Double]?
        /// From 0.59.0: the playback speed, averaged over the time heard (below 1 means slowed down to take it in),
        /// and whether the book was returned to Audible.
        var speed: Double?
        var returned: Bool?
        /// From 0.61.3, from Library.csv: when it was bought, and whether it's a book of the reader's own to keep
        /// (bought or an Audible Original, still active, an audiobook), so it can be backed up.
        var bought: Date?
        var keeps: Bool?
    }
    var titles: [Title] = []
    /// Seconds listened each day, keyed "yyyy-MM-dd" (UTC days).
    var days: [String: Double] = [:]
    /// Listening with no readable date: counted in the total, not in any day or year.
    var undated: Double = 0
    var imported = Date()

    var totalListened: Double { days.values.reduce(0, +) + undated }

    enum CodingKeys: String, CodingKey { case titles, days, undated, imported }

    init(titles: [Title] = [], days: [String: Double] = [:], undated: Double = 0, imported: Date = Date()) {
        self.titles = titles; self.days = days; self.undated = undated; self.imported = imported
    }

    /// Fields added later decode as empty, so an older file isn't set aside as damaged.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        titles = try c.decodeIfPresent([Title].self, forKey: .titles) ?? []
        days = try c.decodeIfPresent([String: Double].self, forKey: .days) ?? [:]
        undated = try c.decodeIfPresent(Double.self, forKey: .undated) ?? 0
        imported = try c.decodeIfPresent(Date.self, forKey: .imported) ?? Date()
    }

    func listened(in year: Int) -> Double {
        days.filter { $0.key.hasPrefix("\(year)-") }.values.reduce(0, +)
    }
}

/// Reads Amazon's Audible export. Amazon's file and column names aren't published and change, so this reads the CSVs
/// in the export whose path mentions Audible (never orders, addresses or the rest of an Amazon export), skips tables
/// that aren't about owning or listening (wish lists, reviews, devices, payments), and recognises columns by exact names.
enum AudibleImport {
    enum Failure: LocalizedError {
        case nothingFound, tooBig, unreadableZip
        var errorDescription: String? {
            switch self {
            case .nothingFound: return "No Audible data was found in that file. Choose the zip Amazon sent (or the Audible folder inside it)."
            case .tooBig: return "One of the files is too large to read here. Choose the Audible folder from inside the zip instead."
            case .unreadableZip: return "That zip couldn't be opened here. Unzip it in Files, then choose the Audible folder from inside it."
            }
        }
    }

    static let maxCSV = 20 * 1024 * 1024
    /// Not listening: wishes, reviews, account and billing, and (from the real export, 2026-12-15) searches, ad
    /// impressions and the cart, whose ASINs are books looked at, not books heard.
    static let skippedPaths = ["wishlist", "wish list", "review", "device", "membership", "credit", "payment", "address", "order", "gift",
                               "searchdata", "search data", "impressions", "cart history",
                               // Collections lists how books were organised, including books removed from the library.
                               "collections"]

    /// From a zip, a folder or a single CSV.
    static func read(_ url: URL) throws -> AudibleData {
        var builder = Builder()
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        func wanted(_ path: String) -> Bool {
            let lower = path.lowercased()
            guard lower.hasSuffix(".csv"), lower.contains("audible") else { return false }
            // Returns sit with the account files but say which books weren't worth keeping (0.59.0).
            if lower.contains("content returns") { return true }
            return !skippedPaths.contains { lower.contains($0) }
        }
        if isFolder.boolValue {
            let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
            // A picked "Audible" folder counts as mentioning Audible.
            let base = url.lastPathComponent.lowercased().contains("audible") ? "audible/" : ""
            let root = url.standardizedFileURL.path
            while let file = walker?.nextObject() as? URL {
                // Judge the path inside the picked folder, not the folders above it.
                let inside = String(file.standardizedFileURL.path.dropFirst(root.count))
                guard wanted(base + inside) else { continue }
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= maxCSV else { throw Failure.tooBig }
                if let data = try? Data(contentsOf: file), let text = decode(data) { builder.add(path: inside, text: text) }
            }
        } else if url.pathExtension.lowercased() == "zip" {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard let zip = ZipArchive(data: data) else { throw Failure.unreadableZip }
            for name in zip.entries.keys where wanted(name) {
                guard let bytes = zip.extract(name) else { continue }
                guard bytes.count <= maxCSV else { throw Failure.tooBig }
                if let text = decode(bytes) { builder.add(path: name, text: text) }
            }
        } else {
            // A single CSV the reader picked: read it whatever it's called.
            let data = try Data(contentsOf: url)
            guard data.count <= maxCSV else { throw Failure.tooBig }
            if let text = decode(data) { builder.add(path: "audible/" + url.lastPathComponent, text: text) }
        }
        let result = builder.result()
        guard !result.titles.isEmpty || !result.days.isEmpty else { throw Failure.nothingFound }
        return result
    }

    static func parse(_ tables: [(path: String, text: String)]) -> AudibleData {
        var builder = Builder()
        for t in tables { builder.add(path: t.path, text: t.text) }
        return builder.result()
    }

    static func decode(_ data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// Builds the history one table at a time, joining rows by ASIN, or by title when a row has none.
    struct Builder {
        private var titles: [String: AudibleData.Title] = [:]      // keyed by ASIN, or "t:" + normalised title
        private var keyForTitle: [String: String] = [:]             // normalised title -> key
        private var days: [String: Double] = [:]
        private var undated: Double = 0
        /// Events already counted, so a listen that appears in two of Amazon's tables counts once.
        private var seenEvents = Set<String>()
        /// Speed times seconds, and seconds, by key: for each title's average speed.
        private var speedWeighted: [String: Double] = [:]
        private var speedSeconds: [String: Double] = [:]
        private let dates = DateReader()

        /// Lowercased, trimmed, single spaces: "Dune: Messiah" and "Dune: Children of Dune" stay apart.
        static func norm(_ s: String) -> String {
            s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        mutating func add(path: String, text: String) {
            let rows = CSV.rows(text)
            guard let header = rows.first?.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }), rows.count > 1 else { return }
            func exact(_ names: [String]) -> Int? { names.lazy.compactMap { n in header.firstIndex(of: n) }.first }
            func containing(_ names: [String]) -> Int? { names.lazy.compactMap { n in header.firstIndex { $0.contains(n) } }.first }
            let titleCol = exact(["title", "product name", "product title", "book title"])
            let authorCol = exact(["author", "authors", "author name", "author(s)"])
            let asinCol = exact(["asin", "product asin", "product id"])
            let dateCol = containing(["start date", "event date", "listening date", "start time", "timestamp"]) ?? exact(["date"])
            // A listening amount only counts in a table that also says when (a library's book length is not listening).
            let durationCol = dateCol == nil ? nil
                : containing(["listening duration", "event duration", "listened duration", "duration milliseconds", "duration in seconds"])
                    ?? exact(["duration"])
            // Finished, progress and length (0.52.0): in a library table, when Amazon includes them.
            let finishedCol = containing(["is finished", "isfinished", "finished", "completed", "read status", "listening status"])
            let percentCol = containing(["percent complete", "percentage complete", "progress"])
            let lengthCol = dateCol != nil ? nil : (containing(["length", "runtime", "run time"]) ?? exact(["duration"]))
            // Where a listen started in the book: two listens on one day with the same length are still two listens.
            let positionCol = dateCol == nil ? nil : containing(["start position"])
            let speedCol = durationCol == nil ? nil : containing(["narration speed", "playback speed", "listening speed"])
            let returnCol = containing(["return reason", "return close date", "audible return"])
            // Ownership (0.61.3), in the library table only.
            let acquisitionCol = exact(["acquisition method"])
            let ownershipCol = exact(["ownership"])
            let mediaCol = exact(["media type"])
            let purchaseCol = acquisitionCol == nil ? nil : exact(["purchase date"])
            let lengthHeader = lengthCol.map { header[$0] } ?? ""
            let lengthInMs = lengthHeader.range(of: #"(\bms\b|\(ms\)|milli)"#, options: .regularExpression) != nil
            // Amazon's Library.csv says "Length in Minutes" and gives bare numbers ("288").
            let lengthInMinutes = !lengthInMs && lengthHeader.contains("minute")
            guard titleCol != nil || asinCol != nil else { return }
            // A table about books: it also names an author, an ASIN, or a listening amount.
            guard authorCol != nil || asinCol != nil || durationCol != nil || finishedCol != nil else { return }

            let durationHeader = durationCol.map { header[$0] } ?? ""
            var milliseconds = durationHeader.range(of: #"(\bms\b|\(ms\)|milli)"#, options: .regularExpression) != nil
            if !milliseconds, let col = durationCol {
                // Guard: a typical value over a day is milliseconds, whatever the header says.
                let sample = rows.dropFirst().prefix(200).compactMap { r in col < r.count ? AudibleImport.seconds(r[col], milliseconds: false) : nil }.sorted()
                if let median = sample[safe: sample.count / 2], median > 86_400 { milliseconds = true }
            }

            for row in rows.dropFirst() {
                func value(_ i: Int?) -> String? {
                    guard let i, i < row.count else { return nil }
                    let v = row[i].trimmingCharacters(in: .whitespacesAndNewlines)
                    return v.isEmpty || v.lowercased() == "not available" ? nil : v
                }
                let title = value(titleCol)
                let asin = value(asinCol)
                let key: String
                if let asin { key = asin }
                else if let title, !Self.norm(title).isEmpty { key = keyForTitle[Self.norm(title)] ?? "t:" + Self.norm(title) }
                else { continue }
                var entry = titles[key] ?? AudibleData.Title(title: title ?? key, author: value(authorCol), asin: asin)
                if entry.author == nil { entry.author = value(authorCol) }
                if let title, entry.title == entry.asin { entry.title = title }
                if let original = value(finishedCol) {
                    let raw = original.lowercased()
                    if ["true", "yes", "y", "1", "finished", "complete", "completed", "read"].contains(raw) { entry.finished = true }
                    else if ["false", "no", "n", "0", "not finished", "in progress", "unread", "not started"].contains(raw) { entry.finished = entry.finished ?? false }
                    // A "date finished" column: a date there means finished, on that day.
                    else if let date = dates.date(original) {
                        entry.finished = true
                        if entry.lastListened.map({ date > $0 }) ?? true { entry.lastListened = date }
                    }
                }
                if let raw = value(percentCol), let pct = Double(raw.replacingOccurrences(of: "%", with: "")) {
                    let p = pct <= 1 ? pct * 100 : pct
                    if p >= 95 { entry.finished = true }
                }
                if let raw = value(lengthCol), var amount = AudibleImport.seconds(raw, milliseconds: lengthInMs) {
                    if lengthInMinutes && !raw.contains(":") && !raw.lowercased().contains("min") { amount *= 60 }
                    if amount > 60 {
                        // A typical value over three days is milliseconds, whatever the header says.
                        entry.length = !lengthInMinutes && amount > 86_400 * 3 ? amount / 1000 : amount
                    }
                }
                if returnCol != nil { entry.returned = true }
                if acquisitionCol != nil {
                    let how = (value(acquisitionCol) ?? "").lowercased()
                    let active = (value(ownershipCol) ?? "active").lowercased() != "revoked"
                    let audio = (value(mediaCol) ?? "audiobook").lowercased() == "audiobook"
                    entry.keeps = ["purchase", "audiblecomplimentaryoriginal"].contains(how) && active && audio
                    if let raw = value(purchaseCol), let date = dates.date(raw) { entry.bought = date }
                }
                if let title { keyForTitle[Self.norm(title)] = keyForTitle[Self.norm(title)] ?? key }
                if let raw = value(durationCol), let amount = AudibleImport.seconds(raw, milliseconds: milliseconds), amount > 0 {
                    let rawDate = value(dateCol)
                    // The same listen in two tables (same title, time and length) counts once.
                    // Amazon repeats some rows word for word; those count once.
                    if let rawDate, !seenEvents.insert("\(key)|\(rawDate)|\(value(positionCol) ?? "")|\(Int(amount))").inserted {
                        titles[key] = entry
                        continue
                    }
                    entry.listened += amount
                    if let raw = value(speedCol), let speed = Double(raw.replacingOccurrences(of: "x", with: "")), (0.3...4).contains(speed) {
                        speedWeighted[key, default: 0] += speed * amount
                        speedSeconds[key, default: 0] += amount
                    }
                    if let rawDate, let date = dates.date(rawDate) {
                        let day = dates.day(date)
                        days[day, default: 0] += amount
                        entry.daily = (entry.daily ?? [:]).merging([day: amount], uniquingKeysWith: +)
                        if entry.lastListened.map({ date > $0 }) ?? true { entry.lastListened = date }
                    } else {
                        undated += amount
                    }
                }
                titles[key] = entry
            }
        }

        func result() -> AudibleData {
            var merged = titles
            for (key, seconds) in speedSeconds where seconds > 0 {
                merged[key]?.speed = (speedWeighted[key] ?? 0) / seconds
            }
            // A title-only entry joins the ASIN entry with the same title.
            for (key, entry) in titles where key.hasPrefix("t:") {
                if let target = titles.first(where: { !$0.key.hasPrefix("t:") && Self.norm($0.value.title) == key.dropFirst(2).description }) {
                    var t = merged[target.key] ?? target.value
                    t.listened += entry.listened
                    if t.author == nil { t.author = entry.author }
                    if entry.finished == true { t.finished = true } else if t.finished == nil { t.finished = entry.finished }
                    if t.length == nil { t.length = entry.length }
                    if entry.returned == true { t.returned = true }
                    if t.speed == nil { t.speed = entry.speed }
                    if let d = entry.daily { t.daily = (t.daily ?? [:]).merging(d, uniquingKeysWith: +) }
                    if let d = entry.lastListened, t.lastListened.map({ d > $0 }) ?? true { t.lastListened = d }
                    merged[target.key] = t
                    merged[key] = nil
                }
            }
            let list = merged.values.sorted { ($0.lastListened ?? .distantPast) > ($1.lastListened ?? .distantPast) }
            return AudibleData(titles: list, days: days, undated: undated, imported: Date())
        }
    }

    /// Dates in the forms Amazon uses, read in UTC and filed by UTC day. Formatters are made once per import.
    final class DateReader {
        private let iso = ISO8601DateFormatter()
        private let isoFraction: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
        }()
        private let formats: [(DateFormatter, Int)] = [
            ("yyyy-MM-dd HH:mm:ss", 19), ("yyyy-MM-dd'T'HH:mm:ss", 19), ("MM/dd/yyyy HH:mm", 16),
            ("yyyy-MM-dd", 10), ("MM/dd/yyyy", 10),
        ].map { pattern, length in
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = pattern
            return (f, length)
        }
        private let dayFormat: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyy-MM-dd"
            return f
        }()

        func date(_ raw: String) -> Date? {
            if let d = iso.date(from: raw) ?? isoFraction.date(from: raw) { return d }
            for (f, length) in formats where raw.count >= length {
                if let d = f.date(from: String(raw.prefix(length))) { return d }
            }
            return nil
        }

        func day(_ date: Date) -> String { dayFormat.string(from: date) }
    }

    /// "4520" (seconds or ms), "01:15:20", "75 min".
    static func seconds(_ raw: String, milliseconds: Bool) -> Double? {
        let text = raw.replacingOccurrences(of: ",", with: "")
        if text.contains(":") {
            let parts = text.split(separator: ":").compactMap { Double($0) }
            guard !parts.isEmpty else { return nil }
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        let digits = text.filter { $0.isNumber || $0 == "." }
        guard let n = Double(digits) else { return nil }
        if text.lowercased().contains("min") { return n * 60 }
        return milliseconds ? n / 1000 : n
    }
}

/// A small CSV reader over unicode scalars (no copy of the whole text as characters): quoted fields, doubled
/// quotes, commas and line breaks inside quotes, CR LF line ends.
enum CSV {
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var quoted = false
        var scalars = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil
        func next() -> Unicode.Scalar? {
            if let p = pending { pending = nil; return p }
            return scalars.next()
        }
        var first = true
        while let c = next() {
            if first { first = false; if c == "\u{FEFF}" { continue } }
            if quoted {
                if c == "\"" {
                    if let n = next() {
                        if n == "\"" { field.append("\"") } else { quoted = false; pending = n }
                    } else { quoted = false }
                } else { field.append(c) }
            } else {
                switch c {
                case "\"": quoted = true
                case ",": row.append(String(field)); field = String.UnicodeScalarView()
                case "\r": continue
                case "\n": row.append(String(field)); rows.append(row); row = []; field = String.UnicodeScalarView()
                default: field.append(c)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(String(field)); rows.append(row) }
        return rows
    }
}
