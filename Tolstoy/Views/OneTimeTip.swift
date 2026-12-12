import SwiftUI

/// The one-time tips, each shown once and never again after it's dismissed or the screen is left.
enum Tip: String, CaseIterable {
    case playerVoice, readerHold, widget

    var text: String {
        switch self {
        case .playerVoice: return "For a more natural voice, tap Voice."
        case .readerHold: return "Touch and hold a paragraph to listen from there, highlight it or ask about it."
        case .widget: return "Add the Tolstoy widget to keep this book on your Lock Screen."
        }
    }

    var systemImage: String {
        switch self {
        case .playerVoice: return "waveform"
        case .readerHold: return "hand.tap"
        case .widget: return "lock.rectangle.on.rectangle"
        }
    }
}

/// One line and Got it. Counted as seen once it has been on screen, so it never comes back.
struct OneTimeTip: View {
    let tip: Tip
    @Environment(AppSettings.self) private var settings
    @State private var visible: Bool?

    var body: some View {
        Group {
            if visible ?? !settings.hasShownTip(tip.rawValue) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: tip.systemImage)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text(tip.text)
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Got it") {
                        withAnimation { visible = false }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Tip. \(tip.text)")
                .accessibilityAction(named: "Got it") { visible = false }
                .onAppear {
                    visible = true
                    settings.markTipShown(tip.rawValue)
                }
            }
        }
    }
}
