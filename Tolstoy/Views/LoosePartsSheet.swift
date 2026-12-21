import SwiftUI

/// Numbered pieces that came in as books (0.73.0): each group can be heard, joined into one audiobook, or deleted
/// together with a ten-second Undo. Nothing in the reader's folder is ever touched.
struct LoosePartsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @State private var groups: [PartsGroup] = []
    @State private var confirming: PartsGroup?
    @State private var joining: String?
    @State private var note: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("These came in as separate books but are numbered pieces. Play one to hear what it is, then join a group into one audiobook or delete it. Your folder isn't touched either way.")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                    if let note { Text(note).font(.subheadline).foregroundStyle(Theme.ink) }
                }
                if groups.isEmpty {
                    Text("No loose parts left.").foregroundStyle(Theme.secondary)
                }
                ForEach(groups) { group in
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.title).font(.system(.headline, design: .serif)).foregroundStyle(Theme.ink)
                            Text(summary(group)).font(.subheadline).foregroundStyle(Theme.secondary)
                            Text(group.detail).font(.footnote).foregroundStyle(Theme.secondary)
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                        if let first = group.bookIDs.first {
                            Button {
                                player.isActive(for: first) && player.isPlaying ? player.pause() : player.play(bookID: first)
                            } label: {
                                Label(player.isActive(for: first) && player.isPlaying ? "Pause" : "Play the first part",
                                      systemImage: player.isActive(for: first) && player.isPlaying ? "pause.fill" : "play.fill")
                            }
                            .frame(minHeight: 44)
                        }
                        if group.canJoin {
                            Button {
                                Task { await join(group) }
                            } label: {
                                HStack {
                                    Label("Join into one audiobook", systemImage: "rectangle.stack")
                                    if joining == group.id { Spacer(); ProgressView() }
                                }
                            }
                            .disabled(joining != nil)
                            .frame(minHeight: 44)
                        }
                        Button(role: .destructive) { confirming = group } label: {
                            Label("Delete all \(group.bookIDs.count)", systemImage: "trash")
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            .navigationTitle("Loose parts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog(confirming.map { "Delete \($0.bookIDs.count) parts?" } ?? "",
                                isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                                titleVisibility: .visible, presenting: confirming) { group in
                Button("Delete \(group.bookIDs.count) parts", role: .destructive) { delete(group) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("They leave Tolstoy. The files in your folder stay where they are. You can undo for ten seconds.")
            }
            .task { reload() }
        }
    }

    private func summary(_ group: PartsGroup) -> String {
        let seconds = group.bookIDs.compactMap { library.audioInfo(for: $0)?.duration }.reduce(0, +)
        let parts = "\(group.bookIDs.count) parts"
        return seconds > 0 ? parts + " · " + ListeningTime.label(seconds) : parts
    }

    private func reload() {
        groups = LooseParts.groups(library: library, storage: AudioStorage.shared)
    }

    private func delete(_ group: PartsGroup) {
        if let id = player.bookID, group.bookIDs.contains(id) { player.stop() }
        withAnimation(.snappy) { library.deleteManyWithUndo(group.bookIDs) }
        note = "Deleted \(group.bookIDs.count) parts. Undo is at the bottom of the screen for ten seconds."
        reload()
    }

    /// The parts' sound files, in number order, become one new audiobook (copied, so the parts can then go).
    private func join(_ group: PartsGroup) async {
        joining = group.id
        defer { joining = nil }
        if let id = player.bookID, group.bookIDs.contains(id) { player.stop() }
        let urls = group.bookIDs.compactMap { library.audioFileURL(for: $0) }
        guard urls.count == group.bookIDs.count else { note = "Some parts aren't on this iPhone, so they can't be joined."; return }
        let result = await library.importAudioFiles(urls)
        guard result.failures.isEmpty, !result.books.isEmpty else {
            note = "These parts couldn't be joined. Nothing was deleted."
            return
        }
        library.deleteManyWithUndo(group.bookIDs)
        note = "Joined into “\(result.books[0].title)”, \(result.books.count == 1 ? "one audiobook" : "\(result.books.count) audiobooks")."
        reload()
    }
}

/// Select in the Library (0.73.0): tick any books, then delete them together with Undo.
struct SelectBooksSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @State private var chosen: Set<UUID> = []
    @State private var search = ""
    @State private var confirming = false

    private var shown: [Book] {
        let all = library.books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(q) || (library.author(of: $0.id) ?? "").localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !search.isEmpty, !shown.isEmpty {
                    Button(shown.allSatisfy { chosen.contains($0.id) } ? "Untick these \(shown.count)" : "Tick these \(shown.count)") {
                        let ids = Set(shown.map(\.id))
                        if ids.isSubset(of: chosen) { chosen.subtract(ids) } else { chosen.formUnion(ids) }
                    }
                    .frame(minHeight: 44)
                }
                ForEach(shown) { book in
                    Button {
                        if chosen.contains(book.id) { chosen.remove(book.id) } else { chosen.insert(book.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: chosen.contains(book.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(chosen.contains(book.id) ? Theme.accent : Theme.secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(book.title).foregroundStyle(Theme.ink).lineLimit(2)
                                if let author = library.author(of: book.id), !author.isEmpty {
                                    Text(author).font(.footnote).foregroundStyle(Theme.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen.contains(book.id) ? .isSelected : [])
                }
            }
            .searchable(text: $search, prompt: "Search titles or authors")
            .navigationTitle(chosen.isEmpty ? "Select books" : "\(chosen.count) selected")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Delete", role: .destructive) { confirming = true }.disabled(chosen.isEmpty)
                }
            }
            .confirmationDialog("Delete \(chosen.count) \(chosen.count == 1 ? "book" : "books")?", isPresented: $confirming,
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let id = player.bookID, chosen.contains(id) { player.stop() }
                    library.deleteManyWithUndo(Array(chosen))
                    chosen = []
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("They leave Tolstoy. Files in your folder stay where they are. You can undo for ten seconds.")
            }
        }
    }
}
