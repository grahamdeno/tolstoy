import SwiftUI

/// Want to read as one list in the reader's order: number, small cover, title, author. Hold a row and drag it to a
/// new place; swipe to take a book off; tap to open it. VoiceOver moves rows with actions instead of dragging.
struct WantListView: View {
    @Environment(Library.self) private var library
    @State private var naming: Book?
    @State private var typed = ""

    private var books: [Book] { library.visibleWantOrder.compactMap { library.book(id: $0) } }

    var body: some View {
        let books = self.books
        List {
            if books.isEmpty {
                EmptyLine(text: "Books you want to read next gather here, in your order. Long-press a cover and choose Want to read.")
            } else {
                Section {
                    ForEach(Array(books.enumerated()), id: \.element.id) { index, book in
                        row(book, place: index + 1, count: books.count)
                    }
                    .onMove { library.moveWants(fromOffsets: $0, toOffset: $1); Haptics.tap(.rigid) }
                    .onDelete { offsets in
                        for i in offsets { library.toggleWant(books[i].id) }
                    }
                } footer: {
                    Text("Hold a book and drag it to change the order. Swipe left to take it off the list.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Want to read")
        .navigationBarTitleDisplayMode(.inline)
        .task { library.findAuthors() }
        .alert("Who wrote it?", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Author", text: $typed).textInputAutocapitalization(.words)
            Button("Save") { if let book = naming { library.setAuthor(typed, for: book.id) }; naming = nil }
            Button("Cancel", role: .cancel) { naming = nil }
        } message: {
            Text(naming?.title ?? "")
        }
    }

    private func detail(_ book: Book) -> String? {
        if library.isAudio(book.id) { return "audiobook" }
        if library.isEPUB(book.id) { return nil }
        return book.isFullyConverted ? "\(book.pageCount) pages" : "scanned, \(book.pageCount) pages"
    }

    private func row(_ book: Book, place: Int, count: Int) -> some View {
        let author = library.author(of: book.id)
        return HStack(spacing: 12) {
            Text("\(place)")
                .font(.system(.subheadline, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.accent)
                .frame(minWidth: 24)
            BookCover(title: book.title, pdfURL: library.pdfURL(for: book.id), width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.system(.body, design: .serif).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                HStack(spacing: 4) {
                    if let author {
                        Text(author)
                    } else {
                        Button("Add author") { typed = ""; naming = book }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .buttonStyle(.borderless)
                            .accessibilityHidden(true)   // the row's "Add author" action covers it
                    }
                    if let d = detail(book) { Text("· \(d)") }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .background(NavigationLink(value: LibraryRoute.book(book.id)) { EmptyView() }.opacity(0))
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Move to top", systemImage: "arrow.up.to.line") { library.moveWantToTop(book.id) }
            Button(author == nil ? "Add author" : "Change author", systemImage: "person") { typed = author ?? ""; naming = book }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(place) of \(count). \(book.title)\(author.map { ", \($0)" } ?? "")")
        .accessibilityAction(named: "Move up") { library.moveWantUp(book.id) }
        .accessibilityAction(named: "Move down") { library.moveWantDown(book.id) }
        .accessibilityAction(named: "Move to top") { library.moveWantToTop(book.id) }
        .accessibilityAction(named: author == nil ? "Add author" : "Change author") { typed = author ?? ""; naming = book }
    }
}
