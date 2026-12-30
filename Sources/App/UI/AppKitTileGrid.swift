import SwiftUI
import AppKit

/// 2.9.6 option "AppKit tile grid" (`defaults write <bundle id> tileGridAppKit -bool true`, read at launch; ON by default since 2.9.6 — `-bool false` = the SwiftUI LazyVGrid as before; was off by
/// default). A profile of the input area showed every scroll step running a SwiftUI graph update with LazyVGrid
/// placement (measureBackwards over the tiles) and the ScrollView's content size. Here the input area is an
/// NSScrollView whose document view holds one NSHostingController per tile (and one for the folded-inputs rail),
/// laid out by hand in the same adaptive columns, padding and spacing. A scroll step only moves the clip view; a
/// tile's change updates only that tile's small view graph.
enum TileGridAppKit {
    static let key = "tileGridAppKit"      // Settings › Engine › Input tiles (2.9.6)
    static let enabled = UserDefaults.standard.object(forKey: key) as? Bool ?? true   // 2.9.6: on by default (승훈, frozen A/B: scroll hitches 908 → 24)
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
        // Overlay scroller, as the SwiftUI ScrollView draws it over the tiles: the tiles get the full width (the same
        // column count as the SwiftUI grid) and a scroller showing or hiding never changes the width.
        sv.scrollerStyle = .overlay
        sv.borderType = .noBorder
        sv.contentView.drawsBackground = false
        let doc = AppKitTileDocView()
        sv.documentView = doc
        // The backdrop's content never changes (engine and the drop-target binding are stable): set it once.
        doc.setBackdrop(AnyView(backdrop.environment(engine).environment(\.colorScheme, .dark)))
        update(doc)
        return sv
    }

    func sizeThatFits(_ p: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? { FillSize.of(p) }
    func updateNSView(_ sv: NSScrollView, context: Context) {
        if let doc = sv.documentView as? AppKitTileDocView { update(doc) }
    }

    static func dismantleNSView(_ sv: NSScrollView, coordinator: ()) {
        (sv.documentView as? AppKitTileDocView)?.tearDown()
    }

    private func update(_ doc: AppKitTileDocView) {
        let engine = engine, sheet = $sheet, dockLeft = dockLeft
        doc.minWidth = minWidth
        doc.maxWidth = maxWidth
        // Rail and tiles get a new root view only when what they are built from changed (identity, number, dock):
        // a parent update otherwise costs nothing per tile. Everything else a tile shows it observes itself.
        let railKey = folded.map { AppKitTileDocView.Key(input: $0, number: engine.number(of: $0), dockLeft: false) }
        doc.setRail(folded.isEmpty ? nil : railKey) {
            AnyView(FoldedRail(engine: engine, folded: folded, sheet: sheet))
        }
        doc.setTiles(expanded.map { input in
            let key = AppKitTileDocView.Key(input: input, number: engine.number(of: input), dockLeft: dockLeft)
            return (key, { AnyView(InputBox(input: input, number: key.number, sheet: sheet, compactDock: dockLeft)) })
        }, engine: engine)
    }
}

/// Flipped document view: the rail at the left (as tall as the tiles), tiles in adaptive columns, 6 pt padding and
/// spacing — the SwiftUI grid's geometry.
final class AppKitTileDocView: NSView {
    /// What a tile's root view is built from. A tile whose key is unchanged keeps its view graph.
    struct Key: Equatable {
        let id: UUID
        let object: ObjectIdentifier
        let number: Int
        let dockLeft: Bool
        init(input: InputSource, number: Int, dockLeft: Bool) {
            id = input.id; object = ObjectIdentifier(input); self.number = number; self.dockLeft = dockLeft
        }
    }

