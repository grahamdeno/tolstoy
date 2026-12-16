import SwiftUI

/// Want to read as one list in the reader's order: number, small cover, title, author. Hold a row and drag it to a
/// new place; swipe to take a book off; tap to open it. VoiceOver moves rows with actions instead of dragging.
struct WantListView: View {
    @Environment(Library.self) private var library
    @State private var naming: Book?
    @State private var typed = ""
    /// 0.66.0: search, and the books you've started in their own section above your order.
    @State private var query = ""
    @State private var logging: Book?

    private var books: [Book] { library.visibleWantOrder.compactMap { library.book(id: $0) } }

    private func matches(_ book: Book) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return true }
        let hay = book.title + " " + (library.author(of: book.id) ?? "")
        return hay.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    var body: some View {
        let all = self.books
        let started = all.filter { library.isReadingNow($0.id) }
            .sorted { (library.lastOpened[$0.id] ?? .distantPast) > (library.lastOpened[$1.id] ?? .distantPast) }
        let startedIDs = Set(started.map(\.id))
        let upNext = all.filter { !startedIDs.contains($0.id) }
        let shownStarted = started.filter(matches)
        let shownNext = upNext.filter(matches)
        let mover: ((IndexSet, Int) -> Void)? = query.isEmpty ? { from, to in move(from, to, in: upNext) } : nil
        List {
            if all.isEmpty {
                EmptyLine(text: "Every book you haven't finished appears here, in the order you choose.")
            } else {
                // 0.67.0: What to read next, from the Discover tab, sits above the order it informs.
                if query.isEmpty {
                    Section("What to read next") { SuggestNextCard() }
                }
                if !shownStarted.isEmpty {
                    Section("Reading now · \(shownStarted.count)") {
                        ForEach(shownStarted) { book in startedRow(book) }
                    }
                }
                Section {
                    ForEach(Array(shownNext.enumerated()), id: \.element.id) { index, book in
                        row(book, place: index + 1, count: shownNext.count)
                    }
                    .onMove(perform: mover)
                } header: {
                    Text("Up next · \(shownNext.count)")
                } footer: {
                    Text("Start puts a book on Reading now and keeps its place here, in case you set it aside. Hold a book and drag it to a new place. Finished books leave the list.")
                }
                if !query.isEmpty, shownStarted.isEmpty, shownNext.isEmpty {
                    Text("No books match \"\(query)\".").foregroundStyle(Theme.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Reading order")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search titles or authors")
        .task { library.findAuthors() }
        .sheet(item: $logging) { book in LogPlaceSheet(bookID: book.id) }
        .alert("Who wrote it?", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Author", text: $typed).textInputAutocapitalization(.words)
            Button("Save") { if let book = naming { library.setAuthor(typed, for: book.id) }; naming = nil }
            Button("Cancel", role: .cancel) { naming = nil }
        } message: {
            Text(naming?.title ?? "")
        }
    }

    /// Moves within Up next, mapped onto the whole order (Reading now books keep their places in it).
    private func move(_ from: IndexSet, _ to: Int, in list: [Book]) {
        let all = library.visibleWantOrder
        let globalFrom = IndexSet(from.compactMap { list[safe: $0].flatMap { b in all.firstIndex(of: b.id) } })
        let globalTo: Int
        if let target = list[safe: to], let at = all.firstIndex(of: target.id) {
            globalTo = at
        } else if let last = list.last, let at = all.firstIndex(of: last.id) {
            globalTo = at + 1
        } else {
            globalTo = all.count
        }
        library.moveWants(fromOffsets: globalFrom, toOffset: globalTo)
        Haptics.tap(.rigid)
    }

    private func startedRow(_ book: Book) -> some View {
        let summary = library.titleSummary(for: book.id, speed: 1, withTime: false)
        let place = summary.lines.filter { $0.fraction > 0 }.map { "\($0.copy.name) \($0.place)" }.joined(separator: " · ")
        return HStack(spacing: 12) {
            BookCover(title: book.title, pdfURL: library.titleCoverURL(for: book.id), width: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title).font(.system(.body, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                if let author = library.author(of: book.id) {
                    Text(author).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Text(place.isEmpty ? "Started" : place).font(.footnote).foregroundStyle(Theme.accent).lineLimit(2)
                ProgressView(value: summary.fraction).tint(Theme.accent).accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Button("Log place") { logging = book }
                .buttonStyle(.bordered)
                .font(.subheadline.weight(.semibold))
        }
        .background(NavigationLink(value: LibraryRoute.book(book.id)) { EmptyView() }.opacity(0))
        .frame(minHeight: 64)
        .swipeActions(edge: .trailing) {
            Button("Not now") { library.setNotNow(book.id) }.tint(.gray)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(book.title). \(place.isEmpty ? "Started" : place)")
        .accessibilityAction(named: "Log place") { logging = book }
        .accessibilityAction(named: "Not now") { library.setNotNow(book.id) }
    }

    private func detail(_ book: Book) -> String? {
        if library.isAudio(book.id) { return "audiobook" }
        if library.isEPUB(book.id) { return nil }
        // 0.61.8: a book only on paper has no pages here; show its format and the printed pages instead of "0 pages".
        if library.isPaperOnly(book.id) {
            guard let paper = library.printCopy(book.id) else { return "in print" }
            let pages = paper.pages.map { total in
                paper.page.map { "page \($0) of \(total.formatted())" } ?? "\(total.formatted()) pages"
            }
            return [paper.format.title, pages].compactMap { $0 }.joined(separator: " · ")
        }
        guard book.pageCount > 0 else { return nil }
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
            Button("Start") { library.markOpened(book.id); Haptics.tap() }
                .buttonStyle(.borderedProminent)
                .font(.subheadline.weight(.semibold))
                .accessibilityHidden(true)   // the row's Start action covers it
        }
        .background(NavigationLink(value: LibraryRoute.book(book.id)) { EmptyView() }.opacity(0))
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .swipeActions(edge: .leading) {
            Button("Start") { library.markOpened(book.id); Haptics.tap() }.tint(Theme.accent)
        }
        .swipeActions(edge: .trailing) {
            Button("Read last") { library.moveWantToBottom(book.id) }.tint(.gray)
        }
        .contextMenu {
            Button("Read next", systemImage: "arrow.up.to.line") { library.moveWantToTop(book.id) }
            Button(author == nil ? "Add author" : "Change author", systemImage: "person") { typed = author ?? ""; naming = book }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(place) of \(count). \(book.title)\(author.map { ", \($0)" } ?? "")")
        .accessibilityAction(named: "Start") { library.markOpened(book.id) }
        .accessibilityAction(named: "Move up") { library.moveWantUp(book.id) }
        .accessibilityAction(named: "Move down") { library.moveWantDown(book.id) }
        .accessibilityAction(named: "Move to top") { library.moveWantToTop(book.id) }
        .accessibilityAction(named: author == nil ? "Add author" : "Change author") { typed = author ?? ""; naming = book }
    }
}
