import Foundation

/// Are a book's audiobook, ebook and paper copy the same edition? (from 0.49.0) Worked out on the phone from what
/// Tolstoy already has: ISBNs, printed and scanned page counts, the text's length and the recording's length.
/// Nothing is sent. Each linked book gets Same edition, Different edition (with why) or Can't tell.
enum EditionCheck {
    struct Facts: Sendable, Equatable {
        var paperISBN: String?
        var paperPages: Int?
        var textISBNs: [String] = []
        /// Pages in a scanned PDF (nil for an EPUB).
        var scanPages: Int?
        /// The text read aloud at 1x, when all of it is there to count.
        var textSeconds: Double?
        var textChapters: Int?
        var audioSeconds: Double?
        var audioChapters: Int?
        /// From Open Library (0.50.0): the paper copy's edition and the ebook's, looked up by ISBN.
        var paperEdition: EditionLookup.Edition?
        var textEditions: [EditionLookup.Edition] = []
        var hasPaper: Bool { paperISBN != nil || paperPages != nil }
    }

    enum Verdict: Equatable {
        case same
        case different([String])
        case unknown(String)

        var title: String {
            switch self {
            case .same: return "Same edition"
            case .different: return "Different edition"
            case .unknown: return "Can't tell"
            }
        }

        var symbol: String {
            switch self {
            case .same: return "checkmark.seal"
            case .different: return "exclamationmark.triangle"
            case .unknown: return "questionmark.circle"
            }
        }
    }

    /// Paper against the ebook or scan.
    static func paperVersusText(_ f: Facts) -> Verdict? {
        guard f.hasPaper, f.scanPages != nil || !f.textISBNs.isEmpty else { return nil }
        if let isbn = f.paperISBN, f.textISBNs.contains(isbn) { return .same }
        if let online = crosswalk(f) { return online }
        if let scan = f.scanPages, let printed = f.paperPages, printed > 0, scan > 0 {
            let ratio = Double(scan) / Double(printed)
            if (0.9...1.1).contains(ratio) { return .same }
            if ratio < 0.75 || ratio > 1.33 {
                return .different(["The printed book has \(printed) pages; the scan has \(scan)."])
            }
        }
        return .unknown("No matching ISBN or page count to compare the paper copy with.")
    }

    /// Open Library's crosswalk: different ISBNs can still be one edition's hardcover and ebook. Same work, same
    /// publisher and translator is the same text; a different translator or publisher, or another work, isn't.
    static func crosswalk(_ f: Facts) -> Verdict? {
        guard let paper = f.paperEdition, !paper.works.isEmpty, !f.textEditions.isEmpty else { return nil }
        guard let text = f.textEditions.first(where: { !Set($0.works).isDisjoint(with: paper.works) }) else {
            return f.textEditions.allSatisfy({ !$0.works.isEmpty })
                ? .different(["Open Library lists your paper copy and your ebook as different books."]) : nil
        }
        func names(_ list: [String]) -> Set<String> {
            Set(list.map { $0.lowercased().replacingOccurrences(of: "translated by", with: "").trimmingCharacters(in: .whitespacesAndNewlines) })
        }
        if !paper.translators.isEmpty, !text.translators.isEmpty, names(paper.translators).isDisjoint(with: names(text.translators)) {
            return .different(["Different translations: the paper copy is \(paper.translators[0]); the ebook is \(text.translators[0])."])
        }
        if !paper.publishers.isEmpty, !text.publishers.isEmpty, names(paper.publishers).isDisjoint(with: names(text.publishers)) {
            return .different(["Different publishers: the paper copy is from \(paper.publishers[0]); the ebook is from \(text.publishers[0])."])
        }
        return .same
    }

