import SwiftUI

/// Strata: a book's sittings as layers, oldest at the bottom, thick for long sittings, coloured by time of day.
/// The unread part sits on top, hatched. Drag across the block to name a sitting; let go to go back there.
struct StrataView: View {
    let sittings: [Sitting]
    /// How far through the book, 0 to 1: the layers fill this much of the block.
    let progress: Double
    /// Saved moments, drawn as small ribbon ends on the layer they were saved in.
    var moments: [Date] = []
    var onPick: ((Sitting) -> Void)? = nil

    @State private var picked: Sitting?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shown: [Sitting] { sittings.filter { $0.duration >= 60 } }

    var body: some View {
        GeometryReader { geo in
            let frames = layerFrames(in: geo.size)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let filled = size.height * min(max(progress, 0.02), 1)
                    // The unread part: a faint hatch.
                    let unread = CGRect(x: 0, y: 0, width: size.width, height: size.height - filled)
                    context.fill(Path(unread), with: .color(Theme.secondary.opacity(0.08)))
                    var hatch = Path()
                    var x: CGFloat = -size.height
                    while x < size.width {
                        hatch.move(to: CGPoint(x: x, y: unread.maxY))
                        hatch.addLine(to: CGPoint(x: x + unread.height, y: 0))
                        x += 10
                    }
                    context.stroke(hatch, with: .color(Theme.secondary.opacity(0.18)), lineWidth: 1)
                    for (sitting, rect) in frames {
                        context.fill(Path(rect), with: .color(TimeOfDay(sitting.start).rgb.color))
                        context.fill(Path(CGRect(x: 0, y: rect.minY, width: size.width, height: 0.5)),
                                     with: .color(.black.opacity(0.18)))
                        for moment in moments where moment >= sitting.start && moment <= sitting.end {
                            let end = CGRect(x: size.width - 14, y: rect.minY, width: 8, height: max(rect.height, 10))
                            context.fill(Path(end), with: .color(Theme.accent))
                        }
                    }
                }
                if let picked, let rect = frames.first(where: { $0.0.id == picked.id })?.1 {
                    Rectangle().fill(Theme.ink).frame(height: 2).offset(y: rect.midY - 1)
                    Text(SittingLog.label(picked))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.ground)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Theme.ink, in: Capsule())
                        .offset(x: 8, y: max(0, rect.midY - 30))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let hit = frames.first { $0.1.minY <= drag.location.y && drag.location.y <= $0.1.maxY }?.0
                    if hit?.id != picked?.id, hit != nil { UISelectionFeedbackGenerator().selectionChanged() }
                    picked = hit
                }
                .onEnded { _ in
                    if let picked { onPick?(picked) }
                    withAnimation(reduceMotion ? nil : .easeOut) { picked = nil }
                })
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Your sittings with this book")
        .accessibilityValue(SittingLog.summary(sittings))
        .accessibilityActions {
            ForEach(shown.suffix(10).reversed()) { s in
                Button("Go back to \(SittingLog.label(s))") { onPick?(s) }
            }
        }
    }

    /// Each sitting's band, bottom up, sized by how long it was (at least 2 points).
    private func layerFrames(in size: CGSize) -> [(Sitting, CGRect)] {
        let list = shown
        let total = list.reduce(0) { $0 + $1.duration }
        guard total > 0 else { return [] }
        let filled = size.height * min(max(progress, 0.02), 1)
        var y = size.height
        return list.map { s in
            let h = max(2, filled * s.duration / total)
            y -= h
            return (s, CGRect(x: 0, y: y, width: size.width, height: h))
        }
    }
}
