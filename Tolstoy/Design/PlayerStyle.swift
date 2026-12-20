import CoreImage
import SwiftUI
import UIKit

/// The player's own look (v0.20.0): colour clouds from the book's cover and indigo, a glass control panel,
/// rounded labels, the spoken word in an indigo pill. Only the full player uses it.
enum PlayerStyle {
    static let indigoLight = RGB(hex: 0x7A2430)   // oxblood from 0.70.0 (was indigo)
    static let indigoDark = RGB(hex: 0xD9737B)    // rose from 0.70.0
    static let groundLight = RGB(hex: 0xF5EFE4)
    static let peach = RGB(hex: 0xF4C7A8)

    /// Indigo that follows light and dark; Paper's ink-blue under Paper.
    static var indigo: Color { Look.shared.paper ? Paper.accent : indigoStandard }
    static var onIndigo: Color { Look.shared.paper ? Paper.onAccent : onIndigoStandard }
    static let indigoStandard = Color(UIColor { traits in
        let c = traits.userInterfaceStyle == .dark ? indigoDark : indigoLight
        return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
    })
    /// Text on indigo: white in light, deep indigo in dark (both pass AA).
    static let onIndigoStandard = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.09, green: 0.067, blue: 0.059, alpha: 1) : .white
    })
}

/// A book's main colour, worked out on the phone from its cover. Grey or white scans use the book's cloth colour instead.
enum CoverTint {
    private static var cache: [String: RGB?] = [:]
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    @MainActor
    static func tint(for url: URL, fallback: RGB? = nil) -> RGB? {
        if let hit = cache[url.path] { return hit ?? fallback }
        let image = ThumbnailCache.image(for: url)
        let found = image.flatMap(average)
        // 0.64.1: a mostly black, white or grey cover takes its brightest colour (gold lettering on black, say).
        let usable = found.flatMap { isColourful($0) ? $0 : nil } ?? image.flatMap(vivid)
        cache[url.path] = .some(usable)
        return usable ?? fallback
    }

    /// The average colour of an image (Core Image's area average, on the phone).
    static func average(_ image: UIImage) -> RGB? {
        guard let input = CIImage(image: image) else { return nil }
        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent),
        ])
        guard let output = filter?.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        var rgb = RGB(hex: 0)
        rgb.r = Double(pixel[0]) / 255; rgb.g = Double(pixel[1]) / 255; rgb.b = Double(pixel[2]) / 255
        return rgb
    }

    /// The most colourful bright pixel of a small copy of the image, when there's one worth showing.
    static func vivid(_ image: UIImage) -> RGB? {
        let side = 24
        guard let cg = image.cgImage,
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var best: RGB?
        var bestScore = 0.0
        for i in 0..<(side * side) {
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            let high = max(r, g, b), low = min(r, g, b)
            let score = (high - low) * high
            if high > 0.3, high - low > 0.18, score > bestScore {
                bestScore = score
                var c = RGB(hex: 0); c.r = r; c.g = g; c.b = b
                best = c
            }
        }
        return best
    }

    /// Enough colour to be worth showing: grey, white and black pages are not.
    static func isColourful(_ c: RGB) -> Bool {
        let high = max(c.r, c.g, c.b), low = min(c.r, c.g, c.b)
        return high - low > 0.12 && high > 0.12 && low < 0.92
    }
}

/// Soft colour clouds: the book's colour top left, indigo on the right, a warm glow low down.
/// Text never sits on strong colour: the clouds are faint where the sentence and panel are.
struct CloudBackdrop: View {
    let bookID: UUID
    let title: String
    /// Atmosphere: the passage's mood takes the place of the indigo cloud, drifting as the book moves on.
    var mood: Double? = nil

    @Environment(Library.self) private var library
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var tint: RGB?

    var body: some View {
        let dark = scheme == .dark
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                let paper = Look.shared.paper
                let wash = paper ? 0.55 : 1.0   // Paper: a faint watercolour wash, never a glow
                (paper ? Theme.ground : dark ? Color.black : PlayerStyle.groundLight.color)
                // Increase Contrast: a plain ground, no clouds.
                if contrast != .increased {
                cloud(tint.map(Paper.pigment) ?? PlayerStyle.indigo, size: w * 1.1, opacity: (dark ? 0.55 : 0.5) * wash)
                    .position(x: w * 0.15, y: h * 0.18)
                cloud(mood.map(MoodPalette.color) ?? PlayerStyle.indigo, size: w * 0.95, opacity: (dark ? 0.45 : 0.42) * wash)
                    .position(x: w * 0.95, y: h * 0.42)
                    .animation(.easeInOut(duration: 2.5), value: mood)
                cloud(dark ? (tint.map(Paper.pigment) ?? PlayerStyle.indigo) : Paper.pigment(PlayerStyle.peach), size: w,
                      opacity: (dark ? 0.25 : 0.45) * wash)
                    .position(x: w * 0.4, y: h * 0.72)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: bookID) {
            let found = CoverTint.tint(for: library.titleCoverURL(for: bookID), fallback: CoverCloth.cloth(for: title).cloth)
            withAnimation(.easeInOut(duration: 0.4)) { tint = found }
        }
    }

