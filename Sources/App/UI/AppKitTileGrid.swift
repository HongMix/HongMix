import SwiftUI
import AppKit

/// 2.9.6 option "AppKit tile grid" (`defaults write <bundle id> tileGridAppKit -bool true`, read at launch; ON by default since 2.9.6 — `-bool false` = the SwiftUI LazyVGrid as before; was off by
/// default). A profile of the input area showed every scroll step running a SwiftUI graph update with LazyVGrid
/// placement (measureBackwards over the tiles) and the ScrollView's content size. Here the input area is an
/// NSScrollView whose document view holds one NSHostingController per tile (and one for the folded-inputs rail),
/// laid out by hand in the same adaptive columns, padding and spacing. A scroll step only moves the clip view; a
/// tile's change updates only that tile's small view graph.
enum TileGridAppKit {
    static let enabled = UserDefaults.standard.object(forKey: "tileGridAppKit") as? Bool ?? true   // 2.9.6: on by default (승훈, frozen A/B: scroll hitches 908 → 24)
}

struct AppKitTileGrid: NSViewRepresentable {
    let engine: SwitcherEngine
    let folded: [InputSource]
    let expanded: [InputSource]
    @Binding var sheet: SheetRequest?
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let dockLeft: Bool
    /// Fills the document view behind the tiles: the area's right-click menu and file drop.
    let backdrop: AnyView

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.borderType = .noBorder
        sv.contentView.drawsBackground = false
        let doc = AppKitTileDocView()
        sv.documentView = doc
        update(doc)
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        if let doc = sv.documentView as? AppKitTileDocView { update(doc) }
    }

    private func update(_ doc: AppKitTileDocView) {
        let engine = engine, sheet = $sheet, dockLeft = dockLeft
        doc.setBackdrop(AnyView(backdrop.environment(engine).environment(\.colorScheme, .dark)))
        doc.minWidth = minWidth
        doc.maxWidth = maxWidth
        doc.setRail(folded.isEmpty ? nil : AnyView(FoldedRail(engine: engine, folded: folded, sheet: sheet)))
        doc.setTiles(expanded.map { input in
            (input.id, AnyView(InputBox(input: input, number: engine.number(of: input), sheet: sheet, compactDock: dockLeft)))
        }, engine: engine)
    }
}

/// Flipped document view: the rail at the left (as tall as the tiles), tiles in adaptive columns, 6 pt padding and
/// spacing — the SwiftUI grid's geometry.
final class AppKitTileDocView: NSView {
    var minWidth: CGFloat = 214 { didSet { if minWidth != oldValue { needsLayout = true } } }
    var maxWidth: CGFloat = 260 { didSet { if maxWidth != oldValue { needsLayout = true } } }
    private let pad: CGFloat = 6, gap: CGFloat = 6, railWidth: CGFloat = 54
    private var order: [UUID] = []
    private var tiles: [UUID: NSHostingController<AnyView>] = [:]
    private var heights: [UUID: CGFloat] = [:]
    private var rail: NSHostingController<AnyView>?
    private var railIdeal: CGFloat = 0
    private var measuredWidth: CGFloat = -1

    override var isFlipped: Bool { true }

