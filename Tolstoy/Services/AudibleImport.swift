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
    }
    var titles: [Title] = []
    /// Seconds listened each day, keyed "yyyy-MM-dd".
    var days: [String: Double] = [:]
    var imported = Date()

    var totalListened: Double { days.values.reduce(0, +) }

    func listened(in year: Int) -> Double {
        days.filter { $0.key.hasPrefix("\(year)-") }.values.reduce(0, +)
    }
}

/// Reads Amazon's Audible export. Amazon's file and column names aren't published and change, so this reads every
/// CSV in the export whose path mentions Audible, and recognises columns by their names.
enum AudibleImport {
    enum Failure: LocalizedError {
        case nothingFound
        var errorDescription: String? {
            "No Audible data was found in that file. Choose the zip Amazon sent (or the Audible folder inside it)."
        }
    }

    /// From a zip, a folder or a single CSV.
    static func read(_ url: URL) throws -> AudibleData {
        var tables: [(path: String, text: String)] = []
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        if isFolder.boolValue {
            let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            while let file = walker?.nextObject() as? URL {
                if file.pathExtension.lowercased() == "csv", let text = try? String(contentsOf: file, encoding: .utf8) {
                    tables.append((file.path, text))
                }
            }
        } else if url.pathExtension.lowercased() == "zip" {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard let zip = ZipArchive(data: data) else { throw Failure.nothingFound }
            for name in zip.entries.keys where name.lowercased().hasSuffix(".csv") {
                if let bytes = zip.extract(name), let text = String(data: bytes, encoding: .utf8) { tables.append((name, text)) }
            }
        } else if let text = try? String(contentsOf: url, encoding: .utf8) {
            tables.append((url.lastPathComponent, text))
        }
        let audible = tables.filter { $0.path.lowercased().contains("audible") }
        let result = parse(audible.isEmpty ? tables : audible)
        guard !result.titles.isEmpty || !result.days.isEmpty else { throw Failure.nothingFound }
        return result
    }

    static func parse(_ tables: [(path: String, text: String)]) -> AudibleData {
        var titles: [String: AudibleData.Title] = [:]      // keyed by ASIN or title
        var days: [String: Double] = [:]
        let dayFormat = DateFormatter()
        dayFormat.calendar = Calendar(identifier: .gregorian)
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.dateFormat = "yyyy-MM-dd"

        for table in tables {
            let rows = CSV.rows(table.text)
            guard let header = rows.first?.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }), rows.count > 1 else { continue }
            func col(_ names: [String]) -> Int? {
                for n in names { if let i = header.firstIndex(where: { $0 == n }) { return i } }
                for n in names { if let i = header.firstIndex(where: { $0.contains(n) }) { return i } }
                return nil
            }
            let titleCol = col(["title", "product name", "product title", "book title", "name"])
            let authorCol = col(["author", "authors", "contributor"])
            let asinCol = col(["asin", "product id"])
            let durationCol = col(["listening duration", "event duration milliseconds", "duration milliseconds",
                                   "listened duration", "duration in seconds", "duration"])
            let dateCol = col(["start date", "event date", "listening date", "date", "timestamp", "start time"])
            guard titleCol != nil || asinCol != nil else { continue }
            let durationHeader = durationCol.map { header[$0] } ?? ""
            let inMilliseconds = durationHeader.contains("milli") || durationHeader.contains(" ms")

            for row in rows.dropFirst() {
                func value(_ i: Int?) -> String? {
                    guard let i, i < row.count else { return nil }
                    let v = row[i].trimmingCharacters(in: .whitespacesAndNewlines)
                    return v.isEmpty || v.lowercased() == "not available" ? nil : v
                }
                let title = value(titleCol)
                let asin = value(asinCol)
                guard let key = asin ?? title else { continue }
                var entry = titles[key] ?? AudibleData.Title(title: title ?? key, author: value(authorCol), asin: asin)
                if entry.author == nil { entry.author = value(authorCol) }
                if let t = title, entry.title == entry.asin { entry.title = t }
                if let raw = value(durationCol), let amount = seconds(raw, milliseconds: inMilliseconds), amount > 0 {
                    entry.listened += amount
                    if let rawDate = value(dateCol), let date = parseDate(rawDate) {
                        days[dayFormat.string(from: date), default: 0] += amount
                        if entry.lastListened.map({ date > $0 }) ?? true { entry.lastListened = date }
                    }
                }
                titles[key] = entry
            }
        }
        // Titles that appear only as ASINs (a listening file without a library file) stay listed under the ASIN.
        let list = titles.values.sorted { ($0.lastListened ?? .distantPast) > ($1.lastListened ?? .distantPast) }
        return AudibleData(titles: list, days: days, imported: Date())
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

    static func parseDate(_ raw: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd", "MM/dd/yyyy HH:mm", "MM/dd/yyyy", "dd/MM/yyyy"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = format
            if let d = f.date(from: String(raw.prefix(format.count + 2)).trimmingCharacters(in: .whitespaces)) { return d }
        }
        return nil
    }
}

/// A small CSV reader: quoted fields, doubled quotes, commas and newlines inside quotes.
enum CSV {
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else {
                switch c {
                case "\"": quoted = true
                case ",": row.append(field); field = ""
                case "\n": row.append(field); rows.append(row); row = []; field = ""
                default: field.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}