    /// The recording against the text: narrators read at about the same pace as Tolstoy's estimate, so a much
    /// shorter recording is usually abridged, and a much longer one holds more than this book.
    static func audioVersusText(_ f: Facts) -> Verdict? {
        guard let audio = f.audioSeconds, audio > 0 else { return nil }
        guard let text = f.textSeconds, text > 60 else {
            return .unknown("The text isn't all here yet to compare with the recording.")
        }
        let ratio = audio / text
        var chapters: String {
            guard let a = f.audioChapters, let t = f.textChapters, a > 1, t > 1, a != t else { return "" }
            return " The recording has \(a) chapters; the text has \(t)."
        }
        if (0.75...1.5).contains(ratio) { return .same }
        if ratio < 0.6 {
            return .different(["The recording (\(ListeningTime.short(audio))) is much shorter than the text (\(ListeningTime.short(text))), so it's probably abridged." + chapters])
        }
        if ratio > 1.8 {
            return .different(["The recording (\(ListeningTime.short(audio))) is much longer than the text (\(ListeningTime.short(text))); it may be another edition or include more than this book." + chapters])
        }
        return .unknown("The lengths are a little far apart (\(ListeningTime.short(audio)) and \(ListeningTime.short(text))).")
    }

    static func verdict(_ f: Facts) -> Verdict {
        let parts = [paperVersusText(f), audioVersusText(f)].compactMap { $0 }
        let reasons = parts.flatMap { part -> [String] in if case .different(let r) = part { return r } else { return [] } }
        if !reasons.isEmpty { return .different(reasons) }
        if !parts.isEmpty, parts.allSatisfy({ $0 == .same }) { return .same }
        let why = parts.compactMap { part -> String? in if case .unknown(let w) = part { return w } else { return nil } }
        return .unknown(why.first ?? "Not enough to compare.")
    }
}

extension Library {
    /// One row of the edition check: the linked book (its ebook or scan when there is one) and its verdict.
    struct EditionRow: Identifiable {
        let id: UUID
        let title: String
        let copies: [LinkedCopy]
        let verdict: EditionCheck.Verdict
        let markedFine: Bool
        /// Which kind to look for when fixing: the copy that doesn't match.
        let lookFor: FindEditionSheet.Show
        /// What was found, for Ask Claude (0.61.5).
        var facts = EditionCheck.Facts()
    }