    /// Wraps a tile at its ideal height for the width it is given (the host's frame is set to that height) and
    /// reports that height when it changes (fold, compact, a strip appearing).
    private func wrap(_ v: AnyView, engine: SwitcherEngine?, onHeight: @escaping (CGFloat) -> Void) -> AnyView {
        var w = AnyView(v.fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in onHeight(h) }
            .environment(\.colorScheme, .dark))
        if let engine { w = AnyView(w.environment(engine)) }
        return w
    }

    private func makeHost(_ root: AnyView) -> NSHostingController<AnyView> {
        let c = NSHostingController(rootView: root)
        c.sizingOptions = []
        c.view.translatesAutoresizingMaskIntoConstraints = true
        addSubview(c.view)
        return c
    }

    private var backdrop: NSHostingController<AnyView>?
    func setBackdrop(_ view: AnyView) {
        if let b = backdrop { b.rootView = view; return }
        let c = NSHostingController(rootView: view)
        c.sizingOptions = []
        c.view.translatesAutoresizingMaskIntoConstraints = true
        addSubview(c.view, positioned: .below, relativeTo: nil)
        backdrop = c
        needsLayout = true
    }

    func setRail(_ view: AnyView?) {
        guard let view else {
            if let r = rail { r.view.removeFromSuperview(); rail = nil; needsLayout = true }
            return
        }
        // The rail fills its frame (as tall as the tiles, as in the SwiftUI HStack); a hidden copy at its ideal
        // height reports how tall its own content is.
        let probe = wrap(view, engine: nil) { [weak self] h in
            guard let self, abs(self.railIdeal - h) > 0.5 else { return }
            self.railIdeal = h; self.needsLayout = true
        }
        let root = AnyView(ZStack(alignment: .top) {
            probe.hidden().allowsHitTesting(false)
            view.environment(\.colorScheme, .dark)
        }.frame(maxHeight: .infinity, alignment: .top))
        if let r = rail { r.rootView = root } else { rail = makeHost(root); needsLayout = true }
    }

    func setTiles(_ list: [(UUID, AnyView)], engine: SwitcherEngine) {
        let ids = list.map(\.0)
        for (id, c) in tiles where !ids.contains(id) {
            c.view.removeFromSuperview()
            tiles.removeValue(forKey: id)
            heights.removeValue(forKey: id)
        }
        for (id, view) in list {
            let root = wrap(view, engine: engine) { [weak self] h in
                guard let self, abs((self.heights[id] ?? -1) - h) > 0.5 else { return }
                self.heights[id] = h; self.needsLayout = true
            }
            if let c = tiles[id] { c.rootView = root } else { tiles[id] = makeHost(root) }
        }
        if ids != order { order = ids; needsLayout = true }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let clip = superview as? NSClipView {
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipResized), name: NSView.frameDidChangeNotification, object: clip)
        }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func clipResized(_ n: Notification) { needsLayout = true }

    private func columns(_ avail: CGFloat) -> (n: Int, w: CGFloat) {
        let width = avail.isFinite && avail > 0 ? avail : minWidth
        let n = max(1, Int((width + gap) / (minWidth + gap)))
        let w = min(maxWidth, max(minWidth, (width - gap * CGFloat(n - 1)) / CGFloat(n)))
        return (n, w)
    }

    override func layout() {
        super.layout()
        guard let clip = superview as? NSClipView else { return }
        let width = clip.bounds.width
        let x0 = pad + (rail != nil ? railWidth + gap : 0)
        let (n, w) = columns(width - x0 - pad)
        if w != measuredWidth {
            // width changed: measure every tile once at the new column width (later changes come from the tiles)
            measuredWidth = w
            for (id, c) in tiles { heights[id] = c.sizeThatFits(in: CGSize(width: w, height: .greatestFiniteMagnitude)).height }
        }
        var y = pad, row = 0
        while row * n < order.count {
            var rowH: CGFloat = 0
            for col in 0..<n {
                let i = row * n + col
                guard i < order.count, let c = tiles[order[i]] else { continue }
                let h = heights[order[i]] ?? c.sizeThatFits(in: CGSize(width: w, height: .greatestFiniteMagnitude)).height
                heights[order[i]] = h
                let f = NSRect(x: x0 + CGFloat(col) * (w + gap), y: y, width: w, height: h).integral
                if c.view.frame != f { c.view.frame = f }
                rowH = max(rowH, h)
            }
            y += rowH + gap
            row += 1
        }
        let gridH = order.isEmpty ? 0 : y - gap - pad
        if let r = rail {
            let f = NSRect(x: pad, y: pad, width: railWidth, height: max(railIdeal, gridH)).integral
            if r.view.frame != f { r.view.frame = f }
        }
        let contentH = max(gridH, rail != nil ? railIdeal : 0)
        let total = max(clip.bounds.height, max(120, contentH + pad * 2))
        let size = NSSize(width: width, height: total)
        if frame.size != size { setFrameSize(size) }
        if let b = backdrop, b.view.frame != bounds { b.view.frame = bounds }
    }
}
