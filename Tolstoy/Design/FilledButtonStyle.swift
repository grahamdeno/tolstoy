import SwiftUI

/// A filled action. The label color is chosen to stay readable on the fill, in both appearances.
struct FilledButtonStyle: ButtonStyle {
    var fill: Color
    var label: Color

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(label)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                fill.opacity(configuration.isPressed ? 0.86 : 1),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .opacity(isEnabled ? 1 : 0.45)
    }
}
