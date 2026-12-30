import SwiftUI
import AppKit
import QuartzCore

/// 3.0.7: an AppKit view that simply fills the space it is given (pictures, meters, click catchers). Without an answer
/// SwiftUI asks AppKit for the view's fitting size, an Auto Layout pass per view on every step of a window resize.
/// No answer (nil) while SwiftUI asks for an ideal size: then as before.
enum FillSize {
    static func of(_ p: ProposedViewSize) -> CGSize? {
        guard let w = p.width, let h = p.height else { return nil }
        return CGSize(width: w, height: h)
    }
}

/// Stereo peak meter drawn with Core Animation layers and refreshed by one shared 30 Hz timer.
/// (A SwiftUI TimelineView per strip re-ran the view graph 20×/s per strip — the main-thread CPU hog.)
struct LayerMeter: NSViewRepresentable {
    let meter: () -> (Float, Float)
    /// When it returns true the bars are drawn grey (signal present but not reaching the output).
    var dim: (() -> Bool)? = nil
    /// LED height in points: the bar lights whole LEDs only (cells counted from the top, like MeterSegments). 0 = smooth.
    var segment: CGFloat = 0
    /// 2.9.4: left-to-right bars (L above R), for the audio matrix header.
    var horizontal = false

    func makeNSView(context: Context) -> LayerMeterView {
        let v = LayerMeterView()
        v.horizontal = horizontal
        v.source = meter
        v.dimSource = dim
        v.segment = segment
        MeterClock.shared.add(v)
        return v
    }

    func sizeThatFits(_ p: ProposedViewSize, nsView: LayerMeterView, context: Context) -> CGSize? { FillSize.of(p) }
    func updateNSView(_ v: LayerMeterView, context: Context) { v.source = meter; v.dimSource = dim; v.segment = segment }

    static func dismantleNSView(_ v: LayerMeterView, coordinator: ()) { MeterClock.shared.remove(v) }
}

final class LayerMeterView: NSView {
    var source: () -> (Float, Float) = { (0, 0) }
    var dimSource: (() -> Bool)?
    var segment: CGFloat = 0
    var horizontal = false {
        didSet {
            guard horizontal != oldValue else { return }
            for b in bars {
                b.startPoint = horizontal ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0)
                b.endPoint = horizontal ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0.5, y: 1)
            }
            needsLayout = true
        }
    }
    private var dimmed = false
    private static let liveColors = [NSColor.systemGreen.cgColor, NSColor.systemYellow.cgColor,
                                     NSColor.systemOrange.cgColor, NSColor.systemRed.cgColor]
    private static let dimColors = [NSColor(white: 0.42, alpha: 1).cgColor, NSColor(white: 0.52, alpha: 1).cgColor,
                                    NSColor(white: 0.6, alpha: 1).cgColor, NSColor(white: 0.68, alpha: 1).cgColor]
    private let bars = [CAGradientLayer(), CAGradientLayer()]
    private let masks = [CALayer(), CALayer()]
    private var last: (CGFloat, CGFloat) = (-1, -1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        for (b, m) in zip(bars, masks) {
            b.colors = [NSColor.systemGreen.cgColor, NSColor.systemYellow.cgColor,
                        NSColor.systemOrange.cgColor, NSColor.systemRed.cgColor]
            b.locations = [0, 0.68, 0.84, 0.96]
            b.startPoint = CGPoint(x: 0.5, y: 0); b.endPoint = CGPoint(x: 0.5, y: 1)
            m.backgroundColor = NSColor.white.cgColor
            m.anchorPoint = .zero
            b.mask = m
            layer?.addSublayer(b)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if horizontal {
            let h = (bounds.height - 1) / 2
            bars[0].frame = CGRect(x: 0, y: h + 1, width: bounds.width, height: h)
            bars[1].frame = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        } else {
            let w = (bounds.width - 1) / 2
            bars[0].frame = CGRect(x: 0, y: 0, width: w, height: bounds.height)
            bars[1].frame = CGRect(x: w + 1, y: 0, width: w, height: bounds.height)
        }
        CATransaction.commit()
        last = (-1, -1)
        refresh()
    }

    private static func frac(_ level: Float) -> CGFloat {
        let db = level > 0 ? 20 * log10(Double(level)) : -90
        return CGFloat(max(0, min(1, (db + 60) / 60)))
    }

    /// Fill height snapped to whole LEDs: an LED is on or off, never half full.
    private func lit(_ fill: CGFloat, _ h: CGFloat) -> CGFloat {
        guard segment > 0, fill > 0 else { return fill }
        let top = (ceil((h - fill) / segment - 0.001) * segment)
        return max(0, h - top)
    }

    func refresh() {
        let d = dimSource?() ?? false
        if d != dimmed {
            dimmed = d
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for b in bars { b.colors = d ? Self.dimColors : Self.liveColors }
            CATransaction.commit()
        }
        let m = source()
        let f = (Self.frac(m.0), Self.frac(m.1))
        // skip work when nothing moved by more than half a pixel
        let h = horizontal ? bounds.width : bounds.height
        if abs(f.0 - last.0) * h < 0.5 && abs(f.1 - last.1) * h < 0.5 { return }
        last = f
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if horizontal {
            masks[0].frame = CGRect(x: 0, y: 0, width: h * f.0, height: bars[0].bounds.height)
            masks[1].frame = CGRect(x: 0, y: 0, width: h * f.1, height: bars[1].bounds.height)
            CATransaction.commit()
            return
        }
        masks[0].frame = CGRect(x: 0, y: 0, width: bars[0].bounds.width, height: lit(h * f.0, h))
        masks[1].frame = CGRect(x: 0, y: 0, width: bars[1].bounds.width, height: lit(h * f.1, h))
        CATransaction.commit()
    }
}

/// One timer for every meter in the app (main run loop, common modes).
final class MeterClock {
    static let shared = MeterClock()
    private var views = NSHashTable<LayerMeterView>.weakObjects()
    private var timer: Timer?

    func add(_ v: LayerMeterView) {
        views.add(v)
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    func remove(_ v: LayerMeterView) { views.remove(v) }

    private func tick() {
        let all = views.allObjects
        if all.isEmpty { timer?.invalidate(); timer = nil; return }   // #153: the next add() starts it again
        // One Core Animation commit for all meters: each meter's own begin/commit is nested in this one,
        // so the window server gets one message per tick instead of one per meter (was ~10 % main thread).
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for v in all where v.window != nil && !v.isHiddenOrHasHiddenAncestor { v.refresh() }
        CATransaction.commit()
    }
}
