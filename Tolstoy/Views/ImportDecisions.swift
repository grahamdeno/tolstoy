import AVFoundation
import SwiftUI

/// After an import, one decision per new book that matches one already in the library.
enum ImportDecision: Hashable {
    /// The new book duplicates one already here: the same file, or the same title in the same form.
    case duplicate(new: UUID, existing: UUID, identical: Bool)
    /// An audiobook and an ebook or PDF with the same title: offer to pair them.
    case pair(audio: UUID, text: UUID)
}

struct ImportDecisionList: Identifiable {
    let id = UUID()
    var items: [ImportDecision]
    /// From Check shelves and duplicates: both copies are books already in the library, so nothing is deleted
    /// without asking, Keep both is always offered, and Skip the rest only closes.
    var scan = false
}

/// Steps through the decisions one at a time: compare duplicates side by side, or offer to pair.
struct ImportDecisionsView: View {
    let list: ImportDecisionList
    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var confirmReplace = false
    @State private var confirmKeepOlder = false

    private var current: ImportDecision? { list.items[safe: index] }

    var body: some View {
        NavigationStack {
            Group {
                switch current {
                case .duplicate(let new, let existing, let identical):
                    if library.book(id: new) != nil, library.book(id: existing) != nil {
                        DuplicateCompareView(newID: new, existingID: existing, identical: identical && !list.scan,
                                             scan: list.scan,
                                             keepExisting: { if list.scan { confirmKeepOlder = true } else { remove(new) } },
                                             keepNew: identical && !list.scan ? nil : { confirmReplace = true },
                                             keepBoth: identical && !list.scan ? nil : { next() })
                            .alert("Delete the newer copy?", isPresented: $confirmKeepOlder) {
                                Button("Delete it", role: .destructive) { remove(new) }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text(ImportDecisionsView.lossMessage(library: library, bookID: new))
                            }
                            .alert("Delete the copy in your library?", isPresented: $confirmReplace) {
                                Button("Delete it", role: .destructive) { remove(existing) }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text(ImportDecisionsView.lossMessage(library: library, bookID: existing))
                            }
                    } else {
                        Color.clear.onAppear { next() }
                    }
                case .pair(let audio, let text):
                    pairOffer(audio: audio, text: text)
                case nil:
                    Color.clear.onAppear { dismiss() }
                }
            }
            .id(index)
            .background(SheetGround())
            .navigationTitle(list.items.count > 1 ? "\(min(index + 1, list.items.count)) of \(list.items.count)" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if list.items.count - index > 1 {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(list.scan ? "Stop here" : "Skip the rest") { if list.scan { dismiss() } else { skipRest() } }
                            .accessibilityHint(list.scan ? "Keeps every remaining copy as it is."
                                               : "Keeps what's already in your library and leaves the rest unlinked.")
                    }
                }
            }
        }
        .interactiveDismissDisabled(!list.scan)
    }

    private func pairOffer(audio: UUID, text: UUID) -> some View {
        let title = library.book(id: text)?.title ?? ""
        return ScrollView {
            VStack(spacing: 20) {
                HStack(spacing: 16) {
                    BookCover(title: title, pdfURL: library.pdfURL(for: text), width: 110).accessibilityHidden(true)
                    BookCover(title: title, pdfURL: library.pdfURL(for: audio), width: 110).accessibilityHidden(true)
                }
                Text("Link \(title)?")
                    .font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                Text("You have it as an audiobook and to read. Linked, they show as one book: listen to the narrator or read, and switching keeps your place by chapter.")
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    library.pair(audio: audio, text: text)
                    next()
                } label: { Text("Link them").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(.tolstoyPrimary)
                Button { next() } label: { Text("Keep them separate").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(.tolstoySecondary)
            }
            .padding(20)
        }
    }

    private func remove(_ bookID: UUID) {
        if player.isActive(for: bookID) { player.stop() }
        library.delete(bookID: bookID)
        next()
    }

    private func next() {
        index += 1
        if index >= list.items.count { dismiss() }
    }

    /// Keeps everything already in the library: remaining duplicates aren't added, remaining pairs stay separate.
    private func skipRest() {
        for item in list.items[index...] {
            if case .duplicate(let new, _, _) = item {
                if player.isActive(for: new) { player.stop() }
                library.delete(bookID: new)
            }
        }
        dismiss()
    }

    /// "Your place, 12 notes and 1 conversation in this copy will be deleted."
    @MainActor
    static func lossMessage(library: Library, bookID: UUID) -> String {
        guard let book = library.book(id: bookID) else { return "" }
        var parts: [String] = []
        if book.position != .start || library.isAudio(bookID) && (library.audioInfo(for: bookID)?.seconds ?? 0) > 0 { parts.append("your place") }
        let notes = library.notes(for: bookID).count
        if notes > 0 { parts.append("\(notes) \(notes == 1 ? "note" : "notes")") }
        if !library.chat(for: bookID).messages.isEmpty { parts.append("your conversation") }
        if !library.isAudio(bookID), !library.isEPUB(bookID), book.convertedCount > 0 {
            parts.append("\(book.convertedCount) converted \(book.convertedCount == 1 ? "page" : "pages")")
        }
        var also: [String] = []
        if let shelf = library.shelf(containing: bookID) { also.append("its place on \(shelf.name)") }
        if library.isWanted(bookID) { also.append("its place in your reading order") }
        if library.isFinished(bookID) { also.append("being marked finished") }
        if library.partner(of: bookID) != nil { also.append("its link to the other copy") }
        var alsoText: String = also.isEmpty ? "" : " It also loses " + join(also) + "."
        if let others = library.otherCopiesLine(deleting: bookID) { alsoText += " " + others }
        guard !parts.isEmpty else { return "Nothing you've added to it is lost. The file itself is deleted." + alsoText }
        let list = join(parts)
        return "\(list.prefix(1).uppercased() + list.dropFirst()) in this copy will be deleted. Notes can't move to the other copy, because its pages are different." + alsoText
    }

    private static func join(_ parts: [String]) -> String {
        parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
    }
}

