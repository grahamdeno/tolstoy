import SwiftUI

/// The bookmark on a cover: adds the book to the bottom of Want to read (then offers to rank it), or takes it off.
/// The ranking sheet is presented by the screen (`rank`), not the cover, so it survives the cover moving in a lazy row.
struct WantButton: View {
    let bookID: UUID
    let rank: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        let place = library.wantRank(bookID)
        Button {
            let adding = place == nil
            library.toggleWant(bookID)
            // Just added below other books: ask about the one above it right away.
            if adding, library.wantAbove(bookID) != nil { rank() }
        } label: {
            Image(systemName: place == nil ? "bookmark" : "bookmark.fill")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 28, height: 28)
                .background(Theme.accent, in: Circle())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(place.map { "In Want to read, number \($0). Remove" } ?? "Add to Want to read")
    }
}

/// A cover that opens the book, with the Want to read bookmark on its corner.
struct WantableCover: View {
    let book: Book
    var width: CGFloat? = nil
    let rank: (Book) -> Void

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
            WantButton(bookID: book.id) { rank(book) }
                .offset(x: 10, y: -10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: library.isWanted(book.id) ? "Remove from Want to read" : "Add to Want to read") {
            library.toggleWant(book.id)
        }
        .accessibilityActions {
            if let place = library.wantRank(book.id) {
                if place > 1 {
                    Button("Move up in Want to read") {
                        library.moveWantUp(book.id)
                        AccessibilityNotification.Announcement("Number \(place - 1) in Want to read").post()
                    }
                }
                if place < library.wantCountOnList {
                    Button("Move down in Want to read") {
                        library.moveWantDown(book.id)
                        AccessibilityNotification.Announcement("Number \(place + 1) in Want to read").post()
                    }
                }
            }
        }
    }
}

/// Want to read items for a cover's long-press menu.
struct WantMenu: View {
    let bookID: UUID
    let rank: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        if library.isWanted(bookID) {
            if library.wantAbove(bookID) != nil {
                Button("Rank in Want to read", systemImage: "arrow.up.arrow.down") { rank() }
            }
            Button("Remove from Want to read", systemImage: "bookmark.slash") { library.toggleWant(bookID) }
        } else {
            Button("Add to Want to read", systemImage: "bookmark") { library.toggleWant(bookID) }
        }
    }
}

/// Ranks one book by comparing it only with the book just above it: "Do you want to read this more than that?"
/// Yes swaps them and asks about the next one up; Not more leaves it where it is.
struct WantRankView: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let book = library.book(id: bookID), let rank = library.wantRank(bookID) {
                    if let aboveID = library.wantAbove(bookID), let above = library.book(id: aboveID) {
                        compare(book, above: above, rank: rank)
                    } else {
                        done(book)
                    }
                } else {
                    Text("This isn't on your Want to read list.")
                        .foregroundStyle(Theme.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SheetGround())
            .navigationTitle("Want to read")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private func compare(_ book: Book, above: Book, rank: Int) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("Do you want to read this one more?")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) { pair(book, above: above, rank: rank) }
                    VStack(spacing: 16) { pair(book, above: above, rank: rank) }
                }
                VStack(spacing: 10) {
                    Button {
                        library.moveWantUp(bookID)
                        AccessibilityNotification.Announcement("Moved up to number \(rank - 1)").post()
                    } label: {
                        Text("Yes, this one").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(FilledButtonStyle(fill: Theme.accent, label: Theme.onAccent))
                    Button {
                        dismiss()
                    } label: {
                        Text("No, leave it at number \(rank)").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                }
            }
        }
    }

    @ViewBuilder
    private func pair(_ book: Book, above: Book, rank: Int) -> some View {
        side(book, caption: "This one, now number \(rank)")
        side(above, caption: "The one above, number \(rank - 1)")
    }

    private func side(_ book: Book, caption: String) -> some View {
        VStack(spacing: 8) {
            BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 120)
                .accessibilityHidden(true)
            Text(book.title)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(caption)
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func done(_ book: Book) -> some View {
        VStack(spacing: 16) {
            BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 120)
                .accessibilityHidden(true)
            Text("\(book.title) is at the top of your Want to read list.")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity, minHeight: 44) }
                .buttonStyle(FilledButtonStyle(fill: Theme.accent, label: Theme.onAccent))
        }
    }
}

/// Drag shelves into the order they appear on the home screen. Each row also has Move up and Move down for VoiceOver.
struct ShelfOrderView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(library.shelves) { shelf in
                        Text(shelf.name)
                            .foregroundStyle(Theme.ink)
                            .frame(minHeight: 44, alignment: .leading)
                            .accessibilityActions {
                                Button("Move up") { library.nudgeShelf(shelf.id, by: -1) }
                                Button("Move down") { library.nudgeShelf(shelf.id, by: 1) }
                            }
                    }
                    .onMove { library.moveShelf(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("Drag a shelf by its handle. Shelves show on the home screen in this order, below Books and Documents.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(SheetGround())
            .navigationTitle("Reorder shelves")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
