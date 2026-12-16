import SwiftUI
import UniformTypeIdentifiers

/// A book's highlights and saved moments, with a gentle "revisit three passages" from books you've finished.
struct NotesView: View {
    let bookID: UUID
    /// Pushed from the Notes tab (0.61.0): no own navigation stack and no Done button; the title is the book's.
    var pushed = false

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
    @State private var editing: ReadingNote?
    @State private var deleting: ReadingNote?
    @State private var deleteTitle = ""
    @State private var sharing: ShareText?

    var body: some View {
        if pushed { content } else { NavigationStack { content } }
    }

    @ViewBuilder private var content: some View {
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
                                ask: { chatOpen = ChatOpening(position: note.position, quote: note.text) },
                                edit: { editing = note },
                                delete: { askDelete(note) }, paperOnly: library.isPaperOnly(bookID),
                                share: { sharing = ShareText(text: NoteSharing.text(note, bookID: bookID, library: library)) })
                            .swipeActions {
                                // No destructive role: that removes the row before the reader confirms.
                                Button("Delete") { askDelete(note) }.tint(.red)
                                Button("Edit") { editing = note }.tint(Theme.accent)
                                Button("Share") { sharing = ShareText(text: NoteSharing.text(note, bookID: bookID, library: library)) }
                                    .tint(.gray)
                            }
                            .accessibilityAction(named: "Share") {
                                sharing = ShareText(text: NoteSharing.text(note, bookID: bookID, library: library))
                            }
                            .accessibilityAction(named: "Edit") { editing = note }
                            .accessibilityAction(named: "Delete") { askDelete(note) }
                    }
                }
            }
            .navigationTitle(pushed ? (library.book(id: bookID)?.title ?? "Notes") : "Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !pushed {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if !notes.isEmpty {
                        ShareLink(item: NoteSharing.all(notes, bookID: bookID, library: library)) {
                            Label("Share all", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .sheet(item: $sharing) { ActivitySheet(text: $0.text).presentationDetents([.medium, .large]) }
            .sheet(item: $chatOpen) { opening in
                ChatView(bookID: bookID, position: opening.position, quotedPassage: opening.quote).claudeAccessGate()
            }
            .sheet(isPresented: $revisiting) { RevisitView() }
            .sheet(item: $editing) { note in
                NoteEditor(note: note) { library.updateNote($0, in: bookID) }
            }
            .confirmationDialog(deleteTitle,
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { note in
                Button("Delete", role: .destructive) { library.removeNote(note.id, from: bookID) }
                Button("Keep", role: .cancel) {}
            } message: { note in
                Text(note.note == nil ? "The passage stays in the book." : "Your note goes with it. The passage stays in the book.")
            }
            .task { canRevisit = !library.revisitPicks(count: 1).isEmpty }
    }

    private var shown: [ReadingNote] {
        let all = library.linkedNotes(for: bookID).sorted { $0.createdAt > $1.createdAt }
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

    private func askDelete(_ note: ReadingNote) {
        deleteTitle = note.kind == .highlight ? "Delete this highlight?" : "Delete this saved moment?"
        deleting = note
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
    let edit: () -> Void
    let delete: () -> Void
    var paperOnly = false
    var share: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(note.from.map { "From \($0)" } ?? (note.kind == .highlight ? "Highlight" : "Saved moment")) · \(unit) \(note.position.page + 1)")
                Spacer()
                Text(note.createdAt, format: .dateTime.month(.abbreviated).day())
                Menu {
                    Button(note.note == nil ? "Add a note" : "Edit", systemImage: "pencil", action: edit)
                    Button("Share", systemImage: "square.and.arrow.up", action: share)
                    Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More for this note")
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

            if let words = note.note {
                Text(words)
                    .font(.callout)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Your note: \(words)")
            }

            HStack(spacing: 8) {
                // A book owned only on paper has nothing to play or quote to Claude.
                if !paperOnly {
                    Button("Play", action: play).buttonStyle(.bordered).controlSize(.large)
                    // 0.66.0: one word, one line ("Ask about it" wrapped); VoiceOver keeps the full name.
                    Button("Talk", action: ask).buttonStyle(.bordered).controlSize(.large)
                        .accessibilityLabel("Talk about it")
                }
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

/// Edits a note: the reader's own words for any note, and the passage itself for a saved moment
/// (a highlight's passage is how the page finds it, so it stays as it is).
struct NoteEditor: View {
    let note: ReadingNote
    /// Returns false when the notes file couldn't be written.
    let save: (ReadingNote) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var passage = ""
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Your note") {
                    TextField("What it made you think", text: $words, axis: .vertical)
                        .lineLimit(3...12)
                }
                if note.kind == .moment {
                    Section {
                        TextField("Passage", text: $passage, axis: .vertical)
                            .font(.system(.body, design: .serif))
                            .lineLimit(3...16)
                    } header: {
                        Text("Passage")
                    } footer: {
                        Text("Trim it to the lines you want to keep.")
                    }
                } else {
                    Section("Passage") {
                        Text(note.text)
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .interactiveDismissDisabled(words != (note.note ?? "") || passage != note.text)
            .alert("Couldn't save. Try again.", isPresented: $failed) { Button("OK", role: .cancel) {} }
            .navigationTitle(note.kind == .highlight ? "Highlight" : "Saved moment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var changed = note
                        changed.note = words
                        let trimmed = passage.trimmingCharacters(in: .whitespacesAndNewlines)
                        if note.kind == .moment, !trimmed.isEmpty { changed.text = trimmed }
                        if save(changed) { dismiss() } else { failed = true }
                    }
                    // A moment saved with no passage (an audiobook, say) can still take a note.
                    .disabled(note.kind == .moment && !note.text.isEmpty
                              && passage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                words = note.note ?? ""
                passage = note.text
            }
        }
    }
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
                    if picks.isEmpty {
                        Text("Highlight passages while you read, or save moments while you listen, and three come back here at a time.")
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
                .frame(maxWidth: .infinity, alignment: .leading)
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


/// Sending notes to another app (from 0.51.0): the passage, the reader's own words, and where it's from.
/// Goes only where the reader sends it with the share sheet.
@MainActor
enum NoteSharing {
    static func text(_ note: ReadingNote, bookID: UUID, library: Library) -> String {
        var lines = ["\u{201C}\(note.text.trimmingCharacters(in: .whitespacesAndNewlines))\u{201D}"]
        if let own = note.note?.trimmingCharacters(in: .whitespacesAndNewlines), !own.isEmpty { lines.append(own) }
        lines.append("— " + source(note, bookID: bookID, library: library))
        return lines.joined(separator: "\n\n")
    }

    static func all(_ notes: [ReadingNote], bookID: UUID, library: Library) -> String {
        let title = library.book(id: bookID)?.title ?? "Notes"
        let header = [title, library.author(of: bookID)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        return header + "\n\n" + notes.map { text($0, bookID: bookID, library: library) }.joined(separator: "\n\n———\n\n")
    }

    private static func source(_ note: ReadingNote, bookID: UUID, library: Library) -> String {
        var parts: [String] = [library.book(id: bookID)?.title ?? ""]
        if let author = library.author(of: bookID), !author.isEmpty { parts.append(author) }
        if let section = library.section(for: bookID, page: note.position.page)?.section.title { parts.append(section) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct ShareText: Identifiable { let id = UUID(); let text: String }

/// The system share sheet for a piece of text.
struct ActivitySheet: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
