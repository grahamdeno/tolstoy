import SwiftUI

struct BookView: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(ConversionQueue.self) private var conversion
    @Environment(SpeechPlayer.self) private var player

    @State private var showSettings = false
    @State private var renaming = false
    @State private var newTitle = ""

    var body: some View {
        if let book = library.book(id: bookID) {
            content(book)
        } else {
            ContentUnavailableView("Book not found", systemImage: "book.closed")
        }
    }

    private func content(_ book: Book) -> some View {
        ScrollViewReader { proxy in
            List {
                conversionSection(book)
                ForEach(book.pages, id: \.index) { page in
                    pageSection(book: book, page: page)
                }
            }
            .listStyle(.plain)
            .onAppear {
                proxy.scrollTo(anchorID(book.position), anchor: .top)
            }
            .onChange(of: player.position) { _, newValue in
                guard player.isActive(for: bookID), player.isPlaying else { return }
                withAnimation { proxy.scrollTo(anchorID(newValue), anchor: .center) }
            }
        }
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !book.fullText.isEmpty {
                        ShareLink(item: book.fullText, subject: Text(book.title)) {
                            Label("Share text", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button {
                        newTitle = book.title
                        renaming = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            PlayerBar(book: book)
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .alert("Rename book", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Save") { library.rename(bookID: bookID, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func conversionSection(_ book: Book) -> some View {
        if !book.isFullyConverted || conversion.lastError != nil {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(book.statusLine)
                        .font(.subheadline.weight(.semibold))
                    ProgressView(value: Double(book.convertedCount), total: Double(max(book.pageCount, 1)))
                        .accessibilityHidden(true)

                    if let error = conversion.lastError, !conversion.isRunning {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    if !settings.hasAPIKey {
                        Button("Add your Claude API key") { showSettings = true }
                            .buttonStyle(.borderedProminent)
                    } else if conversion.isConverting(bookID) {
                        Button("Pause converting") { conversion.stop() }
                            .buttonStyle(.bordered)
                        Text("Keep Tolstoy open while it converts. You can start reading or listening to finished pages now.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if conversion.isRunning {
                        Text("Another book is converting. It will finish first.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if !book.isFullyConverted {
                        Button(book.convertedCount == 0 ? "Convert pages" : "Continue converting") {
                            conversion.start(bookID: bookID)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private func pageSection(book: Book, page: PageText) -> some View {
        Section {
            if let text = page.text {
                let chunks = TextChunker.chunks(from: text)
                if chunks.isEmpty {
                    Text("Blank page")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .id(anchorID(ReadingPosition(page: page.index, chunk: 0)))
                } else {
                    ForEach(Array(chunks.enumerated()), id: \.offset) { offset, chunk in
                        let here = ReadingPosition(page: page.index, chunk: offset)
                        ParagraphRow(text: chunk, isCurrent: isCurrent(here)) {
                            player.play(bookID: bookID, from: here)
                        }
                        .id(anchorID(here))
                    }
                }
            } else {
                Text(page.failedAttempts >= ConversionQueue.maxFailuresPerPage
                     ? "This page couldn't be converted."
                     : "Not converted yet")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .id(anchorID(ReadingPosition(page: page.index, chunk: 0)))
            }
        } header: {
            Text("Page \(page.index + 1)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .listRowSeparator(.hidden)
    }

    private func isCurrent(_ position: ReadingPosition) -> Bool {
        player.isActive(for: bookID) && player.position == position
    }

    private func anchorID(_ position: ReadingPosition) -> String {
        "\(position.page)-\(position.chunk)"
    }
}

private struct ParagraphRow: View {
    let text: String
    let isCurrent: Bool
    let listen: () -> Void

    var body: some View {
        Text(text)
            .font(.body)
            .lineSpacing(4)
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isCurrent ? Theme.accent.opacity(0.15) : .clear)
            )
            .overlay(alignment: .leading) {
                if isCurrent {
                    Rectangle()
                        .fill(Theme.accent)
                        .frame(width: 3)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: listen)
            .contextMenu {
                Button(action: listen) {
                    Label("Listen from here", systemImage: "play.fill")
                }
            }
            .accessibilityAction(named: "Listen from here", listen)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
