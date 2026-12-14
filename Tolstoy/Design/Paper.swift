import SwiftUI
import UIKit

/// Which look the app wears. Read by the colour tokens, so every view that uses them follows a change.
@Observable
final class Look {
    static let shared = Look()
    /// Paper: matte, printed rather than lit.
    var paper = false
    /// Paper in black and white only.
    var greyscale = false
}

/// The Paper theme: grey-white paper, soft ink, muted colour, a fine grain, no glow, no glass.
/// Light and dark both; every colour in the app passes through `matte` while it's on.
enum Paper {
    static let paperLight = RGB(hex: 0xE8E6E1), paperDark = RGB(hex: 0x2B2B29)
    static let surfaceLight = RGB(hex: 0xDFDCD5), surfaceDark = RGB(hex: 0x353532)
    static let inkLight = RGB(hex: 0x2A2927), inkDark = RGB(hex: 0xD9D6CF)
    static let secondaryLight = RGB(hex: 0x5A5853), secondaryDark = RGB(hex: 0xA6A39C)
    static let hairlineLight = RGB(hex: 0xC4C1BA), hairlineDark = RGB(hex: 0x4A4945)
    static let accentLight = RGB(hex: 0x4E5189), accentDark = RGB(hex: 0xB4B2E6)
    static let onAccentLight = RGB(hex: 0xF1EEE7), onAccentDark = RGB(hex: 0x1E1E2A)
    static let warningLight = RGB(hex: 0x93392C), warningDark = RGB(hex: 0xE39A88)

    /// A colour that follows light and dark, passed through `matte` (so Greyscale turns it grey).
    static func dynamic(_ light: RGB, _ dark: RGB, matted: Bool = false) -> Color {
        let grey = Look.shared.greyscale   // read here so views redraw when it changes
        return Color(UIColor { traits in
            var c = traits.userInterfaceStyle == .dark ? dark : light
            if matted || grey { c = matte(c) }
            return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
        })
    }

    static var ground: Color { dynamic(paperLight, paperDark) }
    static var surface: Color { dynamic(surfaceLight, surfaceDark) }
    static var ink: Color { dynamic(inkLight, inkDark) }
    static var secondary: Color { dynamic(secondaryLight, secondaryDark) }
    static var hairline: Color { dynamic(hairlineLight, hairlineDark) }
    static var accent: Color { dynamic(accentLight, accentDark) }
    static var onAccent: Color { dynamic(onAccentLight, onAccentDark) }
    static var warning: Color { dynamic(warningLight, warningDark) }

    /// Colour as printed: same hue, about 40 percent less saturation, lifted a touch out of the deepest shadow.
    /// In Greyscale, the grey of the same lightness.
    static func matte(_ c: RGB) -> RGB {
        let grey = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        var out = c
        if Look.shared.greyscale {
            out.r = grey; out.g = grey; out.b = grey
        } else {
            out.r = grey + (c.r - grey) * 0.6
            out.g = grey + (c.g - grey) * 0.6
            out.b = grey + (c.b - grey) * 0.6
        }
        out.r = 0.06 + out.r * 0.9; out.g = 0.06 + out.g * 0.9; out.b = 0.06 + out.b * 0.9
        return out
    }

    /// The colour to draw for a raw palette colour: matte under Paper, as it is otherwise.
    static func pigment(_ c: RGB) -> Color { Look.shared.paper ? matte(c).color : c.color }
}

/// The fine paper grain, laid over every window (sheets included) while Paper is on. It never takes a touch
/// and VoiceOver never sees it. It steps aside while a system screen is up (Files, the share sheet): iOS won't let
/// those take touches while another window covers them, so they would look frozen.
@MainActor
enum PaperGrain {
    private static var windows: [ObjectIdentifier: UIWindow] = [:]
    private static var watcher: Timer?

