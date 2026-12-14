import SwiftUI

/// A spoiler-free refresher and the people met so far, written by Claude from only the pages already reached.
struct StorySoFarCard: View {
    let bookID: UUID
    /// The book page shows a few names; the sheet shows everyone with a line each.
    var showsAllPeople = false

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.claudeAccess) private var claudeAccess

    @State private var recap: StorySoFar?
    @State private var working = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var person: StorySoFar.Person?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("STORY SO FAR")
                    .font(.caption.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(Theme.accent)
                Spacer()
                if let recap {
                    Text("No spoilers past \(unit.lowercased()) \(recap.throughPage + 1)")
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                }
            }

            if let recap {
                Text(recap.recap)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !recap.people.isEmpty {
                    Text("People so far")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .padding(.top, 4)
                    if showsAllPeople {
                        ForEach(recap.people) { p in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                                if !p.note.isEmpty {
                                    Text(p.note).font(.subheadline).foregroundStyle(Theme.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } else {
                        FlowNames(people: Array(recap.people.prefix(6))) { person = $0 }
                    }
                }
            } else if !working {
                Text("Get a short, spoiler-free refresher of what's happened and who's who, up to where you are.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if working {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Claude is catching you up…").font(.subheadline).foregroundStyle(Theme.secondary)
                }
            } else if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !working, let label = buttonLabel {
                Button { claudeAccess(.use(.storySoFar) { refresh() }) } label: {
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                Text("Sends only the pages up to your place to Anthropic, never later ones.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear { recap = library.storySoFar(for: bookID) }
        .onDisappear { task?.cancel() }
        .alert(person?.name ?? "", isPresented: Binding(get: { person != nil }, set: { if !$0 { person = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(person?.note ?? "")
        }
    }

    private var unit: String { library.unitName(for: bookID) }

    private var herePosition: ReadingPosition {
        guard let book = library.book(id: bookID) else { return .start }
        return player.isActive(for: bookID) ? player.position : book.position
    }

    private var here: Int { herePosition.page }

    private var buttonLabel: String? {
        guard let book = library.book(id: bookID), book.convertedCount > 0 else { return nil }
        guard let recap else { return "Catch me up · \(ConvertCost.aFewCents)" }
        if here > recap.throughPage { return "Bring it up to \(unit.lowercased()) \(here + 1) · \(ConvertCost.aFewCents)" }
        return nil
    }

    private func refresh() {
        guard let book = library.book(id: bookID), settings.sendsToAnthropic, let key = Keychain.readAPIKey() else { return }
        working = true
        error = nil
        let through = herePosition
        let unitName = unit
        let client = ClaudeChat(apiKey: key, model: settings.model)
        task = Task { @MainActor in
            defer { working = false }
            do {
                let result = try await client.storySoFar(book: book, through: through, unit: unitName)
                library.saveStorySoFar(result, for: bookID)
                recap = result
                UIAccessibility.post(notification: .announcement, argument: "Story so far is ready")
            } catch is CancellationError {
            } catch let e as TranscribeError {
                error = e.localizedDescription
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Names as tappable chips that wrap onto new lines.
private struct FlowNames: View {
    let people: [StorySoFar.Person]
    let tap: (StorySoFar.Person) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { chips }
            VStack(alignment: .leading, spacing: 8) { chips }
        }
    }

    private var chips: some View {
        ForEach(people) { p in
            Button(p.name) { tap(p) }
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .overlay(Capsule().stroke(Theme.secondary.opacity(0.6), lineWidth: 1.5))
                .accessibilityHint(p.note)
        }
    }
}

struct StorySoFarSheet: View {
    let bookID: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                StorySoFarCard(bookID: bookID, showsAllPeople: true)
                    .padding(20)
            }
            .background(SheetGround())
            .navigationTitle("Story so far")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