    var minWidth: CGFloat = 214 { didSet { if minWidth != oldValue { needsLayout = true } } }
    var maxWidth: CGFloat = 260 { didSet { if maxWidth != oldValue { needsLayout = true } } }
    private let pad: CGFloat = 6, gap: CGFloat = 6, railWidth: CGFloat = 54
    /// Room under the last row at the scroll end: the glass bottom bar floats over the input area's bottom edge,
    /// so without it the last row's Cut / Loop and bus buttons stay under the bar.
    static let bottomBarInset: CGFloat = 48
    private var order: [UUID] = []
    private var tiles: [UUID: NSHostingController<AnyView>] = [:]
    private var keys: [UUID: Key] = [:]
    private var heights: [UUID: CGFloat] = [:]
    private var rail: NSHostingController<AnyView>?
    private var railKey: [Key] = []
    private var railIdeal: CGFloat = 0
    private var measuredWidth: CGFloat = -1
    private var inLayout = false
    private var relayoutQueued = false
    private var lastClipSize: NSSize = .zero
    /// 3.0.7: while the window is being resized the tiles keep their size and only move to other columns; laying out
    /// every tile again cost about 2 ms per tile on every step, so a window with many inputs grew in jerks. The tiles
    /// take their new width once the size has been still for a moment (or the mouse is let go).
    private var lastAvail: CGFloat = -1
    private var lastAvailChange: CFTimeInterval = 0
    private var usedLimits: (CGFloat, CGFloat) = (0, 0)
    private var settle: Timer?
    private var reordered = false           // a tile came back into the window: behind the others in `subviews`
    private static let still: CFTimeInterval = 0.15

    override var isFlipped: Bool { true }

