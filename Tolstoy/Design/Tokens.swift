import SwiftUI

/// The design system's fixed sizes. Use these instead of one-off numbers (see docs/design-system.md).
enum Radius {
    /// Buttons that aren't capsules, small fields.
    static let control: CGFloat = 12
    /// Cards and rows on a surface.
    static let card: CGFloat = 16
    /// Large cards and sheets.
    static let large: CGFloat = 24
    /// A cover's corner: 4 percent of its width, so small and large covers look alike.
    static func cover(width: CGFloat) -> CGFloat { max(2, width * 0.04) }
}

enum Spacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    /// Every screen's side margin.
    static let screen: CGFloat = 20
}

/// The one primary action on a screen: an ink capsule. Play, Convert, Save and Allow all use it.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Theme.ground)
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.ink.opacity(configuration.isPressed ? 0.82 : 1), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// A second choice beside the primary one: an outlined capsule.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 50)
            .overlay(Capsule().stroke(Theme.ink.opacity(configuration.isPressed ? 0.3 : 0.5), lineWidth: 1.5))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// A light action: accent text, no shape.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Capsule buttons side by side when every label fits on one line; stacked, full width, when one doesn't
/// (a long title, larger text). A label is never cut short. From 0.48.0.
struct ButtonRow<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) { content }
            VStack(spacing: spacing) { content }
        }
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var tolstoyPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var tolstoySecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var tolstoyQuiet: QuietButtonStyle { QuietButtonStyle() }
}

extension EnvironmentValues {
    /// The namespace covers zoom from into their book page.
    @Entry var coverZoom: Namespace.ID? = nil
}

extension View {
    /// Marks a cover as where its book page zooms from.
    @ViewBuilder
    func coverZoomSource(_ id: UUID, in namespace: Namespace.ID?) -> some View {
        if let namespace { matchedTransitionSource(id: id, in: namespace) } else { self }
    }
}

/// Floating chrome (the mini player, tips): a material bar that follows Reduce Transparency.
struct ChromeBackground: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var radius: CGFloat = Radius.card

    func body(content: Content) -> some View {
        content.background {
            if Look.shared.paper {
                // Matte: a printed panel with a hairline, no glass.
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
            } else if reduceTransparency {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.surface)
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.regularMaterial)
            }
        }
    }
}

extension View {
    func chrome(radius: CGFloat = Radius.card) -> some View { modifier(ChromeBackground(radius: radius)) }
}

/// Haptics fired from the tap itself, never from shared player state, so one tap gives one tap.
enum Haptics {
    @MainActor static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
    @MainActor static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// iOS 26 softens a scroll view's top edge under the status bar. Over a book's faded cover (Home, the book page) that
/// showed as a grey strip, so those screens turn it off; the cover runs up under the clock (0.69.1).
private struct NoTopScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

extension View {
    func noTopScrollEdge() -> some View { modifier(NoTopScrollEdge()) }
}
