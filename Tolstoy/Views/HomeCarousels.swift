import SwiftUI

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
                SectionHeader(title: title, systemImage: systemImage, count: items.count, seeAll: true)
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
                    if library.shelves.count > 1 {
                        if library.shelves.first?.id != shelf.id {
                            Button("Move shelf up", systemImage: "arrow.up") { library.nudgeShelf(shelf.id, by: -1) }
                        }
                        if library.shelves.last?.id != shelf.id {
                            Button("Move shelf down", systemImage: "arrow.down") { library.nudgeShelf(shelf.id, by: 1) }
                        }
                        Button("Reorder shelves", systemImage: "arrow.up.arrow.down") { dialogs.reorderingShelves = true }
                    }
                    Button("Delete shelf", systemImage: "trash", role: .destructive) {
                        dialogs.pendingShelfDelete = shelf
                    }
                }
            }
            .accessibilityLabel("\(title), \(Plural.count(items.count, "title", "titles")). See all")
            .accessibilityAddTraits(.isHeader)
            .accessibilityActions {
                if let shelf {
                    Button("Rename shelf") {
                        dialogs.renameShelfName = shelf.name
                        dialogs.renamingShelfID = shelf.id
                    }
                    if library.shelves.first?.id != shelf.id {
                        Button("Move shelf up") { library.nudgeShelf(shelf.id, by: -1) }
                    }
                    if library.shelves.last?.id != shelf.id {
                        Button("Move shelf down") { library.nudgeShelf(shelf.id, by: 1) }
                    }
                    Button("Delete shelf") { dialogs.pendingShelfDelete = shelf }
                }
            }

            if items.isEmpty {
                EmptyLine(text: emptyText)
                    .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items) { book in
                            WantableCover(book: book, width: 104, rank: { dialogs.rankingBook = $0 }, reorderable: true)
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
        case .all: return "Nothing here yet. Add a PDF, EPUB or audiobook with the Add button."
        case .mostWanted: return "Books you haven't finished appear here, in the order you choose."
        case .finished: return "Nothing finished yet."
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
                let title = library.book(id: id)?.title ?? "Removed title"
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
            ButtonRow(spacing: 12) {
                Button(chosen.count == group.bookIDs.count ? "Accept" : "Accept \(chosen.count)") {
                    queue.accept(group, books: chosen)
                }
                .buttonStyle(.tolstoyPrimary)
                .disabled(chosen.isEmpty)
                Button("Decline") { queue.decline(group) }
                    .buttonStyle(.tolstoySecondary)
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
