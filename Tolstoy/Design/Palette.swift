import SwiftUI

/// sRGB color stored as 0...1 channels so contrast can be tested without a view.
struct RGB: Equatable {
    var r: Double
    var g: Double
    var b: Double

    init(hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }

    var color: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    var relativeLuminance: Double {
        func linearize(_ channel: Double) -> Double {
            if channel <= 0.04045 { return channel / 12.92 }
            return pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }
}

enum Contrast {
    /// WCAG contrast ratio. Order does not matter.
    static func ratio(_ a: RGB, _ b: RGB) -> Double {
        let lighter = max(a.relativeLuminance, b.relativeLuminance)
        let darker = min(a.relativeLuminance, b.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

/// Chrome colors. Light and dark live in the asset catalog so the system appearance switches them.
enum Theme {
    /// The one shadow colour: midnight, not brown.
    /// Paper has no shadows: it's flat.
    static var navyShadow: Color { Look.shared.paper ? .clear : RGB(hex: 0x0B1530).color.opacity(0.2) }
    static var accent: Color { Look.shared.paper ? Paper.accent : Color("AccentColor") }
    static var onAccent: Color { Look.shared.paper ? Paper.onAccent : Color("OnAccent") }
    static var ground: Color { Look.shared.paper ? Paper.ground : Color("Ground") }
    static var surface: Color { Look.shared.paper ? Paper.surface : Color("Surface") }
    static var ink: Color { Look.shared.paper ? Paper.ink : Color("Ink") }
    static var secondary: Color { Look.shared.paper ? Paper.secondary : Color("InkSecondary") }
    static var hairline: Color { Look.shared.paper ? Paper.hairline : Color("Hairline") }
    static var warning: Color { Look.shared.paper ? Paper.warning : Color("Warning") }
}

/// Multiplier on top of the system's body size, so Dynamic Type still applies.
enum ReaderTextSize: String, CaseIterable, Identifiable {
    case smaller, standard, larger, largest

    var id: String { rawValue }

    var multiplier: CGFloat {
        switch self {
        case .smaller: return 0.88
        case .standard: return 1
        case .larger: return 1.16
        case .largest: return 1.34
        }
    }

    var label: String {
        switch self {
        case .smaller: return "Smaller"
        case .standard: return "Standard"
        case .larger: return "Larger"
        case .largest: return "Largest"
        }
    }
}

/// Extra space between lines, as a fraction of the font size.
enum ReaderLeading: String, CaseIterable, Identifiable {
    case compact, comfortable, open

    var id: String { rawValue }

    var fraction: CGFloat {
        switch self {
        case .compact: return 0.12
        case .comfortable: return 0.28
        case .open: return 0.48
        }
    }

    var label: String {
        switch self {
        case .compact: return "Compact"
        case .comfortable: return "Comfortable"
        case .open: return "Open"
        }
    }
}

/// The reading page. Independent of the system appearance, except when no choice is stored.
enum ReaderTheme: String, CaseIterable, Identifiable {
    case paper, sepia, ink
    /// The Matte look's pages (light and night). Not offered on their own: Matte chooses them.
    case matte, matteNight

    static var allCases: [ReaderTheme] { [.paper, .sepia, .ink] }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .paper: return "Paper"
        case .sepia: return "Sepia"
        case .ink: return "Ink"
        case .matte: return "Matte"
        case .matteNight: return "Matte, night"
        }
    }

    /// Page color. On Ink this is the dark ground, and it is also the glyph color on the play button.
    var paper: RGB { RGB(hex: paperHex) }
    var ink: RGB { RGB(hex: inkHex) }
    var secondary: RGB { RGB(hex: secondaryHex) }
    var accent: RGB { RGB(hex: accentHex) }
    var highlight: RGB { RGB(hex: highlightHex) }
    var surface: RGB { RGB(hex: surfaceHex) }
    var warning: RGB { RGB(hex: warningHex) }
    var hairline: RGB { RGB(hex: hairlineHex) }
    /// Empty part of the listening progress track. The filled part is `accent`, which stays distinct from this.
    var track: RGB { RGB(hex: trackHex) }

    /// A stored choice wins. With none stored, Ink follows a dark appearance and Paper a light one.
    static func resolved(stored: ReaderTheme?, dark: Bool) -> ReaderTheme {
        if Look.shared.paper { return dark ? .matteNight : .matte }
        if let stored { return stored }
        return dark ? .ink : .paper
    }

    private var paperHex: UInt32 {
        switch self {
        case .paper: return 0xF6F2EA
        case .sepia: return 0xE9D7B8
        case .ink: return 0x0B1530
        case .matte: return 0xE8E6E1
        case .matteNight: return 0x2B2B29
        }
    }

    private var inkHex: UInt32 {
        switch self {
        case .paper: return 0x13213F
        case .sepia: return 0x2A1D12
        case .ink: return 0xF4EFE6
        case .matte: return 0x2A2927
        case .matteNight: return 0xD9D6CF
        }
    }

    private var secondaryHex: UInt32 {
        switch self {
        case .paper: return 0x4A5677
        case .sepia: return 0x5C4832
        case .ink: return 0xA9B3CF
        case .matte: return 0x5A5853
        case .matteNight: return 0xA6A39C
        }
    }

    private var accentHex: UInt32 {
        switch self {
        case .paper: return 0x4F3FF0
        case .sepia: return 0x4434D6
        case .ink: return 0x9C93FF
        case .matte: return 0x4E5189
        case .matteNight: return 0xB4B2E6
        }
    }

    private var highlightHex: UInt32 {
        switch self {
        case .paper: return 0xF3DDB8
        case .sepia: return 0xDCC49A
        case .ink: return 0x26365F
        case .matte: return 0xD3CFC6
        case .matteNight: return 0x45443F
        }
    }

    private var surfaceHex: UInt32 {
        switch self {
        case .paper: return 0xFFFDF8
        case .sepia: return 0xF6E6C8
        case .ink: return 0x16234A
        case .matte: return 0xDFDCD5
        case .matteNight: return 0x353532
        }
    }

    private var warningHex: UInt32 {
        switch self {
        case .paper, .sepia: return 0xA12C2C
        case .ink: return 0xF2A7A0
        case .matte: return 0x93392C
        case .matteNight: return 0xE39A88
        }
    }

    private var hairlineHex: UInt32 {
        switch self {
        case .paper, .sepia: return 0x6F6256
        case .ink: return 0x7D8BB5
        case .matte: return 0x8A877F
        case .matteNight: return 0x6E6C66
        }
    }

    private var trackHex: UInt32 {
        switch self {
        case .paper, .sepia: return 0xDDD5C6
        case .ink: return 0x2E3D68
        case .matte: return 0xCFCBC3
        case .matteNight: return 0x45443F
        }
    }
}

/// Cloth binding used when a page thumbnail is not ready yet. Foil is the letter color.
enum CoverCloth: CaseIterable, Equatable {
    case oxblood, forest, navy, cognac, plum, cedar

