import SwiftUI

/// A cover that opens the book. A wanted book carries a ribbon with its place on the list.
struct WantableCover: View {
    let book: Book
    var width: CGFloat? = nil
    let rank: (Book) -> Void
    /// In the home rows, hold the ribbon and drag it up or down to reorder. Off in the grid, where it would fight scrolling.
    var reorderable = false

    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.coverZoom) private var coverZoom
    @State private var ribbonDrag: CGFloat = 0

    @ViewBuilder
    private func ribbon(_ place: Int) -> some View {
        let shown = WantRibbon(place: place)
            .padding(.trailing, 10)
            .offset(y: -3 + ribbonDrag)
            .transition(.move(edge: .top).combined(with: .opacity))
        if reorderable {
            // Hold first, then drag: a plain scroll or tap never reorders. One place per 30 points.
            shown.highPriorityGesture(LongPressGesture(minimumDuration: 0.3)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    // A light tap when the hold takes, so you know you can drag.
                    if case .second(true, nil) = value { Haptics.tap(.light) }
                    if case .second(true, let drag?) = value {
                        ribbonDrag = max(-24, min(24, drag.translation.height / 3))
                    }
                }
                .onEnded { value in
                    withAnimation(reduceMotion ? nil : .snappy) { ribbonDrag = 0 }
                    guard case .second(true, let drag?) = value else { return }
                    let steps = Int((drag.translation.height / 30).rounded(.towardZero))
                    for _ in 0..<abs(steps) {
                        if steps < 0 { library.moveWantUp(book.id) } else { library.moveWantDown(book.id) }
                    }
                    if steps != 0 { Haptics.tap(.rigid) }
                })
        } else {
            shown
        }
    }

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
                .coverZoomSource(book.id, in: coverZoom)
                // Only wanted books carry anything: a cloth ribbon with their place on the list. It sits inside the link,
                // so a tap on it opens the book like the rest of the cover.
                .overlay(alignment: .topTrailing) {
                    if let place = library.wantRank(book.id) {
                        ribbon(place)
                    }
                }
            }
            .accessibilityValue(library.wantRank(book.id).map { "Want to read, number \($0)" } ?? "")
            .buttonStyle(.plain)
        }
        .animation(.snappy, value: library.wantRank(book.id))
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: library.isWanted(book.id) ? "Remove from Want to read" : "Add to Want to read") {
            let adding = !library.isWanted(book.id)
            library.toggleWant(book.id)
            if adding, library.wantAbove(book.id) != nil { rank(book) }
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

/// Ribbons: the one cloth ribbon for everything you mark. On a wanted book it hangs from the cover, longer the higher
/// it is on the list (number 1 is longest), with its place on it.
struct WantRibbon: View {
    let place: Int
    /// Fixed length (Bound, the reader's bookmark); by default it follows the place.
    var length: CGFloat? = nil
    var label = true
    @ScaledMetric(relativeTo: .caption2) private var width: CGFloat = 20

    /// A red silk ribbon with gold numbers (5.6:1).
    static let red = RGB(hex: 0x9E1C24)
    static let gold = RGB(hex: 0xFFD54A)

    static func length(for place: Int) -> CGFloat { 30 + 5 * CGFloat(max(0, 6 - place)) }

    var body: some View {
        Text(label ? "\(place)" : "")
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(Paper.pigment(Self.gold))
            .minimumScaleFactor(0.6)
            .lineLimit(1)
            .frame(width: width, height: length ?? Self.length(for: place), alignment: .bottom)
            .padding(.bottom, 10)
            .background(Paper.pigment(Self.red), in: RibbonShape())
            .shadow(color: Look.shared.paper ? .clear : .black.opacity(0.25), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

/// A ribbon end with a V notch cut into its bottom.
struct RibbonShape: Shape {
    func path(in rect: CGRect) -> Path {
        let notch = min(rect.width * 0.45, 8)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - notch))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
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
                Button("Move up", systemImage: "arrow.up") { library.moveWantUp(bookID) }
            }
            if let place = library.wantRank(bookID), place < library.wantCountOnList {
                Button("Move down", systemImage: "arrow.down") { library.moveWantDown(bookID) }
            }
            Button("Remove from Want to read", systemImage: "bookmark.slash") { library.toggleWant(bookID) }
        } else {
            Button("Add to Want to read", systemImage: "bookmark") {
                library.toggleWant(bookID)
                Haptics.success()
                // Added below other books: ask about the one above it right away.
                if library.wantAbove(bookID) != nil { rank() }
            }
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
                    .buttonStyle(.tolstoyPrimary)
                    Button {
                        dismiss()
                    } label: {
                        Text("No, leave it at number \(rank)").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.tolstoySecondary)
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
                .buttonStyle(.tolstoyPrimary)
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
