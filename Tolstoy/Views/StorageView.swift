import SwiftUI

/// Settings → Storage (0.56.0): what the audiobooks take, which can be downloaded again, and removing their sound
/// to save space. Only sound files are removed; place, chapters, notes and finish date stay.
struct StorageView: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(SpeechPlayer.self) private var player
    @Environment(FilePicker.self) private var filePicker

    private var storage: AudioStorage { AudioStorage.shared }

    struct Row: Identifiable, Equatable {
        let id: UUID
        let title: String
        let bytes: Int64
        let canDownloadAgain: Bool
        let removed: Bool
        let made: Bool
        /// A title match not yet confirmed: removing asks first, naming the LibriVox recording.
        let needsConfirm: Bool
        let sourceTitle: String?
        /// Kept in the reader's folder (0.57.0).
        let inFolder: Bool
        /// Only copy, and a folder is chosen: it can be moved there.
        let canMove: Bool
        let busy: Bool
    }

    @State private var rows: [Row] = []
    @State private var hasSuggestions = false
    @State private var freeingUp = false
    @State private var findNote: String?
    @State private var note: String?
    @State private var confirming: Row?
    @State private var folderNote: String?
    @State private var removingFromPhone: Row?

    @State private var addingFromFolder = false
    /// 0.62.0: search by title across both lists.
    @State private var query = ""

    private var shown: [Row] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return rows }
        return rows.filter { $0.title.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                LabeledContent("Audiobooks on this iPhone", value: Self.size(rows.filter { !$0.removed }.reduce(0) { $0 + $1.bytes }))
                if hasSuggestions {
                    Button {
                        freeingUp = true
                    } label: {
                        Label("Free up space", systemImage: "sparkles")
                            .frame(minHeight: 44)
                    }
                }
            } footer: {
                Text("Free recordings can be removed and downloaded again when you want them. Your place, chapters, notes and finish date stay.")
            }

            Section {
                Button {
                    Task {
                        let result = await storage.findSources()
                        if result.checked == 0 {
                            findNote = "No imported audiobooks left to look up."
                        } else if result.failed == result.checked {
                            findNote = "Couldn't reach LibriVox. Check your connection and try again."
                        } else {
                            findNote = "Found free copies for \(result.matched) of \(Plural.count(result.checked, "audiobook", "audiobooks"))."
                                + (result.failed > 0 ? " \(result.failed) couldn't be looked up; try again later." : "")
                        }
                        reload()
                    }
                } label: {
                    HStack {
                        Label("Find sources for imported audiobooks", systemImage: "magnifyingglass")
                        Spacer()
                        if storage.finding { ProgressView() }
                    }
                    .frame(minHeight: 44)
                }
                .disabled(storage.finding)
            } footer: {
                Text(findNote ?? "Looks up each imported audiobook's title on LibriVox. Only titles are sent. A link is kept only when exactly one recording has the same author, length and number of files, and you're asked before its first removal.")
            }

            Section {
                if storage.hasFolder {
                    LabeledContent("Folder", value: storage.folder.name ?? "Chosen")
                    Button {
                        Task {
                            folderNote = await storage.findInFolder()
                            reload()
                        }
                    } label: {
                        HStack {
                            Label("Find audiobooks already there", systemImage: "folder.badge.questionmark")
                            Spacer()
                            if storage.finding { ProgressView() }
                        }
                        .frame(minHeight: 44)
                    }
                    .disabled(storage.finding)
                    // 0.61.9: books in the folder that aren't in the library, added without downloading.
                    Button { addingFromFolder = true } label: {
                        Label("Add books from this folder", systemImage: "plus.rectangle.on.folder").frame(minHeight: 44)
                    }
                    Button("Choose another folder") { pickFolder() }
                        .frame(minHeight: 44)
                } else {
                    Button {
                        pickFolder()
                    } label: {
                        Label("Choose a folder", systemImage: "folder").frame(minHeight: 44)
                    }
                }
            } header: {
                Text("Your folder")
            } footer: {
                Text(folderNote ?? storage.message ?? "For audiobooks that aren't on a free site. Choose a folder in Files, such as one in Google Drive. Move to folder copies an audiobook there and checks every file; once it shows in the folder's own app, Remove from iPhone frees the space, and Copy to iPhone or Play brings it back. Folder names include book titles. Tolstoy reaches the folder only through Files.")
            }

            Section {
                Toggle(isOn: $settings.removeFinishedAudio) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remove finished audiobooks")
                        Text("A day after you finish one that can be downloaded again.")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
                .frame(minHeight: 44)
            }

            // 0.61.0: on the phone and not on the phone in separate sections, so where each copy is can't be mistaken.
            if !query.trimmingCharacters(in: .whitespaces).isEmpty, shown.isEmpty {
                Section { Text("No audiobooks match \"\(query)\".").foregroundStyle(Theme.secondary) }
            }
            Section {
                ForEach(shown.filter { !$0.removed }) { row in rowView(row) }
            } header: {
                Text("On this iPhone · \(Self.size(rows.filter { !$0.removed }.reduce(0) { $0 + $1.bytes }))")
            } footer: {
                Text(note ?? "Largest first. Audiobooks made with a Google voice and copies with no known source stay on the phone.")
            }

            let away = shown.filter(\.removed)
            if !away.isEmpty {
                Section {
                    ForEach(away) { row in rowView(row) }
                } header: {
                    Text("Not on this iPhone · \(away.count)")
                } footer: {
                    Text("Playing one also brings it back.")
                }
            }
        }
        .settingsPage("Storage")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search audiobooks")
        .sheet(isPresented: $addingFromFolder, onDismiss: reload) { AddFromFolderSheet() }
        .task { reload() }
        .onChange(of: storage.removed) { _, _ in reload() }
        .onChange(of: storage.busy) { _, _ in reload() }
        .confirmationDialog("Remove from this iPhone?", isPresented: Binding(get: { removingFromPhone != nil },
                                                                           set: { if !$0 { removingFromPhone = nil } }),
                            titleVisibility: .visible, presenting: removingFromPhone) { row in
            Button("Remove from iPhone", role: .destructive) {
                Task {
                    note = await storage.removeKeepingFolderCopy(row.id)
                    reload()
                }
            }
            Button("Keep it", role: .cancel) {}
        } message: { row in
            Text("First check that \(row.title) shows in \(storage.folder.name ?? "your folder") in its own app, such as Google Drive, and has finished uploading. Tolstoy checks the folder too, but can't see your cloud account.")
        }
        .sheet(isPresented: $freeingUp, onDismiss: reload) { FreeUpSpaceSheet() }
        .confirmationDialog("Is this the same recording?", isPresented: Binding(get: { confirming != nil },
                                                                              set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { row in
            Button("Yes, remove the download", role: .destructive) {
                storage.confirm(row.id)
                if storage.removeDownload(row.id) { note = "Removed \(row.title). Play downloads it again." }
                reload()
            }
            Button("Keep it", role: .cancel) {}
        } message: { row in
            Text("Your copy of \(row.title) matched LibriVox's \(row.sourceTitle ?? "recording"). Removing it means Play downloads that recording, not your file. If yours is a different reader or edition, keep it.")
        }
    }

    private func reload() {
        rows = library.books.filter { library.isAudio($0.id) }.map { book in
            Row(id: book.id, title: book.title, bytes: storage.bytes(book.id),
                canDownloadAgain: storage.canDownloadAgain(book.id), removed: storage.isRemoved(book.id),
                made: library.madeAudio.contains(book.id),
                needsConfirm: storage.canDownloadAgain(book.id) && !storage.isTrusted(book.id),
                sourceTitle: storage.sources[book.id]?.title,
                inFolder: storage.inFolder(book.id),
                canMove: storage.hasFolder && !storage.inFolder(book.id) && !storage.isRemoved(book.id),
                busy: storage.busy.contains(book.id))
        }
        .sorted { $0.bytes > $1.bytes }
        hasSuggestions = !storage.suggestions().isEmpty
    }

    private func rowView(_ row: Row) -> some View {
        StorageRow(row: row, playing: player.isActive(for: row.id), removeFromPhone: {
            removingFromPhone = row
        }, move: {
            Task {
                note = await storage.moveToFolder(row.id)
                reload()
            }
        }) {
            if row.needsConfirm { confirming = row; return }
            if storage.removeDownload(row.id) {
                note = "Removed \(row.title) from this iPhone. Play downloads it again."
                reload()
            }
        } download: {
            note = storage.downloadAgain(row.id, play: false)
        }
    }

    private func pickFolder() {
        filePicker.pickOne([.folder]) { result in
            if case .success(let url) = result {
                folderNote = storage.chooseFolder(url) ?? "Using \(url.lastPathComponent)."
                reload()
            }
        }
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct StorageRow: View {
    let row: StorageView.Row
    let playing: Bool
    var removeFromPhone: () -> Void
    var move: () -> Void
    var remove: () -> Void
    var download: () -> Void

    private var status: String {
        if row.removed { return row.inFolder ? "In your folder" : "On LibriVox" }
        if row.made { return "Made with a Google voice · \(StorageView.size(row.bytes))" }
        if row.busy { return "Copying…" }
        let kind = row.inFolder ? "Copy in your folder" : row.needsConfirm ? "Matched on LibriVox"
            : row.canDownloadAgain ? "Can download again" : "Only copy"
        // 0.64.1: say why a row has no button.
        return kind + " · \(StorageView.size(row.bytes))" + (playing ? " · playing now" : "")
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).foregroundStyle(Theme.ink).lineLimit(2)
                Text(status).font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer()
            if row.busy {
                ProgressView()
            } else if row.removed {
                Button(row.inFolder ? "Copy to iPhone" : "Download", action: download).buttonStyle(.bordered)
            } else if row.inFolder && !playing {
                Button("Remove", role: .destructive, action: removeFromPhone).buttonStyle(.bordered)
                    .accessibilityLabel("Remove from iPhone")
            } else if row.canDownloadAgain && !playing {
                Button("Remove", role: .destructive, action: remove).buttonStyle(.bordered)
                    .accessibilityLabel("Remove from iPhone")
            } else if row.canMove && !playing {
                Button("Move to folder", action: move).buttonStyle(.bordered)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if !row.busy, row.removed {
                Button(row.inFolder ? "Copy to iPhone" : "Download", action: download)
            } else if !row.busy, row.inFolder, !playing {
                Button("Remove from iPhone", action: removeFromPhone)
            } else if !row.busy, row.canDownloadAgain, !playing {
                Button("Remove from iPhone", action: remove)
            } else if !row.busy, row.canMove, !playing {
                Button("Move to folder", action: move)
            }
        }
    }
}

/// Suggestions to remove, all ticked, with an Undo for 10 seconds before anything is deleted.
struct FreeUpSpaceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Library.self) private var library

    @State private var suggestions: [StorageSuggestions.Suggestion] = []
    @State private var ticked: Set<UUID> = []
    @State private var pending: Set<UUID>?
    @State private var countdown: Task<Void, Never>?

    private var total: Int64 {
        suggestions.filter { ticked.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }

    var body: some View {
        NavigationStack {
            List {
                if let pending {
                    Section {
                        HStack {
                            Text("Removing \(Plural.count(pending.count, "audiobook", "audiobooks"))…")
                            Spacer()
                            Button("Undo") { undo() }.buttonStyle(.borderedProminent)
                        }
                        .frame(minHeight: 44)
                    } footer: {
                        Text("Nothing is deleted for 10 seconds.")
                    }
                } else if suggestions.isEmpty {
                    Text("Nothing to suggest. Every audiobook here is in use, or has no free copy to download again.")
                        .foregroundStyle(Theme.secondary)
                } else {
                    ForEach(StorageSuggestions.Reason.allReasons, id: \.self) { reason in
                        let group = suggestions.filter { $0.reason == reason }
                        if !group.isEmpty {
                            Section(reason.label) {
                                ForEach(group) { item in
                                    Toggle(isOn: Binding(get: { ticked.contains(item.id) },
                                                         set: { on in if on { ticked.insert(item.id) } else { ticked.remove(item.id) } })) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(library.book(id: item.id)?.title ?? "Audiobook").lineLimit(2)
                                            Text(StorageView.size(item.bytes)).font(.footnote).foregroundStyle(Theme.secondary)
                                        }
                                    }
                                    .frame(minHeight: 44)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Free up space")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { commitNow(); dismiss() }
                }
                ToolbarItem(placement: .bottomBar) {
                    if pending == nil, !ticked.isEmpty {
                        Button("Remove downloads · \(StorageView.size(total))", role: .destructive) { start() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .task {
            suggestions = AudioStorage.shared.suggestions()
            ticked = Set(suggestions.map(\.id))
        }
    }

    private func start() {
        let chosen = ticked
        pending = chosen
        countdown = Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            commit(chosen)
        }
    }

    private func undo() {
        countdown?.cancel()
        countdown = nil
        pending = nil
    }

    /// Closing during the countdown removes what was chosen, as the reader asked.
    private func commitNow() {
        guard let pending else { return }
        countdown?.cancel()
        commit(pending)
    }

    private func commit(_ ids: Set<UUID>) {
        var freed: Int64 = 0
        for id in ids {
            let bytes = suggestions.first { $0.id == id }?.bytes ?? 0
            if AudioStorage.shared.removeDownload(id) { freed += bytes }
        }
        pending = nil
        countdown = nil
        suggestions = AudioStorage.shared.suggestions()
        ticked = Set(suggestions.map(\.id))
        UIAccessibility.post(notification: .announcement, argument: "Freed \(StorageView.size(freed)).")
    }
}

extension StorageSuggestions.Reason {
    static let allReasons: [StorageSuggestions.Reason] = [.finished, .notStarted, .untouched]
}


/// Add books from your folder (0.61.9): audiobooks there that aren't in the library, ticked to add. They're added
/// without downloading and copied to the phone the first time they're played. Listing only; nothing is sent.
struct AddFromFolderSheet: View {
    /// Library's add: adds from another folder once, without changing the reader's folder (0.69.7). Nil in Storage.
    var pickOtherOnce: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var storage = AudioStorage.shared
    @State private var found: [AudioStorage.FolderCandidate]?
    @State private var problems: [(name: String, reason: String)] = []
    @State private var chosen: Set<String> = []
    @State private var note: String?

    var body: some View {
        NavigationStack {
            List {
                if let found {
                    if let note { Text(note).foregroundStyle(Theme.secondary) }
                    if !found.isEmpty {
                        Section {
                            ForEach(found) { item in
                                Button {
                                    if chosen.contains(item.id) { chosen.remove(item.id) } else { chosen.insert(item.id) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: chosen.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(chosen.contains(item.id) ? Theme.accent : Theme.secondary)
                                            .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title).foregroundStyle(Theme.ink).lineLimit(2)
                                            Text([item.size > 0 ? StorageView.size(item.size) : nil,
                                                  item.book.pieces.count > 1 ? "\(item.book.pieces.count) pieces" : nil]
                                                .compactMap { $0 }.joined(separator: " · "))
                                                .font(.footnote).foregroundStyle(Theme.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(chosen.contains(item.id) ? .isSelected : [])
                            }
                        } footer: {
                            Text("Added to your library without downloading. Each shows as In your folder, and the first time you play it, it's copied to this iPhone and checked. Length and chapters show after that first play. Your folder is only read.")
                        }
                    }
                    if !problems.isEmpty {
                        Section("Can't add yet") {
                            ForEach(problems.indices, id: \.self) { i in
                                let p = problems[i]
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).foregroundStyle(Theme.ink)
                                    Text(p.reason).font(.footnote).foregroundStyle(Theme.secondary)
                                }
                            }
                        }
                    }
                } else {
                    HStack(spacing: 10) { ProgressView(); Text("Looking in your folder…").foregroundStyle(Theme.secondary) }
                }
                if let pickOtherOnce {
                    Section {
                        Button("Pick another folder once", action: pickOtherOnce)
                            .frame(minHeight: 44)
                    } footer: {
                        Text("Adds the books in another folder without changing your folder. To change your folder, go to Settings › Storage.")
                    }
                }
            }
            .navigationTitle(storage.folder.name.map { "Add from \($0)" } ?? "Add from your folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") {
                        let picked = (found ?? []).filter { chosen.contains($0.id) }
                        storage.message = storage.addFromFolder(picked)
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .task {
                let result = await storage.folderCandidates()
                found = result.found
                problems = result.problems
                note = result.note
                chosen = Set(result.found.map(\.id))
            }
        }
    }
}
