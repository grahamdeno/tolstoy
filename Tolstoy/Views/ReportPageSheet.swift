import SwiftUI

/// Report this page: say what's wrong with a page's text, then convert just that page again (with its price) or
/// simply note it. The note stays on the iPhone, in the book's notes. Only Convert again sends the page image to
/// Anthropic, through the usual key and permission checks.
struct ReportPageSheet: View {
    let bookID: UUID
    let page: Int

    enum Problem: String, CaseIterable, Identifiable {
        case missing = "Words missing", wrong = "Wrong words", picture = "Picture missed", other = "Other"
        var id: String { rawValue }
    }

    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion
    @Environment(AppSettings.self) private var settings
    @Environment(\.claudeAccess) private var claudeAccess
    @Environment(\.dismiss) private var dismiss
    @State private var problem: Problem = .wrong

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Spacing.l) {
                Text("What's wrong with the text?")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                FlowRow(Problem.allCases) { p in
                    Button(p.rawValue) { problem = p }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(problem == p ? Theme.ground : Theme.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(problem == p ? Theme.ink : .clear, in: Capsule())
                        .overlay(Capsule().stroke(Theme.ink.opacity(0.35), lineWidth: 1.5))
                        .accessibilityAddTraits(problem == p ? [.isButton, .isSelected] : .isButton)
                }
                Spacer(minLength: 0)
                Button("Convert this page again · about \(ConvertCost.label(ConvertCost.estimate(pages: 1, model: settings.model)))") {
                    note()
                    // Close first; the key and permission checks (if needed) then open from the printed pages.
                    let access = claudeAccess, library = library, conversion = conversion, bookID = bookID, page = page
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        access(.use(.convertPage) {
                            library.convertPageAgain(bookID: bookID, page: page)
                            conversion.start(bookID: bookID)
                        })
                    }
                }
                .buttonStyle(.tolstoyPrimary)
                Button("Just note it") { note(); dismiss() }
                    .buttonStyle(.tolstoyQuiet)
                    .frame(maxWidth: .infinity)
                Text("The page keeps its current text until the new version is ready. Your note stays on your iPhone.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
            }
            .padding(Spacing.screen)
            .navigationTitle("Report page \(page + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func note() {
        library.addNote(ReadingNote(kind: .moment, position: ReadingPosition(page: page, chunk: 0),
                                    text: "Reported page \(page + 1): \(problem.rawValue.lowercased())"), to: bookID)
    }
}

/// Wraps items onto several lines.
struct FlowRow<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content
    init(_ items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { ForEach(items) { content($0) } }
            VStack(alignment: .leading, spacing: 8) { ForEach(items) { content($0) } }
        }
    }
}
