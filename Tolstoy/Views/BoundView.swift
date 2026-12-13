import SwiftUI
import UniformTypeIdentifiers

/// Bound: a finished book becomes a volume you keep. Its sittings make the body, its mood line runs across the face,
/// the ribbon hangs down its side, with the title, the time it took, and one line for the next time you read it.
struct BoundView: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @State private var note = BoundNote()
    @FocusState private var editing: Bool

    var body: some View {
        if let book = library.book(id: bookID) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                BoundFace(book: book, sittings: library.sittings(for: bookID), mood: library.mood(for: bookID)?.coverLine ?? [],
                          finished: library.finishedDate(bookID), hideDates: note.hideDates)
                TextField("A line for the next time you read this", text: $note.note, axis: .vertical)
                    .font(.system(.body, design: .serif).italic())
                    .lineLimit(1...4)
                    .focused($editing)
                    .padding(Spacing.m)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                    .onSubmit { library.saveBound(note, for: bookID) }
                Toggle("Hide dates when sharing", isOn: $note.hideDates)
                    .frame(minHeight: 44)
                ShareLink(item: BoundCard(render: { shareImage(book) }),
                          preview: SharePreview(book.title, image: Image(systemName: "book.closed"))) {
                    Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(.tolstoySecondary)
            }
            .onAppear { note = library.bound(for: bookID) }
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

    /// The share card, drawn on the phone. Shows times only when dates aren't hidden; never compares with others.
    @MainActor
    private func shareImage(_ book: Book) -> UIImage? {
        let renderer = ImageRenderer(content: BoundFace(book: book, sittings: library.sittings(for: bookID),
                                                        mood: library.mood(for: bookID)?.coverLine ?? [],
                                                        finished: library.finishedDate(bookID), hideDates: note.hideDates)
            .frame(width: 360, height: 520)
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
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 10) {
                Text(book.title)
                    .font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                if !mood.isEmpty {
                    MoodRibbon(scores: mood, played: 1, ink: .white).frame(height: 16)
                }
                StrataView(sittings: sittings, progress: 1)
                    .frame(maxHeight: .infinity)
                HStack {
                    Text(ListeningTime.label(total)).monospacedDigit()
                    Spacer()
                    if !hideDates, let finished {
                        Text("Finished \(finished.formatted(date: .abbreviated, time: .omitted))")
                    }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
            }
            .padding(18)
            WantRibbon(place: 1, length: 64, label: false)
                .padding(.trailing, 22)
                .offset(y: -2)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 300)
        .background(LinearGradient(colors: [Color(red: 0.1, green: 0.11, blue: 0.2), Color(red: 0.05, green: 0.05, blue: 0.1)],
                                   startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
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