/// Two copies side by side, with what each one has, so the reader can pick.
struct DuplicateCompareView: View {
    let newID: UUID
    let existingID: UUID
    let identical: Bool
    var scan = false
    let keepExisting: () -> Void
    /// Nil for identical files: there's nothing to gain by replacing one with the same file.
    let keepNew: (() -> Void)?
    let keepBoth: (() -> Void)?

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(SpeechPlayer.self) private var player
    @State private var sample: AVPlayer?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text(identical ? "These are the same file." : "You may already have this.")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) { columns }
                    VStack(spacing: 18) { columns }
                }
                VStack(spacing: 10) {
                    Button(action: keepExisting) { Text(scan ? "Keep the older copy" : "Keep the one I have").frame(maxWidth: .infinity, minHeight: 44) }
                        .buttonStyle(.tolstoyPrimary)
                    if let keepNew {
                        Button(action: keepNew) { Text(scan ? "Keep the newer copy" : "Keep the new one").frame(maxWidth: .infinity, minHeight: 44) }
                            .buttonStyle(.tolstoySecondary)
                    }
                    if let keepBoth {
                        Button(action: keepBoth) { Text("Keep both").frame(maxWidth: .infinity, minHeight: 44) }
                            .buttonStyle(.tolstoySecondary)
                    }
                }
            }
            .padding(20)
        }
        .onDisappear { sample?.pause() }
    }

    @ViewBuilder
    private var columns: some View {
        column(existingID, heading: "In your library")
        column(newID, heading: "Just added")
    }

    private func column(_ id: UUID, heading: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(heading)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .accessibilityAddTraits(.isHeader)
            if let book = library.book(id: id) {
                BookCover(title: book.title, pdfURL: library.pdfURL(for: id), width: 110)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                Text(book.title)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(DuplicateFacts.lines(library: library, settings: settings, bookID: id), id: \.self) { line in
                    Text(line)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let url = library.audioFileURL(for: id) {
                    Button {
                        playSample(url)
                    } label: {
                        Label("Play a sample", systemImage: "play.circle").frame(minHeight: 44)
                    }
                    .tint(Theme.accent)
                } else if let preview = DuplicateFacts.preview(book) {
                    Text(preview)
                        .font(.system(.footnote, design: .serif))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(6)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityLabel("Opening: \(preview)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Thirty seconds from a minute in, quietly, with no change to the listener's place.
    private func playSample(_ url: URL) {
        sample?.pause()
        player.pause()
        let samplePlayer = AVPlayer(url: url)
        samplePlayer.seek(to: CMTime(seconds: 60, preferredTimescale: 600))
        sample = samplePlayer
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        samplePlayer.play()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            if sample === samplePlayer { samplePlayer.pause() }
        }
    }
}

/// What each copy has, in plain lines.
enum DuplicateFacts {
    @MainActor
    static func lines(library: Library, settings: AppSettings, bookID: UUID) -> [String] {
        guard let book = library.book(id: bookID) else { return [] }
        var lines: [String] = []
        if let audio = library.audioInfo(for: bookID) {
            lines.append("Audiobook, \(AudioChapters.durationLabel(audio.duration)), \(audio.chapters.count) chapters")
            if audio.seconds > 0 { lines.append("Listened to \(Int((audio.seconds / max(audio.duration, 1) * 100).rounded()))%") }
        } else if library.isEPUB(bookID) {
            lines.append("EPUB, \(book.pageCount) chapters")
        } else {
            lines.append("Scanned PDF, \(book.pageCount) pages")
            if book.isFullyConverted {
                lines.append("All pages converted")
            } else {
                let left = book.pageCount - book.convertedCount
                lines.append("\(book.convertedCount) of \(book.pageCount) converted; the rest costs \(ConvertCost.label(ConvertCost.estimate(pages: left, model: settings.model)))")
            }
            if let size = fileSize(library.pdfURL(for: bookID)) { lines.append(size) }
        }
        if !library.isAudio(bookID), book.position != .start, book.pageCount > 0 {
            lines.append("You're at \(library.unitName(for: bookID).lowercased()) \(book.position.page + 1)")
        }
        let notes = library.notes(for: bookID).count
        lines.append(notes == 0 ? "No notes" : "\(notes) \(notes == 1 ? "note" : "notes")")
        if !library.chat(for: bookID).messages.isEmpty { lines.append("Has a conversation") }
        return lines
    }

    /// The first few lines of text, for telling two scans or editions apart.
    static func preview(_ book: Book) -> String? {
        guard let text = book.pages.lazy.compactMap({ $0.text }).first(where: { !FigureMarkup.plainText($0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        return String(FigureMarkup.plainText(text).prefix(280))
    }

    private static func fileSize(_ url: URL) -> String? {
        guard let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Pick the book to pair with: audiobooks for an ebook or PDF, and the other way round. Same-title books first.
struct PairPickerView: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                let choices = candidates
                if choices.isEmpty, !query.isEmpty {
                    Text("Nothing matches “\(query)”.").foregroundStyle(Theme.secondary)
                } else if choices.isEmpty {
                    Text(library.isAudio(bookID)
                         ? "No unlinked ebooks or PDFs in your library."
                         : "No unlinked audiobooks in your library. Add one with the Add button in the Library.")
                        .foregroundStyle(Theme.secondary)
                }
                ForEach(choices) { other in
                    Button {
                        if library.isAudio(bookID) { library.pair(audio: bookID, text: other.id) } else { library.pair(audio: other.id, text: bookID) }
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            BookCover(title: other.title, pdfURL: library.pdfURL(for: other.id), width: 36).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(other.title).foregroundStyle(Theme.ink)
                                if let author = library.author(of: other.id) {
                                    Text(author).font(.subheadline).foregroundStyle(Theme.secondary)
                                }
                            }
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Title or author")
            .scrollContentBackground(.hidden)
            .background(SheetGround())
            .task { library.findAuthors() }
            .navigationTitle(library.isAudio(bookID) ? "Link with" : "Link with an audiobook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private var candidates: [Book] {
        guard let me = library.book(id: bookID) else { return [] }
        let wantAudio = !library.isAudio(bookID)
        let words = query.trimmingCharacters(in: .whitespaces)
        return library.books
            .filter { $0.id != bookID && library.isAudio($0.id) == wantAudio && library.partner(of: $0.id) == nil }
            .filter { book in
                // Every typed word must appear in the title or the author, ignoring case and accents.
                words.isEmpty || words.split(separator: " ").allSatisfy { word in
                    let haystack = book.title + " " + (library.author(of: book.id) ?? "")
                    return haystack.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
            .sorted { a, b in
                let ma = TitleMatch.same(a.title, me.title), mb = TitleMatch.same(b.title, me.title)
                return ma != mb ? ma : a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
    }
}