    /// Every linked book with more than one copy, checked. Counting the text's length runs off the main actor.
    func editionRows(online: Bool = true) async -> [EditionRow] {
        struct Input: Sendable { let id: UUID; let title: String; let text: Book?; let epub: URL?; var facts: EditionCheck.Facts }
        var inputs: [Input] = []
        var copiesByID: [UUID: [LinkedCopy]] = [:]
        var seen = Set<UUID>()
        for item in books where kind(of: item) == .book {
            let copies = linkedCopies(of: item.id)
            guard copies.count > 1 else { continue }
            let textID = copies.first { !$0.kind.isPaper && $0.kind != .audiobook }?.bookID
            let audioID = copies.first { $0.kind == .audiobook }?.bookID
            let key = textID ?? audioID ?? item.id
            guard seen.insert(key).inserted else { continue }
            var facts = EditionCheck.Facts()
            if let paperCopy = copies.first(where: { $0.kind.isPaper }), let paper = printCopy(paperCopy.bookID) {
                facts.paperISBN = paper.isbn
                facts.paperPages = paper.pages
            }
            var text: Book?
            if let textID, let t = book(id: textID) {
                text = t
                facts.scanPages = isEPUB(textID) ? nil : t.pageCount
                facts.textChapters = sections(for: textID).count
            }
            if let audioID, let info = audioInfo(for: audioID) {
                facts.audioSeconds = info.duration
                facts.audioChapters = info.chapters.count
            }
            copiesByID[key] = copies
            inputs.append(Input(id: key, title: (text ?? item).title, text: text,
                                epub: textID.flatMap { isEPUB($0) ? store.epubURL(for: $0) : nil }, facts: facts))
        }
        let counted: [Input] = await Task.detached(priority: .userInitiated) {
            inputs.map { input in
                var input = input
                if let text = input.text {
                    if text.isFullyConverted {
                        input.facts.textSeconds = ListeningTime.estimate(book: text, at: .start, speed: 1).bookLeft
                    }
                    input.facts.textISBNs = input.epub.flatMap(ISBNFinder.epubISBN).map { [$0] }
                        ?? ISBNFinder.inText(text.pages.prefix(12).compactMap(\.text))
                }
                return input
            }
        }.value
        // Open Library crosswalk for paper copies whose ISBN isn't one of the ebook's: only the ISBNs are sent.
        let asks = counted.filter { $0.facts.paperISBN != nil && !$0.facts.textISBNs.isEmpty
            && !$0.facts.textISBNs.contains($0.facts.paperISBN ?? "") }
        let looked = online ? await EditionLookup.editions(asks.flatMap { [$0.facts.paperISBN!] + $0.facts.textISBNs }) : [:]
        let checked: [Input] = counted.map { input in
            var input = input
            if let isbn = input.facts.paperISBN, let paper = looked[isbn] {
                input.facts.paperEdition = paper
                input.facts.textEditions = input.facts.textISBNs.compactMap { looked[$0] }
            }
            return input
        }
        return checked.map { input in
            let verdict = EditionCheck.verdict(input.facts)
            let audioOff: Bool = EditionCheck.audioVersusText(input.facts).map { if case .different = $0 { return true } else { return false } } ?? false
            return EditionRow(id: input.id, title: input.title, copies: copiesByID[input.id] ?? [], verdict: verdict,
                              markedFine: editionOK.contains(input.id), lookFor: audioOff ? .audiobooks : .ebooks,
                              facts: input.facts)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func setEditionOK(_ id: UUID, _ ok: Bool) {
        if ok { editionOK.insert(id) } else { editionOK.remove(id) }
        try? store.saveEditionOK(editionOK)
    }
}

/// What a mismatch means for the reader and the one thing to do about it (0.73.0, Graham, 2026-12-20: "I wish the
/// solution was more self evident"). Worked out from the same facts the check uses.
struct EditionProblem: Equatable {
    enum Fix: Equatable { case fullRecording, fullText, matchingText }
    var verdict: String
    var why: String
    var fix: Fix
    var action: String
    var keep: String

    static func from(_ f: EditionCheck.Facts, reasons: [String]) -> EditionProblem {
        if let audio = f.audioSeconds, audio > 0, let text = f.textSeconds, text > 60 {
            let ratio = audio / text
            if ratio < 0.6 {
                let part = ratio < 0.35 ? "most of the text" : "parts of the text"
                return EditionProblem(verdict: "Your recording is shortened",
                                      why: "It runs \(ListeningTime.short(audio)); the full book runs about \(ListeningTime.short(text)). Listening will skip \(part).",
                                      fix: .fullRecording, action: "Find the full recording", keep: "Keep the short one")
            }
            if ratio > 1.8 {
                return EditionProblem(verdict: "Your ebook is shorter than the recording",
                                      why: "The recording runs \(ListeningTime.short(audio)); the ebook about \(ListeningTime.short(text)). The ebook may be shortened, or the recording holds more than this book.",
                                      fix: .fullText, action: "Find the full ebook", keep: "Keep both")
            }
        }
        if let line = reasons.first(where: { $0.hasPrefix("Different translations") }) {
            return EditionProblem(verdict: "Different translations", why: line + " The words won't line up.",
                                  fix: .matchingText, action: "Find the matching ebook", keep: "Keep both")
        }
        if let line = reasons.first(where: { $0.hasPrefix("The printed book has") || $0.hasPrefix("Different publishers") }) {
            return EditionProblem(verdict: "Your paper copy is another edition", why: line + " Page numbers won't line up.",
                                  fix: .matchingText, action: "Find the matching ebook", keep: "Keep both")
        }
        if reasons.isEmpty {
            return EditionProblem(verdict: "The words don't match",
                                  why: "A spot check didn't find the recording's words in the ebook: probably a different translation.",
                                  fix: .matchingText, action: "Find the matching ebook", keep: "Keep both")
        }
        return EditionProblem(verdict: "These copies don't match", why: reasons.joined(separator: " "),
                              fix: .matchingText, action: "Find a matching copy", keep: "Keep both")
    }
}
