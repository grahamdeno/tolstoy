import SwiftUI

/// A note from a conversation with the author or Jung (0.68.0): the reply (or the words the reader keeps of it) as
/// the quote, the reader's own words, saved to this book's notes at the place the conversation is about.
/// Stored like any saved moment, with `from` naming who said it. Nothing is sent.
struct ChatNoteSheet: View {
    struct Draft: Identifiable {
        let id = UUID()
        var quote: String
        var from: String?
        var position: ReadingPosition
    }

    let bookID: UUID
    @State var draft: Draft
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var failed = false
    @FocusState private var focus: Field?
    private enum Field { case quote, words }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(placeLine).font(.footnote).foregroundStyle(Theme.secondary)
                }
                if draft.from != nil || !draft.quote.isEmpty {
                    Section {
                        TextField("The words to keep", text: $draft.quote, axis: .vertical)
                            .lineLimit(2...10)
                            .focused($focus, equals: .quote)
                    } header: {
                        Text(draft.from.map { "From \($0)" } ?? "Quote")
                    } footer: {
                        Text("Trim it to just the words you want.")
                    }
                }
                Section("Your words") {
                    TextField("What you make of it", text: $words, axis: .vertical)
                        .lineLimit(3...12)
                        .focused($focus, equals: .words)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("New note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
            .alert("Couldn't save the note", isPresented: $failed) { Button("OK", role: .cancel) {} }
            .onAppear { focus = .words }
        }
    }

    private var canSave: Bool {
        !draft.quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var placeLine: String {
        var parts = [library.book(id: bookID)?.title ?? ""]
        if let section = library.section(for: bookID, page: draft.position.page)?.section.title, !section.isEmpty {
            parts.append(section)
        } else {
            parts.append("Page \(draft.position.page + 1)")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func save() {
        let quote = draft.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        let mine = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = ReadingNote(kind: .moment, position: draft.position, text: quote,
                               note: mine.isEmpty ? nil : mine, from: draft.from)
        if library.addNote(note, to: bookID) {
            Haptics.tap()
            dismiss()
        } else {
            failed = true
        }
    }
}
