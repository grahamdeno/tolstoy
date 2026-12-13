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

    /// Sittings of a minute or more. When there are more than the block can show, a day's sittings become one layer.
    private func shown(height: CGFloat) -> [Sitting] {
        let list = sittings.filter { $0.duration >= 60 }
        guard CGFloat(list.count) * 3 > height else { return list }
        let calendar = Calendar.current
        var days: [Sitting] = []
        for s in list {
            if var last = days.last, calendar.isDate(last.start, inSameDayAs: s.start) {
                last.end = last.end.addingTimeInterval(s.duration)
                last.to = s.to
                days[days.count - 1] = last
            } else {
                days.append(s)
            }
        }
        return days
    }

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
                        // A one-point gap of ground between layers keeps neighbours apart at any colour.
                        context.fill(Path(rect.insetBy(dx: 0, dy: rect.height > 3 ? 0.5 : 0)), with: .color(TimeOfDay(sitting.start).rgb.color))
                        for moment in moments where moment >= sitting.start && moment <= sitting.end {
                            let end = CGRect(x: size.width - 14, y: rect.minY, width: 8, height: max(rect.height, 10))
                            context.fill(Path(end), with: .color(Theme.ink))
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
            // Hold, then drag: scrolling the page past the block never picks a sitting.
            .gesture(LongPressGesture(minimumDuration: 0.25)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    guard case .second(true, let drag?) = value else { return }
                    let hit = frames.first { $0.1.minY <= drag.location.y && drag.location.y <= $0.1.maxY }?.0
                    if hit?.id != picked?.id, hit != nil { UISelectionFeedbackGenerator().selectionChanged() }
                    picked = hit
                }
                .onEnded { _ in
                    if let picked { onPick?(picked) }
                    withAnimation(reduceMotion ? nil : .easeOut) { picked = nil }
                })
            .allowsHitTesting(onPick != nil)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).stroke(Theme.ink.opacity(0.35), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel("Your sittings with this book")
        .accessibilityValue(SittingLog.summary(sittings))
        .accessibilityActions {
            ForEach(sittings.filter { $0.duration >= 60 }.suffix(10).reversed()) { s in
                Button("Go back to \(SittingLog.label(s))") { onPick?(s) }
            }
        }
    }

    /// Each sitting's band, bottom up, sized by how long it was (at least 2 points).
    private func layerFrames(in size: CGSize) -> [(Sitting, CGRect)] {
        let list = shown(height: size.height * min(max(progress, 0.02), 1))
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
