import SwiftUI

/// "Now reading": large covers that snap to the center, with an amber ribbon for progress
/// and a play button that resumes listening without opening the book.
struct NowReadingCarousel: View {
    let books: [Book]
    @Binding var dialogs: LibraryDialogState

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Now reading")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 18) {
                    ForEach(books) { book in
                        NowReadingCard(book: book)
                            .coverActions(book, dialogs: $dialogs)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .scaleEffect(reduceMotion ? 1 : (phase.isIdentity ? 1 : 0.82))
                                    .opacity(phase.isIdentity ? 1 : 0.6)
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, 60, for: .scrollContent)
            .frame(height: 300)
        }
    }
}

private struct NowReadingCard: View {
    let book: Book

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player

    private var playing: Bool { player.isActive(for: book.id) && player.isPlaying }
    private var progress: Double {
        guard book.pageCount > 0 else { return 0 }
        return min(1, Double(book.position.page + 1) / Double(book.pageCount))
    }

    var body: some View {
        VStack(spacing: 10) {
            NavigationLink(value: LibraryRoute.book(book.id)) {
                BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 160)
                    .overlay(alignment: .bottom) {
                        Ribbon(progress: progress)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 12)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(book.title), \(library.unitName(for: book.id).lowercased()) \(book.position.page + 1) of \(book.pageCount)")
            .accessibilityHint("Opens the book")

            HStack(spacing: 10) {
                Text(book.title)
                    .font(.system(.footnote, design: .serif).weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if book.convertedCount > 0 {
                    Button {
                        player.toggle(bookID: book.id)
                    } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 44, height: 44)
                            .background(Theme.accent, in: Circle())
                    }
                    .accessibilityLabel(playing ? "Pause \(book.title)" : "Listen to \(book.title)")
                }
            }
            .frame(width: 168)
        }
    }
}

/// A thin amber ribbon showing how far along a book is, echoing the app icon.
struct Ribbon: View {
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.55))
                Capsule().fill(Theme.accent)
                    .frame(width: max(6, geo.size.width * progress))
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// One section of the home screen: a title with a count, "See all", and a sideways row of covers.
struct ShelfRow: View {
    let title: String
    let filter: LibraryFilter
    let systemImage: String
    @Binding var dialogs: LibraryDialogState
    /// For a reader's own shelf: rename and delete sit on a long press of the heading, so covers keep their own menu.
    var shelf: Shelf? = nil

    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player

    var body: some View {
        let items = library.items(filter)
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: LibraryRoute.collection(filter)) {
                HStack(spacing: 8) {
                    Image(systemName: systemImage)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.system(.title3, design: .serif).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    Text("\(items.count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondary)
                    Spacer()
                    Text("See all")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .contextMenu {
                if let shelf {
                    Button("Rename shelf", systemImage: "pencil") {
                        dialogs.renameShelfName = shelf.name
                        dialogs.renamingShelfID = shelf.id
                    }
                    Button("Delete shelf", systemImage: "trash", role: .destructive) {
                        dialogs.pendingShelfDelete = shelf
                    }
                }
            }
            .accessibilityLabel("\(title), \(items.count) \(items.count == 1 ? "item" : "items"). See all")
            .accessibilityAddTraits(.isHeader)
            .accessibilityActions {
                if let shelf {
                    Button("Rename shelf") {
                        dialogs.renameShelfName = shelf.name
                        dialogs.renamingShelfID = shelf.id
                    }
                    Button("Delete shelf") { dialogs.pendingShelfDelete = shelf }
                }
            }

            if items.isEmpty {
                Text(emptyText)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items) { book in
                            WantableCover(book: book, width: 104)
                                .coverActions(book, dialogs: $dialogs)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    private var emptyText: String {
        switch filter {
        case .shelf: return "Nothing here yet. Open the shelf to add books."
        case .kind(let kind): return "No \(kind.pluralTitle.lowercased()) yet."
        case .all: return "No items yet."
        case .mostWanted: return "Tap + on any cover to want it more."
        }
    }
}

/// The "+" on a cover: one tap adds one to how much the reader wants to read this book.
struct WantButton: View {
    let bookID: UUID
    @Environment(Library.self) private var library

    var body: some View {
        let count = library.wantCount(bookID)
        Button {
            library.plusOne(bookID)
        } label: {
            Text(count > 0 ? "+\(count)" : "+")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 8)
                .frame(minWidth: 28, minHeight: 24)
                .background(Theme.accent, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "Want to read, \(count). Add one" : "Want to read. Add one")
    }
}

/// A cover that opens the book, with the want "+" on its corner and lower/reset in its menu.
struct WantableCover: View {
    let book: Book
    var width: CGFloat? = nil

    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player

    var body: some View {
        ZStack(alignment: .topTrailing) {
            NavigationLink(value: LibraryRoute.book(book.id)) {
                CoverTile(
                    book: book,
                    pdfURL: library.pdfURL(for: book.id),
                    converting: conversion.isConverting(book.id),
                    waiting: conversion.isWaiting(book.id),
                    playing: player.isActive(for: book.id) && player.isPlaying
                )
                .frame(width: width)
            }
            .buttonStyle(.plain)
            WantButton(bookID: book.id)
                .offset(x: 10, y: -10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Want this more") { library.plusOne(book.id) }
        .accessibilityAction(named: "Want this less") { library.lowerWant(book.id) }
    }
}

/// Lower or reset a book's want count (in case of an extra tap).
struct WantMenu: View {
    let bookID: UUID
    @Environment(Library.self) private var library

    var body: some View {
        if library.wantCount(bookID) > 0 {
            Button("Want this less", systemImage: "minus.circle") { library.lowerWant(bookID) }
            Button("Reset want count", systemImage: "arrow.counterclockwise") { library.resetWant(bookID) }
        }
    }
}

/// One shelf from Claude's plan: its name, its books (all ticked), Accept or Decline.
struct ShelfGroupCard: View {
    let group: ShelfGroupSuggestion
    let remaining: Int

    @Environment(Library.self) private var library
    @Environment(ShelfSuggestionQueue.self) private var queue
    @State private var chosen: Set<UUID> = []
    @State private var ready = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text(remaining > 1 ? "Suggested shelf, 1 of \(remaining)" : "Suggested shelf")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(group.name)
                    .font(.system(.title3, design: .serif).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Text(group.shelfID == nil ? "new shelf" : "your shelf")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
            }
            ForEach(group.bookIDs, id: \.self) { id in
                let title = library.book(id: id)?.title ?? "Removed item"
                Button {
                    if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: chosen.contains(id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(chosen.contains(id) ? Theme.accent : Theme.secondary)
                            .accessibilityHidden(true)
                        Text(title)
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityAddTraits(chosen.contains(id) ? .isSelected : [])
            }
            HStack(spacing: 12) {
                Button(chosen.count == group.bookIDs.count ? "Accept" : "Accept \(chosen.count)") {
                    queue.accept(group, books: chosen)
                }
                .buttonStyle(FilledButtonStyle(fill: Theme.accent, label: Theme.onAccent))
                .disabled(chosen.isEmpty)
                Button("Decline") { queue.decline(group) }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                    .frame(minHeight: 44)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .onAppear {
            if !ready { chosen = Set(group.bookIDs); ready = true }
        }
    }
}
