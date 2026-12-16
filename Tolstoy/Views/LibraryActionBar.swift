import SwiftUI

/// The pills at the top of the Library (from 0.46.0): Organize, Shelves and Now reading (Add moved to the + in 0.67.0). Tapping a pill,
/// or pulling down on the row, opens its panel of actions on glass; tapping it again, or pushing up, closes it.
/// Replaces the + menu and the list at the bottom of the Library.
struct LibraryActionBar: View {
    enum Pill: String, CaseIterable, Identifiable {
        case jobs, add, organize, shelves, reading
        var id: String { rawValue }
        var title: String {
            switch self {
            case .jobs: return "Jobs"
            case .add: return "Add"
            case .organize: return "Organize"
            case .shelves: return "Shelves"
            case .reading: return "Now reading"
            }
        }
        var systemImage: String {
            switch self {
            case .jobs: return "arrow.down.circle"
            case .add: return "plus"
            case .organize: return "wand.and.stars"
            case .shelves: return "books.vertical"
            case .reading: return "book"
            }
        }
    }

    struct Actions {
        var addFiles: () -> Void
        var addFromBackup: () -> Void
        var addPaper: () -> Void
        var findFree: () -> Void
        var sort: () -> Void
        var tidy: () -> Void
        var resortAll: () -> Void
        var findCovers: () -> Void
        var tidyTitles: () -> Void
        var newShelf: () -> Void
        var reorderShelves: () -> Void
        // 0.67.0: from the Discover tab, which is gone.
        var talkLibrary: () -> Void
        var checkEditions: () -> Void
        var missingAudiobooks: () -> Void
        var exportList: () -> Void
    }

    let actions: Actions
    let readingNow: [Book]
    let sorting: Bool
    let checkingCovers: Bool
    @Binding var open: Pill?

    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion
    @Environment(OnDeviceQueue.self) private var onDevice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Jobs shows only while something is running or just finished.
    private var pills: [Pill] {
        // 0.67.0: Add is the + in the bar (Add a book sheet), so its pill and the pull-down are gone.
        Pill.allCases.filter { $0 != .add && ($0 != .jobs || JobsPanel.hasJobs(conversion: conversion, onDevice: onDevice)) }
    }