    private func cloud(_ color: Color, size: CGFloat, opacity: Double) -> some View {
        Circle().fill(color.opacity(opacity)).frame(width: size, height: size).blur(radius: size * 0.28)
    }
}

/// Glass: Liquid Glass on iOS 26, frosted material on iOS 18, solid with a hairline under Reduce Transparency.
struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }

    func body(content: Content) -> some View {
        if Look.shared.paper {
            // Paper: a printed panel with a hairline, no glass and no blur.
            content
                .background(Theme.surface.opacity(0.94), in: shape)
                .overlay(shape.stroke(Theme.hairline, lineWidth: 1))
        } else if reduceTransparency || contrast == .increased {
            content
                .background(Theme.surface, in: shape)
                .overlay(shape.stroke(Theme.secondary.opacity(0.3), lineWidth: 1))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(dark ? 0.15 : 0.45), lineWidth: 1))
        }
    }
}

extension View {
    func glass<S: Shape>(_ shape: S) -> some View { modifier(GlassBackground(shape: shape)) }
}

/// A thick bar with no knob. Drag anywhere along it; VoiceOver swipes up and down by `step`.
struct ThickScrubber: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: String
    let valueText: String
    let onDrag: (Double) -> Void
    let onCommit: (Double) -> Void
    /// The drag was cancelled or went mostly up and down (a scroll): forget it, don't seek.
    var onCancel: () -> Void = {}
    /// Atmosphere: one mood score per step; the bar becomes a ribbon whose colour and height follow the mood.
    var ribbon: [Double]? = nil

    @State private var lastStep: Int?
    @State private var ended = false
    @GestureState private var dragging = false

    private var span: Double { max(range.upperBound - range.lowerBound, 0.0001) }
    private var fraction: Double { min(max((value - range.lowerBound) / span, 0), 1) }

    var body: some View {
        GeometryReader { geo in
            Group {
                if let ribbon, !ribbon.isEmpty {
                    MoodWave(scores: ribbon, played: fraction).frame(height: 52)
                } else {
                    // 0.63.0: the same wave, even and in one colour, so the player always looks the same.
                    MoodWave(scores: MoodWave.evenWave, played: fraction, plain: PlayerStyle.indigo).frame(height: 52)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            // A short minimum, and only sideways drags count, so a tap or a scroll never moves the book.
            .gesture(DragGesture(minimumDistance: 8)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { drag in
                    guard abs(drag.translation.width) >= abs(drag.translation.height) else { return }
                    let v = snapped(drag.location.x / max(geo.size.width, 1))
                    let s = Int(((v - range.lowerBound) / step).rounded())
                    if s != lastStep { UISelectionFeedbackGenerator().selectionChanged(); lastStep = s }
                    onDrag(v)
                }
                .onEnded { drag in
                    lastStep = nil
                    ended = true
                    if abs(drag.translation.width) >= abs(drag.translation.height) {
                        onCommit(snapped(drag.location.x / max(geo.size.width, 1)))
                    } else {
                        onCancel()
                    }
                })
            .onChange(of: dragging) { _, now in
                // Ended without onEnded: the system cancelled the drag.
                if !now, !ended { lastStep = nil; onCancel() }
                if now { ended = false }
            }
        }
        .frame(height: 56)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onCommit(min(value + step, range.upperBound))
            case .decrement: onCommit(max(value - step, range.lowerBound))
            @unknown default: break
            }
        }
    }

    private func snapped(_ x: Double) -> Double {
        let raw = range.lowerBound + min(max(x, 0), 1) * span
        return min(max(range.lowerBound + ((raw - range.lowerBound) / step).rounded() * step, range.lowerBound), range.upperBound)
    }
}

/// The mood ribbon: one slice per paragraph, coloured by mood and taller where the feeling is stronger.
/// The part already heard is solid; the rest is faint.
/// Atmosphere as the scrubber itself: the book's mood drawn as one smooth wave, coloured by mood where it's been heard
/// and faded ahead, with the place as a ringed thumb on the line. Rises with lighter passages, dips with darker ones.
struct MoodWave: View {
    let scores: [Double]
    let played: Double
    var points = 24
    /// Bound draws the whole line with no place marker.
    var thumb = true
    /// 0.63.0: one colour for the whole line, for the even wave drawn when there's no mood to follow.
    var plain: Color? = nil

