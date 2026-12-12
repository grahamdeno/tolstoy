import SwiftUI
import UniformTypeIdentifiers

/// A book's highlights and saved moments, with a gentle "revisit three passages" from books you've finished.
struct NotesView: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", highlights = "Highlights", saved = "Saved"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var chatOpen: ChatOpening?
    @State private var revisiting = false
    @State private var canRevisit = false

    var body: some View {
        NavigationStack {
            let notes = shown
            List {
                if canRevisit {
                    Section {
                        Button { revisiting = true } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Revisit three passages").font(.headline).foregroundStyle(Theme.ink)
                                    Text("From books you've finished. Whenever you like.")
                                        .font(.subheadline).foregroundStyle(Theme.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
                Section {
                    Picker("Show", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if notes.isEmpty {
                    Section {
                        Text(emptyText)
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    ForEach(notes) { note in
                        NoteRow(bookID: bookID, note: note, unit: library.unitName(for: bookID),
                                play: { play(note) },
                                ask: { chatOpen = ChatOpening(position: note.position, quote: note.text) })
                            .swipeActions {
                                Button("Delete", role: .destructive) { library.removeNote(note.id, from: bookID) }
                            }
                            .accessibilityAction(named: "Delete") { library.removeNote(note.id, from: bookID) }
                    }
                }
            }
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $chatOpen) { opening in
                ChatView(bookID: bookID, position: opening.position, quotedPassage: opening.quote).claudeAccessGate()
            }
            .sheet(isPresented: $revisiting) { RevisitView() }
            .task { canRevisit = !library.revisitPicks(count: 1).isEmpty }
        }
    }

    private var shown: [ReadingNote] {
        let all = library.notes(for: bookID).sorted { $0.createdAt > $1.createdAt }
        switch filter {
        case .all: return all
        case .highlights: return all.filter { $0.kind == .highlight }
        case .saved: return all.filter { $0.kind == .moment }
        }
    }

    private var emptyText: String {
        switch filter {
        case .saved: return "Tap Save in the player to keep the moment you're listening to."
        default: return "Long-press a paragraph while reading and choose Highlight. Tap Save in the player to keep a moment."
        }
    }

    private func play(_ note: ReadingNote) {
        player.play(bookID: bookID, from: library.currentPosition(of: note, in: bookID))
        dismiss()
    }
}

private struct NoteRow: View {
    let bookID: UUID
    let note: ReadingNote
    let unit: String
    let play: () -> Void
    let ask: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(note.kind == .highlight ? "Highlight" : "Saved while listening") · \(unit) \(note.position.page + 1)")
                Spacer()
                Text(note.createdAt, format: .dateTime.month(.abbreviated).day())
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.secondary)

            Text(note.text)
                .font(.system(.body, design: .serif))
                .foregroundStyle(Theme.ink)
                .lineLimit(6)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Theme.accent).frame(width: 3).accessibilityHidden(true)
                }

            HStack(spacing: 8) {
                Button("Play", action: play).buttonStyle(.bordered).controlSize(.large)
                Button("Ask about it", action: ask).buttonStyle(.bordered).controlSize(.large)
                ShareLink(item: QuoteCardImage(text: note.text, bookTitle: titleHint),
                          preview: SharePreview("Quote card", image: Image(systemName: "quote.opening"))) {
                    Text("Quote card")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.vertical, 6)
    }

    @Environment(Library.self) private var library
    private var titleHint: String { library.book(id: bookID)?.title ?? "" }
}

/// Three highlights from finished books, one after another. No counts, no reminders.
struct RevisitView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var picks: [Library.RevisitPick] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(picks) { pick in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(library.book(id: pick.bookID)?.title ?? "")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.secondary)
                            Text(pick.note.text)
                                .font(.system(.title3, design: .serif))
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .padding(20)
            }
            .background(SheetGround())
            .navigationTitle("Revisit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Three more") { picks = library.revisitPicks() }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { picks = library.revisitPicks() }
        }
    }
}

/// A passage drawn as a card for sharing.
struct QuoteCardImage: Transferable {
    let text: String
    let bookTitle: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { card in
            await MainActor.run { QuoteCardRenderer.png(text: card.text, title: card.bookTitle) } ?? Data()
        }
    }
}

@MainActor
enum QuoteCardRenderer {
    static func png(text: String, title: String) -> Data? {
        let renderer = ImageRenderer(content: QuoteCard(text: text, title: title))
        renderer.scale = 3
        return renderer.uiImage?.pngData()
    }
}

struct QuoteCard: View {
    let text: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "quote.opening")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Color(red: 0.96, green: 0.65, blue: 0.29))
            Text(String(text.prefix(600)))
                .font(.system(size: 22, design: .serif))
                .foregroundStyle(Color(red: 0.96, green: 0.94, blue: 0.90))
                .fixedSize(horizontal: false, vertical: true)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(red: 0.66, green: 0.70, blue: 0.81))
        }
        .padding(36)
        .frame(width: 400, alignment: .leading)
        .background(Color(red: 0.04, green: 0.08, blue: 0.19))
    }
}