    var body: some View {
        VStack(spacing: 10) {
            pillRow
            if let open {
                panel(for: open)
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .padding(.horizontal, 12)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
    }

    // MARK: Pills

    private var pillRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(pills) { pill in
                    pillButton(pill)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    @ViewBuilder
    private func pillButton(_ pill: Pill) -> some View {
        let selected = open == pill
        let count = pill == .jobs ? JobsPanel.activeCount(conversion: conversion, onDevice: onDevice) : 0
        let title = count > 0 ? "\(pill.title) · \(count)" : pill.title
        let label = Label(title, systemImage: pill.systemImage)
            .font(.subheadline.weight(selected ? .bold : .semibold))
            .foregroundStyle(selected ? Theme.ink : Theme.secondary)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        Button { toggle(open == pill ? nil : pill) } label: {
            if selected {
                label.glass(Capsule())
            } else {
                label
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? "Closes \(pill.title)" : "Opens \(pill.title)")
    }

    private func toggle(_ pill: Pill?) {
        Haptics.tap()
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy) { open = pill }
    }

    // MARK: Panels

    @ViewBuilder
    private func panel(for pill: Pill) -> some View {
        switch pill {
        case .add:
            circles([
                Circle_(title: "Add files", systemImage: "doc.badge.plus", hint: "PDFs, EPUBs or audiobooks", run: actions.addFiles),
                Circle_(title: "Backup folders", systemImage: "folder.badge.plus",
                        hint: "Audiobook folders, including books split into .part pieces, joined on this iPhone",
                        run: actions.addFromBackup),
                Circle_(title: "Book on paper", systemImage: "barcode.viewfinder", hint: "Scan or type an ISBN", run: actions.addPaper),
                Circle_(title: "Find a free book", systemImage: "gift", hint: "Project Gutenberg and LibriVox", run: actions.findFree),
            ])
        case .organize:
            circles([
                Circle_(title: sorting ? "Sorting…" : "Sort onto shelves", systemImage: "sparkles",
                      hint: "Claude suggests a shelf for each book that isn't on one. You accept or decline each shelf.",
                      run: actions.sort, disabled: sorting),
                Circle_(title: "Find duplicates", systemImage: "square.on.square",
                      hint: "Finds duplicate copies on your iPhone.", run: actions.tidy),
                Circle_(title: "Re-sort every book", systemImage: "arrow.triangle.2.circlepath",
                      hint: "Claude checks every book's shelf and suggests moves. Sends titles and short openings to Anthropic.",
                      run: actions.resortAll, disabled: sorting),
                Circle_(title: checkingCovers ? "Checking…" : "Find missing covers", systemImage: "photo.on.rectangle",
                      hint: "Finds a cover for books that have none.", run: actions.findCovers, disabled: checkingCovers),
                Circle_(title: "Tidy titles", systemImage: "character.cursor.ibeam",
                      hint: "Cleans up titles that look like file names. You choose which.", run: actions.tidyTitles),
                Circle_(title: "Check editions", systemImage: "checkmark.seal",
                      hint: "Are your audiobook, ebook and paper copy the same edition?", run: actions.checkEditions),
                Circle_(title: "Missing audiobooks", systemImage: "headphones",
                      hint: "Books with no audiobook, and audiobooks to link", run: actions.missingAudiobooks),
                Circle_(title: "Talk about your library", systemImage: "bubble.left.and.text.bubble.right",
                      hint: "Ask Claude about your books and reading order", run: actions.talkLibrary),
                Circle_(title: "Export book list", systemImage: "list.bullet.rectangle",
                      hint: "For sharing, with ISBNs", run: actions.exportList),
            ])
        case .shelves:
            VStack(spacing: 14) {
                shelfCards
                circles(shelfCircles)
            }
        case .reading:
            ReadingNowPanel(books: readingNow)
        case .jobs:
            JobsPanel()
        }
    }

    private var shelfCircles: [Circle_] {
        var items: [Circle_] = [Circle_(title: "New shelf", systemImage: "folder.badge.plus", hint: nil, run: actions.newShelf)]
        if library.shelves.count > 1 {
            items.append(Circle_(title: "Reorder shelves", systemImage: "arrow.up.arrow.down", hint: nil, run: actions.reorderShelves))
        }
        return items
    }

    private struct Circle_: Identifiable {
        let title: String
        let systemImage: String
        let hint: String?
        let run: () -> Void
        var disabled = false
        var id: String { systemImage }
    }

    private func circles(_ items: [Circle_]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12, alignment: .top)], spacing: 14) {
            ForEach(items) { item in
                Button {
                    Haptics.tap()
                    item.run()
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: item.systemImage)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 56, height: 56)
                            .background(Theme.ink.opacity(0.07), in: Circle())
                            .accessibilityHidden(true)
                        Text(item.title)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(item.disabled)
                .opacity(item.disabled ? 0.55 : 1)
                .accessibilityHint(item.hint ?? "")
            }
        }
    }

    private struct ShelfCard: Identifiable {
        let title: String
        let count: Int
        let filter: LibraryFilter
        var id: String { title + "\(filter)" }
    }

    private var shelfCardItems: [ShelfCard] {
        var cards: [ShelfCard] = [ShelfCard(title: "Everything", count: library.shelfBooks.count, filter: .all)]
        let wanted = library.items(.mostWanted).count
        if wanted > 0 { cards.append(ShelfCard(title: "Reading order", count: wanted, filter: .mostWanted)) }
        for shelf in library.shelves {
            cards.append(ShelfCard(title: shelf.name, count: library.items(.shelf(shelf.id)).count, filter: .shelf(shelf.id)))
        }
        let finished = library.items(.finished).count
        if finished > 0 { cards.append(ShelfCard(title: "Finished", count: finished, filter: .finished)) }
        return cards
    }

    private var shelfCards: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(shelfCardItems) { card in
                    NavigationLink(value: LibraryRoute.collection(card.filter)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(card.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(2)
                            Text(Plural.count(card.count, "title", "titles"))
                                .font(.caption)
                                .foregroundStyle(Theme.secondary)
                        }
                        .frame(width: 124, alignment: .leading)
                        .frame(minHeight: 44)
                        .padding(12)
                        .background(Theme.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// The Now reading panel: what's on Now reading (long-press for Not now), and the books set aside,
/// each one tap from coming back.
private struct ReadingNowPanel: View {
    let books: [Book]
    @Environment(Library.self) private var library

    private var setAside: [Book] {
        library.shelfBooks.filter { library.notNow.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if books.isEmpty {
                Text("Nothing on Now reading. Open a book to put it here.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(books) { book in
                            NavigationLink(value: LibraryRoute.book(book.id)) {
                                VStack(alignment: .leading, spacing: 6) {
                                    BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 64)
                                        .accessibilityHidden(true)
                                    Text(book.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(2)
                                        .frame(width: 72, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Not now", systemImage: "moon.zzz") { withAnimation(.snappy) { library.setNotNow(book.id) } }
                            }
                            .accessibilityLabel(book.title)
                            .accessibilityAction(named: "Not now") { library.setNotNow(book.id) }
                        }
                    }
                }
                Text("Touch and hold a book, then Not now, to take it off. Opening it again brings it back.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !setAside.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Set aside")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondary)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(setAside) { book in
                        HStack {
                            Text(book.title)
                                .font(.subheadline)
                                .foregroundStyle(Theme.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Bring back") { withAnimation(.snappy) { library.clearNotNow(book.id) } }
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                                .accessibilityLabel("Bring back \(book.title)")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
