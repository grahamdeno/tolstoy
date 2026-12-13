import SwiftUI

/// The one section header: a small icon, a serif title, an optional count and See all.
struct SectionHeader: View {
    let title: String
    var systemImage: String? = nil
    var count: Int? = nil
    var seeAll = false

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
            Text(title)
                .font(.system(.title3, design: .serif).weight(.semibold))
                .foregroundStyle(Theme.ink)
            if let count {
                Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondary)
            }
            Spacer()
            if seeAll {
                Text("See all").font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The one card: a surface with the card radius.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// The one empty state: a quiet sentence, and an optional second line.
struct EmptyLine: View {
    let text: String
    var detail: String? = nil
    var body: some View {
        VStack(spacing: 4) {
            Text(text).font(.subheadline).foregroundStyle(Theme.secondary)
            if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.secondary) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(Spacing.l)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}
