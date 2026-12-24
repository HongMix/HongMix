import Foundation

/// The look of the Macro Panel's keys, chosen per project. Pure: a theme turns a key's own colour, and whether it is
/// lit, into what is drawn. Lit must always stand out from idle, and text must stay readable on any colour a user picks
/// (tests/macros checks both).
enum MacroTheme: String, Codable, CaseIterable, Identifiable {
    case hongmix, switcher, lcd, line, contrast, daylight
    var id: String { rawValue }

    /// Corner radius and frame as a share of the key; size of automatic text next to the standard.
    var radius: Double { switch self { case .hongmix: 0.13; case .switcher: 0.09; case .lcd: 0.18; case .line: 0.05; case .contrast: 0.07; case .daylight: 0.13 } }
    var textScale: Double { self == .contrast ? 1.08 : 1 }

    func look(color: String, textColor: String = "", lit: Bool) -> MacroLook {
        let own = MacroRGB(color), c = own ?? MacroRGB(0.17, 0.17, 0.18)
        var l: MacroLook
        switch self {
        case .hongmix:
            l = MacroLook(fill: c, edge: lit ? c.mix(.white, 0.35) : c.mix(.black, 0.5))
        case .switcher:         // a lamp behind a coloured cap: dim until it is on
            l = lit ? MacroLook(fill: c, edge: c.mix(.white, 0.55), glow: 0.2)
                    : MacroLook(fill: MacroRGB(0.13, 0.13, 0.14).mix(c, own == nil ? 0.3 : 0.34), edge: .black)
            if !lit, own != nil { l.ink = c.mix(.white, 0.72) }
        case .lcd:              // a small screen under glass
            l = MacroLook(fill: own ?? .black, edge: lit ? .white : MacroRGB(0.27, 0.27, 0.29), frame: lit ? 0.03 : 0.018)
        case .line:             // colour is only a line until it matters
            l = lit ? MacroLook(fill: c, edge: c.mix(.white, 0.3)) : MacroLook(fill: MacroRGB(0.105, 0.11, 0.12), edge: MacroRGB(0.2, 0.2, 0.22), line: own)
        case .contrast:         // lit = filled and a white frame, so it also reads without seeing colour
            l = lit ? MacroLook(fill: c, edge: .white, frame: 0.06) : MacroLook(fill: .black, edge: own.map { $0.mix(.white, 0.15) } ?? MacroRGB(0.62, 0.62, 0.64), frame: 0.035)
        case .daylight:
            l = lit ? MacroLook(fill: c, edge: c.mix(.black, 0.35), frame: 0.03)
                    : MacroLook(fill: own.map { $0.mix(.white, 0.76) } ?? MacroRGB(0.92, 0.91, 0.89), edge: MacroRGB(0.66, 0.65, 0.63), line: own)
        }
        // the key's own text colour, unless this theme's colour under it makes it unreadable
        if let t = MacroRGB(textColor), t.contrast(l.fill) >= 3 { l.ink = t }
        else if l.ink.contrast(l.fill) < 4.5 { l.ink = .readable(on: l.fill) }
        return l
    }
}

struct MacroLook: Equatable {
    var fill: MacroRGB
    var edge: MacroRGB
    /// Frame width as a share of the key; 0 = one point.
    var frame = 0.0
    /// The colour as a line along the bottom.
    var line: MacroRGB? = nil
    /// Light from the middle of the key, 0–1.
    var glow = 0.0
    var ink = MacroRGB.white
}

struct MacroRGB: Equatable {
    var r: Double, g: Double, b: Double
    static let white = MacroRGB(1, 1, 1), black = MacroRGB(0, 0, 0)
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init?(_ hex: String) {
        let h = hex.hasPrefix("#") ? hex.dropFirst() : hex[...]
        guard h.count == 6, let v = Int(h, radix: 16) else { return nil }
        self.init(Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255)
    }
    func mix(_ o: MacroRGB, _ k: Double) -> MacroRGB { MacroRGB(r + (o.r - r) * k, g + (o.g - g) * k, b + (o.b - b) * k) }
    /// WCAG 2 contrast, 1–21.
    func contrast(_ o: MacroRGB) -> Double {
        let a = luminance, b = o.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
    private var luminance: Double {
        func f(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }
    /// White as long as it reads well (what broadcast keys use), else black.
    static func readable(on c: MacroRGB) -> MacroRGB { white.contrast(c) >= 3.4 ? white : black }
}
