import SwiftUI

/// 2.9.4 v3: broadcast-gear look for the tool windows (AUX / audio matrix / colour match / Stinger settings).
/// One set of tally colours everywhere: red = on air, green = on / OK, amber = selected / the source now, blue = Pre.
enum BC {
    static let onAir = Color(red: 0.90, green: 0.18, blue: 0.16)
    static let ok = Color(red: 0.22, green: 0.78, blue: 0.36)
    static let amber = Color(red: 1.00, green: 0.70, blue: 0.16)
    static let pre = Color(red: 0.30, green: 0.58, blue: 1.00)
    static let warn = Color(red: 1.00, green: 0.84, blue: 0.20)
    static let panelTop = Color(white: 0.16), panelBottom = Color(white: 0.11)
    static let key = Color(white: 0.22), keyText = Color(white: 0.88)
    static let line = Color.white.opacity(0.09)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}

/// A dark panel with a hairline edge (no shadow).
struct BCPanel: ViewModifier {
    var padding: CGFloat = 10
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(LinearGradient(colors: [BC.panelTop, BC.panelBottom], startPoint: .top, endPoint: .bottom))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(BC.line))
    }
}

extension View {
    func bcPanel(padding: CGFloat = 10) -> some View { modifier(BCPanel(padding: padding)) }
}

/// A hardware-style key: lit (filled with the colour, dark text) when active, else a dark key with a top highlight.
struct HardwareKey: ButtonStyle {
    var lit: Color? = nil
    var height: CGFloat = 26
    func makeBody(configuration: Configuration) -> some View {
        KeyBody(configuration: configuration, lit: lit, height: height)
    }

    private struct KeyBody: View {
        let configuration: Configuration
        let lit: Color?
        let height: CGFloat
        @Environment(\.isEnabled) private var enabled
        var body: some View {
        let lit = enabled ? self.lit : nil       // a disabled key is never lit
        return configuration.label
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(!enabled ? Color(white: 0.55) : (lit == nil ? BC.keyText : .black))
            .padding(.horizontal, 10)
            .frame(minHeight: height)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(lit ?? BC.key)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LinearGradient(colors: [Color.white.opacity(lit == nil ? 0.10 : 0.25), .clear], startPoint: .top, endPoint: .center))
                }
            )
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.black.opacity(0.6)))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.8)   // dimmed but readable
            .contentShape(Rectangle())
        }
    }
}

/// Segmented choice drawn as a row of hardware keys (the chosen one lit amber).
struct KeyPicker<T: Hashable>: View {
    @Binding var selection: T
    let items: [(T, String)]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                Button(it.1) { selection = it.0 }
                    .buttonStyle(HardwareKey(lit: selection == it.0 ? BC.amber : nil, height: 24))
            }
        }
    }
}

/// Small red "ON AIR" tally badge.
struct OnAirBadge: View {
    var body: some View {
        Text("ON AIR").font(.system(size: 9, weight: .heavy)).tracking(0.8)
            .foregroundColor(.white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 2).fill(BC.onAir))
    }
}