    var cloth: RGB {
        switch self {
        case .oxblood: return RGB(hex: 0x6E2430)
        case .forest: return RGB(hex: 0x1E3A34)
        case .navy: return RGB(hex: 0x1C2C4A)
        case .cognac: return RGB(hex: 0x6B4226)
        case .plum: return RGB(hex: 0x3E2A4A)
        case .cedar: return RGB(hex: 0x7A3E28)
        }
    }

    var foil: RGB {
        switch self {
        case .oxblood: return RGB(hex: 0xF6E7C8)
        case .forest: return RGB(hex: 0xE7D7B4)
        case .navy: return RGB(hex: 0xF0D7A4)
        case .cognac: return RGB(hex: 0xF6E7C8)
        case .plum: return RGB(hex: 0xF3E6D4)
        case .cedar: return RGB(hex: 0xF8EBD4)
        }
    }

    static func cloth(for title: String) -> CoverCloth {
        let all = Self.allCases
        guard !all.isEmpty else { return .oxblood }
        var hash = 5381
        for byte in title.lowercased().utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(byte)
        }
        let positive = hash == Int.min ? 0 : abs(hash)
        return all[positive % all.count]
    }

    /// First letter of the title, skipping a leading article when another word follows.
    static func monogram(for title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "T" }
        var words = trimmed.split { $0.isWhitespace }.map(String.init)
        let articles: Set<String> = ["the", "a", "an"]
        if words.count > 1, let first = words.first, articles.contains(first.lowercased()) {
            words.removeFirst()
        }
        let source = words.first ?? trimmed
        if let character = source.first(where: { $0.isLetter || $0.isNumber }) {
            return String(character).uppercased()
        }
        return "T"
    }
}
