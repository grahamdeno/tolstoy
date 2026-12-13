import SwiftUI

/// The price check before converting: the book, how many pages, both models with their prices, and for a long
/// book the choice to try the first pages first. Replaces the old alert.
struct ConvertSheet: View {
    let ask: ConvertAsk
    let convert: (_ trialPages: Int?) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    /// How many pages "Convert the first pages" converts.
    static let trialPages = 20

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    if let id = ask.bookIDs.first, let book = library.book(id: id) {
                        VStack(spacing: Spacing.m) {
                            BookCover(title: book.title, pdfURL: library.pdfURL(for: id), width: 110)
                                .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                                .accessibilityHidden(true)
                            Text(ask.bookIDs.count > 1 ? "\(book.title) and \(Plural.count(ask.bookIDs.count - 1, "other book", "other books"))" : book.title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader)
                            Text(ask.again ? "\(Plural.count(ask.pages, "page", "pages")) to convert again" : "\(Plural.count(ask.pages, "page", "pages")) to convert")
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondary)
                        }
                    }

                    VStack(spacing: Spacing.s) {
                        ForEach(TranscriptionModel.allCases) { model in
                            modelRow(model, selected: settings.model == model) { settings.model = model }
                        }
                    }

                    VStack(spacing: Spacing.m) {
                        Button(ask.again ? "Convert again" : "Convert \(Plural.count(ask.pages, "page", "pages"))") {
                            convert(nil)
                            dismiss()
                        }
                        .buttonStyle(.tolstoyPrimary)
                        if showsTrial {
                            Button("Convert the first \(Self.trialPages) pages") {
                                convert(Self.trialPages)
                                dismiss()
                            }
                            .buttonStyle(.tolstoySecondary)
                        }
                    }

                    Text(footnote)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Spacing.screen)
            }
            .background(Theme.ground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private var showsTrial: Bool { ask.bookIDs.count == 1 && !ask.again && ask.pages > Self.trialPages }

    private var footnote: String {
        var text = "Paid to Anthropic from your account. Tolstoy adds nothing."
        if ask.again { text += " Each page keeps its text until its new version is ready, and your place is kept." }
        text += " You can listen as soon as the first page is ready. Pages already converted are kept if it stops."
        return text
    }

    private func modelRow(_ model: TranscriptionModel, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Spacing.m) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Theme.accent : Theme.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.label).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(model == .accurate ? "Best for old type, columns and footnotes." : "Fine for clean, modern pages.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: Spacing.s)
                Text(ConvertCost.label(ConvertCost.estimate(pages: ask.pages, model: model)))
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.ink)
            }
            .padding(Spacing.l)
            .frame(minHeight: 44)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(selected ? Theme.accent : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Real plurals for counts in the interface: "1 page", "3 pages". Never "item(s)".
enum Plural {
    static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n.formatted()) \(n == 1 ? one : many)"
    }
}