    /// The even wave shown when a chapter has no mood scores (an audiobook with no text linked): two gentle swells.
    static let evenWave: [Double] = (0..<24).map { sin(Double($0) / 23 * .pi * 4) * 0.16 }

    /// The mood, averaged into a few points so it reads as a wave, scaled to -1...1.
    static func levels(_ scores: [Double], points: Int) -> [Double] {
        guard !scores.isEmpty else { return [] }
        let n = min(points, scores.count)
        return (0..<n).map { i in
            let a = i * scores.count / n, b = max(a + 1, (i + 1) * scores.count / n)
            let mean = scores[a..<b].reduce(0, +) / Double(b - a)
            return min(max(mean * 2.5, -1), 1)
        }
    }

    var body: some View {
        Canvas { context, size in
            let levels = Self.levels(scores, points: points)
            guard levels.count > 1 else { return }
            let line: CGFloat = 9
            // 0.65.0: the line starts and ends a knob's width in, so the knob is never cut off at either end.
            let r: CGFloat = 11
            let edge: CGFloat = thumb ? r + 3 : line / 2
            let mid = size.height / 2, amp = max(0, size.height / 2 - max(line, thumb ? r + 3 : line))
            let pts = levels.enumerated().map { i, v in
                CGPoint(x: edge + (size.width - edge * 2) * CGFloat(i) / CGFloat(levels.count - 1), y: mid - CGFloat(v) * amp)
            }
            var path = Path()
            path.move(to: pts[0])
            for i in 1..<pts.count {
                let m = CGPoint(x: (pts[i - 1].x + pts[i].x) / 2, y: (pts[i - 1].y + pts[i].y) / 2)
                path.addQuadCurve(to: m, control: pts[i - 1])
            }
            path.addLine(to: pts[pts.count - 1])
            let stops = levels.enumerated().map { i, v in
                Gradient.Stop(color: MoodPalette.color(v / 2.5), location: Double(i) / Double(levels.count - 1))
            }
            let shading: GraphicsContext.Shading = plain.map { GraphicsContext.Shading.color($0) }
                ?? .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
            let x = edge + (size.width - edge * 2) * min(max(played, 0), 1)
            context.drawLayer { ahead in
                ahead.clip(to: Path(CGRect(x: x, y: 0, width: size.width - x, height: size.height)))
                ahead.opacity = 0.3
                ahead.stroke(path, with: shading, style: style)
            }
            context.drawLayer { heard in
                heard.clip(to: Path(CGRect(x: 0, y: 0, width: x, height: size.height)))
                heard.stroke(path, with: shading, style: style)
            }
            // The thumb sits on the line: the wave's height at the place.
            guard thumb else { return }
            let t = Double(levels.count - 1) * min(max(played, 0), 1)
            let i = min(Int(t), levels.count - 2)
            let v = levels[i] + (levels[i + 1] - levels[i]) * (t - Double(i))
            let thumbX: CGFloat = x
            let ring = CGRect(x: thumbX - r, y: mid - CGFloat(v) * amp - r, width: r * 2, height: r * 2)
            context.fill(Path(ellipseIn: ring), with: .color(.white))
            context.stroke(Path(ellipseIn: ring), with: .color(PlayerStyle.indigo), lineWidth: 5)
        }
        .accessibilityHidden(true)
    }
}

struct MoodRibbon: View {
    let scores: [Double]
    let played: Double
    var ink: Color = Theme.ink

    var body: some View {
        Canvas { context, size in
            let n = max(scores.count, 1)
            let w = size.width / CGFloat(n)
            // A faint ink track behind the slices, and an ink playhead, so the place never depends on colour.
            context.fill(Path(roundedRect: CGRect(x: 0, y: size.height / 2 - 1.5, width: size.width, height: 3), cornerRadius: 1.5),
                         with: .color(ink.opacity(0.18)))
            for (i, score) in scores.enumerated() {
                let height = size.height * (0.3 + 0.7 * min(abs(score) * 2.5, 1))
                let rect = CGRect(x: CGFloat(i) * w, y: (size.height - height) / 2, width: w + 0.5, height: height)
                let heard = (Double(i) + 0.5) / Double(n) <= played
                context.fill(Path(roundedRect: rect, cornerRadius: min(w, height) / 2),
                             with: .color(MoodPalette.color(score).opacity(heard ? 1 : 0.35)))
            }
            let x = size.width * min(max(played, 0), 1)
            context.fill(Path(roundedRect: CGRect(x: x - 1.5, y: 0, width: 3, height: size.height), cornerRadius: 1.5),
                         with: .color(ink))
        }
        .accessibilityHidden(true)
    }
}
