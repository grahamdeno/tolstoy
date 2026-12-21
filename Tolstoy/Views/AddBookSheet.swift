import SwiftUI

/// Add a book (0.67.0): one sheet from the + in Library and Home. Pick where the book is; Tolstoy works out what
/// kind of book it is. Replaces the Add pill and the pull-down. The choice is run after the sheet closes, so the
/// file picker or the next sheet can open.
struct AddBookSheet: View {
    enum Choice: String, Identifiable {
        case files, folder, paper, free
        var id: String { rawValue }
    }

    @Binding var choice: Choice?
    @Environment(\.dismiss) private var dismiss
    @State private var more = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Where is the book?")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 4)
                    row(.files, "An audiobook or a book file", "From Files on this iPhone", "doc.badge.plus")
                    row(.folder, "A folder of books", "iCloud Drive, Google Drive, or a folder you choose", "folder")
                    row(.free, "Free classics", "Project Gutenberg and LibriVox", "gift")
                    DisclosureGroup(isExpanded: $more) {
                        row(.paper, "On paper", "Scan the barcode of a book you own in print", "barcode.viewfinder")
                            .padding(.top, 8)
                    } label: {
                        Text("More ways to add")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .tint(Theme.accent)
                }
                .padding(16)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Add a book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func pick(_ c: Choice) {
        Haptics.tap()
        choice = c
        dismiss()
    }

    private func row(_ c: Choice, _ title: String, _ detail: String, _ symbol: String) -> some View {
        Button { pick(c) } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Asks where new books go in the reading order (0.67.0): once per add, once for a batch. "Always do this" keeps
/// the answer for later adds (cleared in Settings). Only the reading order changes.
@Observable @MainActor
final class PlacementAsk {
    static let shared = PlacementAsk()
    /// Ask once this many unfinished books were already in the library. Fewer than this, and the new book just opens.
    nonisolated static let askAfterExistingBooks = 3

    nonisolated static func shouldAsk(existingUnfinished: Int) -> Bool {
        existingUnfinished >= askAfterExistingBooks
    }

    struct Pending: Identifiable { let id = UUID(); let bookIDs: [UUID] }
    var pending: Pending?
    private var before: Set<UUID>?

    /// Called as an add starts, when the new books aren't known by id.
    func begin(_ library: Library) { before = Set(library.books.map(\.id)) }

    /// Called when that add is over: asks about the books that weren't there before.
    func finish(_ library: Library, settings: AppSettings) {
        guard let before else { return }
        self.before = nil
        ask(library.books.map(\.id).filter { !before.contains($0) }, library: library, settings: settings)
    }

    func ask(_ ids: [UUID], library: Library, settings: AppSettings) {
        // 0.73.0: numbered pieces ("Part 092") aren't books to place; they're asked about in Loose parts instead.
        var fresh = ids.filter { id in
            guard let book = library.book(id: id) else { return false }
            return !library.isFinished(id) && !(library.isAudio(id) && LooseParts.isPartTitle(book.title))
        }
        // 0.69.0: another recording of an audiobook already here asks Switch instead (the first one only).
        if let id = fresh.first(where: { SwitchAsk.existing(for: $0, in: library) != nil }),
           let old = SwitchAsk.existing(for: id, in: library) {
            SwitchAsk.shared.offer(old: old, new: id)
            fresh.removeAll { $0 == id }
        }
        guard !fresh.isEmpty else { return }
        // The first few books already sit at the top. Asking where they go is an interrogation, so wait
        // until the reading order is long enough to be a real choice.
        let existing = library.books.filter { !fresh.contains($0.id) && !library.isFinished($0.id) }.count
        guard Self.shouldAsk(existingUnfinished: existing) else { return }
        if let raw = settings.newBookPlacement, let placement = WantList.Placement(rawValue: raw) {
            library.place(fresh, at: placement)
            return
        }
        let already = pending?.bookIDs ?? []
        pending = Pending(bookIDs: already + fresh.filter { !already.contains($0) })
    }
}

struct PlaceBookSheet: View {
    let bookIDs: [UUID]
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var always = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    Text(bookIDs.count == 1 ? "Where does it go in your reading order?" : "Where do they go in your reading order?")
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                    // 0.73.0 (Graham: "I didn't understand what I was selecting"): say plainly what this changes.
                    Text("This only sets where \(bookIDs.count == 1 ? "it sits" : "they sit") in your reading order, the list of what to read next. Nothing is played, moved or deleted.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                    Button(WantList.Placement.next.title) { choose(.next) }.buttonStyle(.tolstoyPrimary)
                    Button(WantList.Placement.middle.title) { choose(.middle) }.buttonStyle(.tolstoySecondary)
                    Button(WantList.Placement.last.title) { choose(.last) }.buttonStyle(.tolstoySecondary)
                    Toggle("Always do this for new books", isOn: $always)
                        .tint(Theme.accent)
                        .foregroundStyle(Theme.ink)
                        .frame(minHeight: 44)
                    Text("You can change this in Settings. \"Middle\" means halfway down your reading order.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                .padding(16)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Where it goes")
            .navigationBarTitleDisplayMode(.inline)
            // Not now leaves them where new books show: at the top, until the reader moves them.
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func choose(_ p: WantList.Placement) {
        Haptics.tap()
        library.place(bookIDs, at: p)
        if always { settings.newBookPlacement = p.rawValue }
        dismiss()
    }

    @ViewBuilder
    private var header: some View {
        if bookIDs.count == 1, let id = bookIDs.first, let book = library.book(id: id) {
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.system(.title3, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink)
                if let author = library.author(of: id), !author.isEmpty {
                    Text(author).font(.subheadline).foregroundStyle(Theme.secondary)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(bookIDs.count) new books").font(.system(.title3, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink)
                let names = bookIDs.prefix(3).compactMap { library.book(id: $0)?.title }
                Text(names.joined(separator: ", ") + (bookIDs.count > 3 ? " and \(bookIDs.count - 3) more" : ""))
                    .font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(3)
            }
        }
    }
}
