import SwiftUI

/// Switch (0.69.0): asked once when another recording of an audiobook arrives. Switch moves the place, notes, links,
/// shelves and order to the new one and deletes the old one with the ten-second Undo (its folder copy then goes to
/// Recently Deleted). Keep both leaves two copies. Remove the new one deletes the new copy with Undo.
struct SwitchRecordingSheet: View {
    let oldID: UUID
    let newID: UUID
    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var oldNarrator: String?
    @State private var newNarrator: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(question)
                        .font(.system(.title3, design: .serif).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 0) {
                        compareRow("Now", oldID, oldNarrator)
                        Divider()
                        compareRow("New", newID, newNarrator)
                    }
                    .padding(.horizontal, 14)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                    Text(promise)
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Switch") {
                        Haptics.tap()
                        if player.isActive(for: oldID) { player.stop() }
                        library.switchRecording(from: oldID, to: newID)
                        dismiss()
                    }
                    .buttonStyle(.tolstoyPrimary)
                    Button("Keep both") { dismiss() }
                        .buttonStyle(.tolstoySecondary)
                    Button("Remove the new one") {
                        if player.isActive(for: newID) { player.stop() }
                        library.deleteWithUndo(bookID: newID)
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(16)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Another recording")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                for (id, set) in [(oldID, true), (newID, false)] {
                    guard let url = library.audioFileURL(for: id) else { continue }
                    let name = await NarratorFinder.narrator(of: url, author: library.author(of: id))
                    if set { oldNarrator = name } else { newNarrator = name }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var question: String {
        let title = library.book(id: oldID)?.title ?? "this book"
        if let n = newNarrator { return "Switch \(title) to \(n)'s recording?" }
        return "Switch \(title) to the new recording?"
    }

    private var promise: String {
        var text = "Keeps your place, notes and clips, and your links with the ebook and paper copy. The old recording is removed from this iPhone"
        if AudioStorage.shared.inFolder(oldID) {
            text += ", and its copy in \(AudioStorage.shared.folder.name ?? "your folder") goes to Recently Deleted (30 days to get it back)"
        }
        return text + ". Undo shows for ten seconds."
    }

    private func compareRow(_ label: String, _ id: UUID, _ narrator: String?) -> some View {
        let seconds = library.audioInfo(for: id)?.duration ?? 0
        return VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Theme.secondary)
            Text([narrator ?? "Narrator not listed", seconds > 0 ? ListeningTime.short(seconds) : nil].compactMap { $0 }
                .joined(separator: " · "))
                .font(.body.weight(label == "New" ? .semibold : .regular))
                .foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