    /// A height report or a frame change that arrives while laying out asks for one more pass afterwards instead of
    /// re-entering layout().
    private func invalidate() {
        if !inLayout { needsLayout = true; return }
        guard !relayoutQueued else { return }
        relayoutQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.relayoutQueued = false
            self.needsLayout = true
        }
    }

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

    /// Takes a host out: its SwiftUI graph is dismantled first (MonitorView leaves the display loop, onDisappear
    /// runs), then the view leaves the hierarchy and the controller is released with the last reference.
    private func release(_ c: NSHostingController<AnyView>) {
        if c.view.superview == nil { addSubview(c.view) }     // out of sight during a resize: its views end as usual
        c.rootView = AnyView(EmptyView())
        c.view.removeFromSuperview()
    }

    private var backdrop: NSHostingController<AnyView>?
    func setBackdrop(_ view: AnyView) {
        if let b = backdrop { b.rootView = view; return }
        let c = NSHostingController(rootView: view)
        c.sizingOptions = []
        c.view.translatesAutoresizingMaskIntoConstraints = true
        addSubview(c.view, positioned: .below, relativeTo: nil)
        backdrop = c
        invalidate()
    }

    func setRail(_ key: [Key]?, make: () -> AnyView) {
        guard let key else {
            if let r = rail { release(r); rail = nil; railKey = []; railIdeal = 0; invalidate() }
            return
        }
        guard rail == nil || key != railKey else { return }
        railKey = key
        let view = make()
        // The rail fills its frame (as tall as the tiles, as in the SwiftUI HStack); a hidden copy at its ideal
        // height reports how tall its own content is.
        let probe = wrap(view, engine: nil) { [weak self] h in
            guard let self, abs(self.railIdeal - h) > 0.5 else { return }
            self.railIdeal = h; self.invalidate()
        }
        let root = AnyView(ZStack(alignment: .top) {
            probe.hidden().allowsHitTesting(false)
            view.environment(\.colorScheme, .dark)
        }.frame(maxHeight: .infinity, alignment: .top))
        if let r = rail { r.rootView = root } else { rail = makeHost(root); invalidate() }
    }

    func setTiles(_ list: [(Key, () -> AnyView)], engine: SwitcherEngine) {
        let ids = list.map(\.0.id)
        let live = Set(ids)
        for (id, c) in tiles where !live.contains(id) {
            release(c)
            tiles.removeValue(forKey: id)
            keys.removeValue(forKey: id)
            heights.removeValue(forKey: id)
        }
        for (key, make) in list {
            let id = key.id
            if tiles[id] != nil, keys[id] == key { continue }   // unchanged: keep the tile's view graph
            keys[id] = key
            let root = wrap(make(), engine: engine) { [weak self] h in
                guard let self, abs((self.heights[id] ?? -1) - h) > 0.5 else { return }
                self.heights[id] = h; self.invalidate()
            }
            if let c = tiles[id] { c.rootView = root } else { tiles[id] = makeHost(root); heights[id] = nil; invalidate() }
        }
        if ids != order { order = ids; invalidate() }
    }

    /// Releases every hosted view (the representable is going away).
    func tearDown() {
        settle?.invalidate(); settle = nil
        for c in tiles.values { release(c) }
        tiles.removeAll(); keys.removeAll(); heights.removeAll(); order.removeAll()
        if let r = rail { release(r); rail = nil }
        if let b = backdrop { release(b); backdrop = nil }
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self)
        if let clip = superview as? NSClipView {
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipResized), name: NSView.frameDidChangeNotification, object: clip)
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipScrolled), name: NSView.boundsDidChangeNotification, object: clip)
            NotificationCenter.default.addObserver(self, selector: #selector(scrollerStyleChanged),
                                                   name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func clipResized(_ n: Notification) {
        guard let clip = superview as? NSClipView, clip.frame.size != lastClipSize else { return }
        invalidate()
    }

    /// A "show scroll bars: always" change in System Settings puts legacy scrollers back: keep the overlay one.
    @objc private func scrollerStyleChanged(_ n: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let sv = self.enclosingScrollView else { return }
            if sv.scrollerStyle != .overlay { sv.scrollerStyle = .overlay }
            self.invalidate()
        }
    }

    /// The width the columns are computed from: the scroll view's whole content width, no scroller counted (the
    /// overlay scroller draws over the tiles). It doesn't change when the scroller appears or hides, so a column
    /// count can't change the height, the scroller, and then the column count again.
    private func gridWidth(_ clip: NSClipView) -> CGFloat {
        guard let sv = enclosingScrollView, sv.frame.width > 0 else { return clip.bounds.width }
        return NSScrollView.contentSize(forFrameSize: sv.frame.size, horizontalScrollerClass: nil, verticalScrollerClass: nil,
                                        borderType: sv.borderType, controlSize: .regular, scrollerStyle: .overlay).width
    }

    private func columns(_ avail: CGFloat) -> (n: Int, w: CGFloat) {
        TileColumns.adaptive(width: avail, minWidth: minWidth, maxWidth: maxWidth, gap: gap)
    }

    /// The columns to use now: the tile width held during a resize, or the ones that belong to this width.
    private func columnsNow(_ avail: CGFloat) -> (n: Int, w: CGFloat) {
        let right = columns(avail), now = CACurrentMediaTime()
        let sameLimits = usedLimits == (minWidth, maxWidth)
        usedLimits = (minWidth, maxWidth)
        let changed = abs(avail - lastAvail) > 0.5
        let resizing = inLiveResize || now - lastAvailChange < Self.still
        if changed { lastAvail = avail; lastAvailChange = now }
        guard sameLimits, resizing, measuredWidth > 0, measuredWidth <= avail, !order.isEmpty,
              changed || settle != nil else {
            settle?.invalidate(); settle = nil
            return right
        }
        if changed || settle == nil {
            settle?.invalidate()
            let t = Timer(timeInterval: Self.still, repeats: false) { [weak self] _ in self?.settleNow() }
            RunLoop.main.add(t, forMode: .common)
            settle = t
        }
        return (max(1, Int((avail + gap) / (measuredWidth + gap))), measuredWidth)
    }

    /// Someone types in this tile (its name): it must stay in the window.
    private func typing(in v: NSView) -> Bool {
        guard let r = window?.firstResponder as? NSView, r !== window?.contentView else { return false }
        return r.isDescendant(of: v)
    }

    private func settleNow() {
        guard settle != nil else { return }
        settle?.invalidate(); settle = nil
        lastAvailChange = 0
        invalidate()
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        settleNow()
    }

    /// While tiles are held out of the window: the ones that are in sight come back. True = some did.
    @discardableResult private func showTilesInSight() -> Bool {
        guard let clip = superview as? NSClipView else { return false }
        let seen = clip.documentVisibleRect.insetBy(dx: 0, dy: -240)
        var some = false
        for c in tiles.values where c.view.superview == nil && c.view.frame.intersects(seen) { addSubview(c.view); some = true }
        if some { reordered = true }
        return some
    }
    @objc private func clipScrolled(_ n: Notification) {
        guard settle != nil, !inLayout else { return }          // only in the moment after a resize
        if showTilesInSight() { invalidate() }
    }

    override func layout() {
        super.layout()
        guard !inLayout, let clip = superview as? NSClipView else { return }
        inLayout = true
        defer { inLayout = false }
        // the window grew or shrank: tiles came into or out of sight without a scroll (checked again below)
        var moved = lastClipSize != clip.frame.size
        lastClipSize = clip.frame.size
        let width = clip.bounds.width
        let x0 = pad + (rail != nil ? railWidth + gap : 0)
        let (n, w) = columnsNow(gridWidth(clip) - x0 - pad)
        if w != measuredWidth {
            // width changed: measure every tile once at the new column width (later changes come from the tiles)
            measuredWidth = w
            for (id, c) in tiles { heights[id] = c.sizeThatFits(in: CGSize(width: w, height: .greatestFiniteMagnitude)).height }
        }
        // held during a resize: tiles out of sight leave the window until it is still, or macOS tells each of them
        // the new window size on every step. Their pictures already rest there; with layer thumbnails or the one
        // Metal view (options) they do not, so there the tiles stay: a source must never notice a resize.
        let held = settle != nil && !TileThumbs.enabled && !TileGrid.enabled, seen = clip.documentVisibleRect.insetBy(dx: 0, dy: -240)
        var y = pad, row = 0
        while row * n < order.count {
            var rowH: CGFloat = 0
            for col in 0..<n {
                let i = row * n + col
                guard i < order.count, let c = tiles[order[i]] else { continue }
                let h = heights[order[i]] ?? c.sizeThatFits(in: CGSize(width: w, height: .greatestFiniteMagnitude)).height
                heights[order[i]] = h
                let f = NSRect(x: x0 + CGFloat(col) * (w + gap), y: y, width: w, height: h).integral
                if c.view.frame != f { c.view.frame = f; moved = true }
                let shown = !held || f.intersects(seen) || typing(in: c.view)
                if shown, c.view.superview == nil { addSubview(c.view); moved = true; reordered = true }
                else if !shown, c.view.superview != nil { c.view.removeFromSuperview() }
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
        let total = max(clip.bounds.height, max(120, contentH + pad * 2 + Self.bottomBarInset))
        let size = NSSize(width: width, height: total)
        if frame.size != size { setFrameSize(size); moved = true }
        if let b = backdrop, b.view.frame != bounds { b.view.frame = bounds }
        // the document may have become shorter than where it was scrolled to: other rows are in sight now
        if held, showTilesInSight() { moved = true }
        if !held, reordered {       // VoiceOver goes by the order of the views: the inputs' order again
            reordered = false
            let place = Dictionary(uniqueKeysWithValues: order.enumerated().compactMap { i, id in tiles[id].map { (ObjectIdentifier($0.view), i) } })
            let was = subviews, now = was.enumerated().sorted { a, b in
                let x = place[ObjectIdentifier(a.element)] ?? -1, y = place[ObjectIdentifier(b.element)] ?? -1
                return x == y ? a.offset < b.offset : x < y
            }.map(\.element)
            if !zip(was, now).allSatisfy({ $0 === $1 }) { subviews = now }
        }
        // A tile that moved (reflow, a tile added or removed, the window resized) without a scroll: its thumbnail's
        // on-screen state is checked again here (a scroll is caught by MonitorLayerView itself). Not per frame.
        if moved {
            for v in MonitorLayerView.tileViews.allObjects where v.window != nil && v.isDescendant(of: self) { v.refreshVisibility() }
        }
    }
}
