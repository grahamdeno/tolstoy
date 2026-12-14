import SwiftUI
import PDFKit

/// Edit details (from 0.51.0): a book's title and author, with suggestions so there's rarely any typing, the
/// linked copy renamed too, and Undo. Safe: links, notes, places and shelves follow the book's id, not its title.
struct EditDetailsSheet: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var author = ""
    @State private var original = ""
    @State private var alsoPartner = true
    @State private var suggestions: [String] = []
    @State private var undo: [UUID: String]?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title, axis: .vertical)
                        .font(.system(.body, design: .serif))
                    TextField("Author", text: $author)
                } footer: {
                    Text("Was: \(original)")
                }
                if !suggestions.isEmpty {
                    Section("Suggestions") {
                        ForEach(suggestions, id: \.self) { s in
                            Button { title = s } label: {
                                HStack {
                                    Text(s).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                                    if title == s { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                                }
                                .frame(minHeight: 44)
                            }
                            .accessibilityAddTraits(title == s ? .isSelected : [])
                        }
                    }
                }
                if let partner = library.partner(of: bookID), let other = library.book(id: partner) {
                    Section {
                        Toggle(isOn: $alsoPartner) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(library.isAudio(partner) ? "Rename the audiobook too" : "Rename the ebook too")
                                Text(other.title).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                        }
                        .frame(minHeight: 44)
                    } footer: {
                        Text("Your place, notes, shelves and links stay as they are. Only the name changes.")
                    }
                }
                if let undo {
                    Section {
                        Button("Undo") {
                            library.undoRenames(undo)
                            title = original
                            self.undo = nil
                        }
                    }
                }
            }
            .navigationTitle("Edit details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let book = library.book(id: bookID), original.isEmpty else { return }
        original = book.title
        title = book.title
        author = library.author(of: bookID) ?? ""
        var list: [String] = []
        let cleaned = TitleTidy.suggestion(for: book.title)
        if cleaned != book.title, !cleaned.isEmpty { list.append(cleaned) }
        // The PDF's own title, when it has one.
        if !library.isEPUB(bookID), !library.isAudio(bookID),
           let pdf = PDFDocument(url: library.pdfURL(for: bookID)),
           let own = (pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespaces),
           own.count > 2, own != book.title, !list.contains(own) {
            list.append(own)
        }
        // The partner's title, so the two match.
        if let partner = library.partner(of: bookID), let other = library.book(id: partner)?.title,
           other != book.title, !list.contains(other) {
            list.append(other)
        }
        suggestions = list
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let changedTitle = name != original
        if changedTitle { undo = library.renameWithCopies(bookID, to: name, alsoPartner: alsoPartner) }
        let who = author.trimmingCharacters(in: .whitespacesAndNewlines)
        if who != (library.author(of: bookID) ?? "") {
            library.setAuthor(who, for: bookID)
            if alsoPartner, let partner = library.partner(of: bookID) { library.setAuthor(who, for: partner) }
        }
        Haptics.success()
        dismiss()
    }
}

/// Tidy titles (from 0.51.0): every title that looks like a file name, with a cleaner one ticked to use.
/// Apply renames them all at once (linked copies too); Undo puts them back.
struct TidyTitlesSheet: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var items: [(id: UUID, old: String, new: String)] = []
    @State private var chosen: Set<UUID> = []
    @State private var undo: [UUID: String]?

    var body: some View {
        NavigationStack {
            List {
                if let undo {
                    Section {
                        Label("Renamed \(Plural.count(undo.count, "title", "titles")).", systemImage: "checkmark.circle")
                        Button("Undo") { library.undoRenames(undo); self.undo = nil; load() }
                    }
                } else if items.isEmpty {
                    Text("Every title looks tidy.").foregroundStyle(Theme.secondary)
                } else {
                    Section {
                        ForEach(items, id: \.id) { item in
                            Button {
                                if chosen.contains(item.id) { chosen.remove(item.id) } else { chosen.insert(item.id) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: chosen.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(chosen.contains(item.id) ? Theme.accent : Theme.secondary)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.new).font(.system(.body, design: .serif)).foregroundStyle(Theme.ink)
                                        Text("Was: \(item.old)").font(.footnote).foregroundStyle(Theme.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(item.new), was \(item.old)")
                            .accessibilityAddTraits(chosen.contains(item.id) ? .isSelected : [])
                        }
                    } footer: {
                        Text("Only the names change. Your places, notes, shelves and links stay. Edit any one from its book's menu, under Edit details.")
                    }
                }
            }
            .navigationTitle("Tidy titles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if undo == nil {
                        Button(chosen.isEmpty ? "Apply" : "Apply \(chosen.count)") { apply() }.disabled(chosen.isEmpty)
                    }
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        items = library.titlesToTidy.map { ($0.book.id, $0.book.title, $0.suggestion) }
        chosen = Set(items.map(\.id))
    }

    private func apply() {
        var old: [UUID: String] = [:]
        for item in items where chosen.contains(item.id) {
            old.merge(library.renameWithCopies(item.id, to: item.new, alsoPartner: true)) { a, _ in a }
        }
        undo = old
        Haptics.success()
    }
}