    static func update() {
        let on = Look.shared.paper
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            let key = ObjectIdentifier(scene)
            if on, windows[key] == nil {
                let window = UIWindow(windowScene: scene)
                window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
                // Clear of the status bar, so this window never decides the status bar's colour or whether it shows.
                let top = scene.statusBarManager?.statusBarFrame.height ?? 54
                let bounds = scene.coordinateSpace.bounds
                window.frame = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
                window.isUserInteractionEnabled = false
                window.accessibilityElementsHidden = true
                window.backgroundColor = .clear
                let host = UIViewController()
                host.view.backgroundColor = UIColor(patternImage: noise)
                host.view.alpha = 0.55
                host.view.isUserInteractionEnabled = false
                window.rootViewController = host
                window.isHidden = false
                windows[key] = window
            } else if !on, let window = windows.removeValue(forKey: key) {
                window.isHidden = true
            }
        }
        if on, watcher == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { stepAside() } }
            RunLoop.main.add(timer, forMode: .common)
            watcher = timer
        } else if !on {
            watcher?.invalidate()
            watcher = nil
        }
    }

    /// Hides a scene's grain while the top screen there is not one of the app's own SwiftUI screens.
    private static func stepAside() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            guard let grain = windows[ObjectIdentifier(scene)] else { continue }
            let system = scene.windows.contains { window in
                guard window !== grain, !window.isHidden, var top = window.rootViewController else { return false }
                while let next = top.presentedViewController { top = next }
                return top !== window.rootViewController && !Self.isOwn(top)
            }
            if grain.isHidden != system { grain.isHidden = system }
        }
    }

    /// SwiftUI's own sheets and covers are hosting controllers; Files, the share sheet, Safari and the like aren't.
    private static func isOwn(_ controller: UIViewController) -> Bool {
        guard controller is UIHostingController<AnyView> || String(describing: type(of: controller)).contains("HostingController") else { return false }
        // A SwiftUI screen holding the camera or photo picker counts as a system screen too.
        return !holdsSystemPicker(controller)
    }

    private static func holdsSystemPicker(_ controller: UIViewController) -> Bool {
        controller is UIImagePickerController || controller.children.contains(where: holdsSystemPicker)
    }

    /// 160 by 160 points of soft speckle: dark and light flecks at low alpha, so it reads on both papers.
    private static let noise: UIImage = {
        let size = 160
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        for i in 0..<(size * size) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let r = Int((seed >> 33) & 0xFF)
            let value: UInt8 = r & 1 == 0 ? 0 : 255
            let alpha = UInt8((r >> 1) % 18)   // 0...17 of 255
            bytes[i * 4] = value; bytes[i * 4 + 1] = value; bytes[i * 4 + 2] = value
            bytes[i * 4 + 3] = alpha
            // Premultiplied: colour scaled by alpha.
            if value == 255 { bytes[i * 4] = alpha; bytes[i * 4 + 1] = alpha; bytes[i * 4 + 2] = alpha }
        }
        let space = CGColorSpaceCreateDeviceRGB()
        let image: CGImage? = bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        return image.map { UIImage(cgImage: $0, scale: 2, orientation: .up) } ?? UIImage()
    }()
}

/// Light, dark, or following the iPhone.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
    var label: String { rawValue == "auto" ? "Auto" : rawValue.capitalized }
    var scheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
}

extension View {
    /// Pictures (covers, scans shown as art) as printed: muted under Matte, grey under Greyscale.
    func printed() -> some View {
        saturation(Look.shared.paper ? (Look.shared.greyscale ? 0 : 0.6) : 1)
    }
}

// MARK: - Matte everywhere (0.55.0)

/// A drop shadow in Standard; nothing in Matte, which has no shadow, glow or glass.
private struct LiftShadow: ViewModifier {
    let opacity: Double
    let radius: CGFloat
    let y: CGFloat

    func body(content: Content) -> some View {
        if Look.shared.paper {
            content
        } else {
            content.shadow(color: .black.opacity(opacity), radius: radius, y: y)
        }
    }
}

/// Standard sets some book screens dark over the cover; Matte follows the reader's light or dark.
private struct DarkUnlessPaper: ViewModifier {
    func body(content: Content) -> some View {
        if Look.shared.paper {
            content
        } else {
            content.environment(\.colorScheme, .dark)
        }
    }
}

extension View {
    /// A cover's or card's drop shadow, left off in Matte.
    func lift(opacity: Double, radius: CGFloat, y: CGFloat) -> some View {
        modifier(LiftShadow(opacity: opacity, radius: radius, y: y))
    }

    /// Dark in Standard (over a dark cover or glass); the reader's own appearance in Matte.
    func darkUnlessPaper() -> some View { modifier(DarkUnlessPaper()) }
}
