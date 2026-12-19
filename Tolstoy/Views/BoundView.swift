import SwiftUI
import UniformTypeIdentifiers

/// Bound: a finished book becomes a volume you keep. Its sittings make the body, its mood line runs across the face,
/// the ribbon hangs down its side, with the title, the time it took, and one line for the next time you read it.
struct BoundView: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.claudeAccess) private var claudeAccess
    @State private var note = BoundNote()
    @State private var suggestion: ReaderProfile?
    @State private var suggesting = false
    @State private var suggestError: String?
    @FocusState private var editing: Bool

    var body: some View {
        if let book = library.book(id: bookID) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                header(book)
                BoundFace(book: book, sittings: library.sittings(for: bookID), mood: library.mood(for: bookID)?.coverLine ?? [],
                          finished: library.finishedDate(bookID), hideDates: note.hideDates)
                stats
                TextField("A line for the next time you read this", text: $note.note, axis: .vertical)
                    .font(.system(.body, design: .serif).italic())
                    .lineLimit(1...4)
                    .focused($editing)
                    .padding(Spacing.m)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                    .onSubmit { library.saveBound(note, for: bookID) }
                Toggle("Hide dates when sharing", isOn: $note.hideDates)
                    .frame(minHeight: 44)
                ButtonRow(spacing: Spacing.s) {
                    ShareLink(item: BoundCard(render: { shareImage(book) }),
                              preview: SharePreview(book.title, image: Image(systemName: "book.closed"))) {
                        Text("Share the volume").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.tolstoySecondary)
                    if let next = nextBook, !library.isPaperOnly(next.id) {
                        Button {
                            playNext(next)
                        } label: {
                            Label("Play next: \(next.title)", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.tolstoyPrimary)
                        .accessibilityHint("Starts the next book in your reading order")
                    }
                }
                if let next = nextBook {
                    NavigationLink(value: LibraryRoute.book(next.id)) {
                        Text("Open \(next.title)").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.tolstoyQuiet)
                }
                whatsNext
            }
            .onAppear {
                note = library.bound(for: bookID)
                // Show picks written since this book was finished.
                if let saved = library.store.loadSuggestions(), let done = library.finishedDate(bookID), saved.written >= done {
                    suggestion = saved
                }
            }
            .task {
                // Asked for by itself on finishing, only when the reader turned that on, once, in the days after.
                guard settings.suggestOnFinish, suggestion == nil, let done = library.finishedDate(bookID),
                      Date().timeIntervalSince(done) < 3 * 86_400 else { return }
                await suggest()
            }
            .onDisappear { library.saveBound(note, for: bookID) }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editing = false }
                }
            }
            .onChange(of: note) { _, new in if !editing { library.saveBound(new, for: bookID) } }
            .onChange(of: editing) { _, now in if !now { library.saveBound(note, for: bookID) } }
        }
    }

    private var sittings: [Sitting] { library.sittings(for: bookID) }

    /// The first book in the reading order, other than this one.
    /// One tap to the next book: its narrator if it has one, else the reader's voice, from where it was left.
    private func playNext(_ next: Book) {
        Haptics.tap()
        if let start = library.narratorStart(forText: next.id) {
            player.playNarrator(bookID: start.audioID, atSeconds: start.seconds)
        } else {
            player.play(bookID: next.id)
        }
    }

    private var nextBook: Book? {
        library.visibleWantOrder.lazy.filter { $0 != bookID }.compactMap { library.book(id: $0) }.first
    }

    /// What's next: Claude's picks, weighted to the book just finished and the conversations about it.
    private var whatsNext: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let suggestion {
                Text("What's next")
                    .font(.headline).foregroundStyle(Theme.ink)
                Text(ReplyText.attributed(suggestion.text))
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Suggested by Claude").font(.footnote).foregroundStyle(Theme.secondary)
            } else {
                Button {
                    claudeAccess(.use(.suggestNext) { Task { await suggest() } })
                } label: {
                    HStack {
                        if suggesting { ProgressView().controlSize(.small) }
                        Text(suggesting ? "Thinking…" : "What's next?")
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.tolstoySecondary)
                .disabled(suggesting)
                .accessibilityHint("Claude suggests what to read next from this book, your conversations and your reading order. A few cents.")
            }
            if let suggestError {
                Text(suggestError).font(.footnote).foregroundStyle(Theme.warning)
            }
        }
        .padding(.top, Spacing.s)
    }

    private func suggest() async {
        guard !suggesting else { return }
        suggesting = true
        suggestError = nil
        defer { suggesting = false }
        do {
            suggestion = try await SuggestNext.run(library: library, settings: settings, justFinished: bookID)
        } catch is CancellationError {
        } catch {
            suggestError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func header(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let finished = library.finishedDate(bookID) {
                Text(Calendar.current.isDateInToday(finished) ? "FINISHED TODAY"
                     : "FINISHED \(finished.formatted(date: .abbreviated, time: .omitted).uppercased())")
                    .font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.accent)
            }
            Text(book.title).font(.system(.largeTitle, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink)
            if let begun = sittings.map(\.start).min() {
                Text("begun \(begun.formatted(.dateTime.day().month(.wide)))").font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var stats: some View {
        let total = sittings.reduce(0) { $0 + $1.duration }
        let marks = library.notes(for: bookID).filter { $0.kind == .moment }.count
        return HStack(alignment: .top) {
            stat("\(sittings.count)", sittings.count == 1 ? "reading session" : "reading sessions")
            stat(ListeningTime.short(total), "together")
            stat("\(marks)", marks == 1 ? "bookmark" : "bookmarks")
            if let part = SittingLog.mostlyPart(sittings) { stat(part, "mostly") }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.title2, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.7).lineLimit(1)
            Text(label).font(.footnote).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// The share card, drawn on the phone. Shows times only when dates aren't hidden; never compares with others.
    @MainActor
    private func shareImage(_ book: Book) -> UIImage? {
        let renderer = ImageRenderer(content: BoundFace(book: book, sittings: library.sittings(for: bookID),
                                                        mood: library.mood(for: bookID)?.coverLine ?? [],
                                                        finished: library.finishedDate(bookID), hideDates: note.hideDates)
            .frame(width: 400, height: 440)
            .background(Color(red: 0.06, green: 0.06, blue: 0.09))
            .environment(library))
        renderer.scale = 3
        return renderer.uiImage
    }
}

/// The bound volume itself.
struct BoundFace: View {
    let book: Book
    let sittings: [Sitting]
    let mood: [Double]
    let finished: Date?
    let hideDates: Bool

    var body: some View {
        let total = sittings.reduce(0) { $0 + $1.duration }
        // The sittings are the volume itself, edge to edge; the title is pressed on, the mood line runs across it,
        // and the ribbon hangs out below, as a real bound book's would.
        ZStack(alignment: .topTrailing) {
            ZStack(alignment: .topLeading) {
                StrataView(sittings: sittings, progress: 1, bare: true)
                    .allowsHitTesting(false)
                // Dark at the top and bottom, where the words sit, so white text reads over any time of day.
                LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0), .init(color: .black.opacity(0.5), location: 0.3),
                                       .init(color: .clear, location: 0.45), .init(color: .clear, location: 0.72),
                                       .init(color: .black.opacity(0.6), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                if !mood.isEmpty {
                    MoodWave(scores: mood, played: 1, points: 7, thumb: false)
                        .frame(height: 70)
                        .opacity(0.9)
                        .frame(maxHeight: .infinity, alignment: .center)
                        .offset(y: -40)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.title)
                        .font(.system(.title2, design: .serif).weight(.semibold))
                        .lineLimit(3)
                    if !sittings.isEmpty {
                        Text("bound from \(sittings.count) \(sittings.count == 1 ? "reading session" : "reading sessions")")
                            .font(.footnote.weight(.medium))
                    }
                    Spacer()
                    HStack {
                        Text(ListeningTime.label(total)).monospacedDigit()
                        Spacer()
                        if !hideDates, let finished {
                            Text("Finished \(finished.formatted(date: .abbreviated, time: .omitted))")
                        }
                    }
                    .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.white)
                .lift(opacity: 0.7, radius: 6, y: 1)
                .padding(.leading, 26).padding(.vertical, 20).padding(.trailing, 70)
            }
            .background(Color(red: 0.1, green: 0.11, blue: 0.2))
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4, bottomTrailingRadius: Radius.card,
                                              topTrailingRadius: Radius.card, style: .continuous))
            .lift(opacity: 0.45, radius: 18, y: 12)
            WantRibbon(place: 1, length: 380, label: false)
                .padding(.trailing, 40)
                .offset(y: -10)
                .accessibilityHidden(true)
        }
        .frame(height: 340, alignment: .top)
        .padding(.horizontal, 30)
        .padding(.bottom, 40)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(book.title), finished. \(ListeningTime.label(total)) in \(SittingLog.summary(sittings)).")
    }
}

/// The share card, rendered only when the reader actually shares (not on every redraw).
struct BoundCard: Transferable {
    let render: @MainActor () -> UIImage?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { card in
            await MainActor.run { card.render()?.pngData() } ?? Data()
        }
    }
}
