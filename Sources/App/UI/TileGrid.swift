import SwiftUI
import AppKit
import Metal
import QuartzCore
import CoreVideo
import os

/// 2.9.6 option "Metal tile grid" (`defaults write <bundle id> tileMetalGrid -bool true`, read at launch, off by
/// default). The input area gets ONE CAMetalLayer behind the scroll content that draws every tile's panel and
/// picture; the tiles themselves keep only their SwiftUI header, buttons and badges (no per-tile Metal layer,
/// no per-tile drawable, no opaque SwiftUI panel). Its own thread and CAMetalDisplayLink: the drawable comes with
/// the vsync callback, so nothing ever waits on `nextDrawable`, and Program / Preview never share its queue.
enum TileGrid {
    static let key = "tileMetalGrid"
    static let enabled = UserDefaults.standard.bool(forKey: key)
}

/// One input's panel + picture rectangles in the grid view (points, y down), set by its two marker views.
final class TileGridSlot {
    struct Geo: Equatable {
        var panel: CGRect?
        var picture: CGRect?
        var radius: CGFloat = 0
        var color = SIMD4<Float>(0, 0, 0, 1)      // premultiplied, in the screen's colour space
    }
    let geo = OSAllocatedUnfairLock(initialState: Geo())
    private let sourceLock = NSLock()
    private var _source: () -> CVPixelBuffer? = { nil }
    private var _placement: () -> VideoAdjust? = { nil }
    func setSource(_ s: @escaping () -> CVPixelBuffer?, placement p: @escaping () -> VideoAdjust?) {
        sourceLock.lock(); _source = s; _placement = p; sourceLock.unlock()
    }
    func sources() -> (() -> CVPixelBuffer?, () -> VideoAdjust?) {
        sourceLock.lock(); defer { sourceLock.unlock() }; return (_source, _placement)
    }
    // display thread only
    var lastFrame: CVPixelBuffer?
    var lastPlacement: VideoAdjust?
}

/// Background of the input area's scroll view (never hit-tested). Draws on its own thread.
final class TileGridView: NSView, CAMetalDisplayLinkDelegate {
    private let metalLayer = CAMetalLayer()
    private var link: CAMetalDisplayLink?
    private let queue: MTLCommandQueue
    private var cache: CVMetalTextureCache?
    private static var picturePipeline: MTLRenderPipelineState?
    private static var plainPipeline: MTLRenderPipelineState?
    private static var panelPipeline: MTLRenderPipelineState?

    /// Main thread: the markers in this view's window (weak), re-asked for their rects on scroll / layout.
    private let markers = NSHashTable<TileGridMarkerView>.weakObjects()
    private weak var observedClip: NSClipView?
    static let views = NSHashTable<TileGridView>.weakObjects()

    /// Main ↔ display thread.
    private struct Shared {
        var slots: [UUID: TileGridSlot] = [:]
        var version = 0          // bumped on any geometry change
        var scale: CGFloat = 2
        var size: CGSize = .zero // drawable, pixels
    }
    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    // display thread only
    private var drawnVersion = -1
    private var lastPoll: CFTimeInterval = 0

    override init(frame: NSRect) {
        queue = MetalContext.shared.device.makeCommandQueue()!
        queue.label = "HongMix.tileGrid"
        super.init(frame: frame)
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, MetalContext.shared.device, nil, &cache)
        metalLayer.device = MetalContext.shared.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
        metalLayer.maximumDrawableCount = 3
        metalLayer.allowsNextDrawableTimeout = true
        metalLayer.needsDisplayOnBoundsChange = false
        metalLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer = metalLayer
        wantsLayer = true
        Self.makePipelines()
        Self.views.add(self)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func makeBackingLayer() -> CALayer { metalLayer }

    private static func makePipelines() {
        guard panelPipeline == nil else { return }
        let ctx = MetalContext.shared
        func make(_ frag: String, blend: Bool) -> MTLRenderPipelineState? {
            guard let f = ctx.library.makeFunction(name: frag) else { return nil }
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = ctx.library.makeFunction(name: "displayVertex")
            d.fragmentFunction = f
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            if blend {
                let a = d.colorAttachments[0]!
                a.isBlendingEnabled = true
                a.sourceRGBBlendFactor = .one
                a.sourceAlphaBlendFactor = .one
                a.destinationRGBBlendFactor = .oneMinusSourceAlpha
                a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? ctx.device.makeRenderPipelineState(descriptor: d)
        }
        picturePipeline = make("tileFragment", blend: false)
        plainPipeline = make("displayFragment", blend: false)
        panelPipeline = make("gridPanelFragment", blend: true)
    }

    // MARK: main thread

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        metalLayer.colorspace = window?.screen?.colorSpace?.cgColorSpace
        updateSize()
        if window != nil {
            startLink()
            for m in TileGridMarkerView.all.allObjects where m.window === window { m.attach() }
        } else {
            stopLink()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        metalLayer.colorspace = window?.screen?.colorSpace?.cgColorSpace
        updateSize()
        reportAll()
    }

    override func layout() {
        super.layout()
        updateSize()
        reportAll()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateSize()
    }

    private func updateSize() {
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        let px = CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
        if metalLayer.drawableSize != px { metalLayer.drawableSize = px }
        shared.withLock { $0.scale = scale; $0.size = px; $0.version &+= 1 }
    }

    func register(_ m: TileGridMarkerView) {
        markers.add(m)
        observe(m.enclosingScrollView?.contentView)
    }

    func unregister(_ m: TileGridMarkerView) { markers.remove(m) }

    private func observe(_ clip: NSClipView?) {
        guard let clip, clip !== observedClip else { return }
        if let old = observedClip { NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: old) }
        observedClip = clip
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipScrolled), name: NSView.boundsDidChangeNotification, object: clip)
    }

    @objc private func clipScrolled(_ n: Notification) { reportAll() }

    private func reportAll() { for m in markers.allObjects { m.report() } }

    func slot(for id: UUID) -> TileGridSlot {
        shared.withLock { s in
            if let x = s.slots[id] { return x }
            let x = TileGridSlot()
            s.slots[id] = x
            return x
        }
    }

    func update(_ id: UUID, _ change: (inout TileGridSlot.Geo) -> Void) {
        let slot = slot(for: id)
        let changed = slot.geo.withLock { g -> Bool in
            let old = g
            change(&g)
            return g != old
        }
        guard changed else { return }
        shared.withLock { s in
            s.version &+= 1
            // both markers gone: forget the slot (the input left the grid or scrolled out of the lazy grid)
            if slot.geo.withLock({ $0.panel == nil && $0.picture == nil }) { s.slots.removeValue(forKey: id) }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        link?.invalidate()
    }

    // MARK: display link

    private func startLink() {
        guard link == nil else { return }
        let l = CAMetalDisplayLink(metalLayer: metalLayer)
        l.delegate = self
        l.preferredFrameLatency = 1
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: TileGridThread.runLoop, forMode: .default)
        link = l
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    /// Grid thread, once per vsync. Draws only when a rect moved (scroll, layout) or a tile has a new picture
    /// (polled at the tile rate); otherwise the drawable is let go and the layer keeps its last image.
    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        autoreleasepool { draw(update) }
    }

    private func draw(_ update: CAMetalDisplayLink.Update) {
        let now = CACurrentMediaTime()
        let (slots, version, scale, size) = shared.withLock { ($0.slots, $0.version, $0.scale, $0.size) }
        let tileFPS = Double(max(1, InputTileRate.fps))
        let geoDirty = version != drawnVersion
        let poll = geoDirty || now - lastPoll >= 1.0 / tileFPS - 0.008
        guard poll else { return }
        lastPoll = now

        let bounds = CGRect(origin: .zero, size: CGSize(width: size.width / scale, height: size.height / scale))
        struct Item { let slot: TileGridSlot; let geo: TileGridSlot.Geo; let frame: CVPixelBuffer?; let placement: VideoAdjust? }
        var items: [Item] = []
        var newPicture = false
        for slot in slots.values {
            let g = slot.geo.withLock { $0 }
            guard (g.panel ?? g.picture).map({ $0.intersects(bounds) }) == true else { continue }
            var frame: CVPixelBuffer?
            var placement: VideoAdjust?
            if let pic = g.picture, pic.intersects(bounds) {
                let (src, place) = slot.sources()
                frame = src()
                placement = place().flatMap { $0.isIdentityPlacement ? nil : $0 }
                if frame !== slot.lastFrame || placement != slot.lastPlacement { newPicture = true }
            }
            items.append(Item(slot: slot, geo: g, frame: frame, placement: placement))
        }
        guard geoDirty || newPicture, let cache, let cmd = queue.makeCommandBuffer() else { return }

        let drawable = update.drawable
        let target = drawable.texture
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = target
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].storeAction = .store
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
        let tw = Double(target.width), th = Double(target.height)
        var keep: [CVMetalTexture] = []

        /// Viewport + scissor for a rect in points; nil when it is off the drawable.
        func clip(_ r: CGRect) -> (MTLViewport, CGSize)? {
            // a rect from a view mid-layout can be non-finite: Int() below would trap
            guard r.minX.isFinite, r.minY.isFinite, r.width.isFinite, r.height.isFinite else { return nil }
            let x = Double(r.minX * scale).rounded(), y = Double(r.minY * scale).rounded()
            let w = Double(r.width * scale).rounded(), h = Double(r.height * scale).rounded()
            guard w >= 1, h >= 1 else { return nil }
            let sx = max(0, x), sy = max(0, y), ex = min(tw, x + w), ey = min(th, y + h)
            guard ex > sx, ey > sy else { return nil }
            enc.setViewport(MTLViewport(originX: x, originY: y, width: w, height: h, znear: 0, zfar: 1))
            enc.setScissorRect(MTLScissorRect(x: Int(sx), y: Int(sy), width: Int(ex - sx), height: Int(ey - sy)))
            return (MTLViewport(originX: x, originY: y, width: w, height: h, znear: 0, zfar: 1), CGSize(width: w, height: h))
        }

        for it in items {
            if let p = it.geo.panel, let panel = Self.panelPipeline, let (_, px) = clip(p) {
                enc.setRenderPipelineState(panel)
                var color = it.geo.color
                var sz = SIMD4<Float>(Float(px.width), Float(px.height), Float(it.geo.radius * scale), 0)
                enc.setFragmentBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                enc.setFragmentBytes(&sz, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            guard let pic = it.geo.picture, let (_, px) = clip(pic) else { continue }
            if let pb = it.frame, let tex = MetalContext.sourceTextures(for: pb, cache: cache) {
                keep.append(contentsOf: tex.keep)
                var lp: LayerParams
                if let a = it.placement, let pipe = Self.picturePipeline {
                    var pa = a
                    pa.resetColor(); pa.keyOn = false; pa.alpha = 1
                    lp = pa.layerParams(premultiplied: false)
                    lp.has = 1
                    lp.srcW = Float(tex.width); lp.srcH = Float(tex.height)
                    lp.showMatte = 0
                    enc.setRenderPipelineState(pipe)
                } else if let pipe = Self.plainPipeline {
                    lp = LayerParams()
                    enc.setRenderPipelineState(pipe)
                } else { continue }
                enc.setFragmentTexture(tex.luma, index: 0)
                enc.setFragmentTexture(tex.chroma ?? tex.luma, index: 1)
                var fit = SIMD4<Float>(Float(tex.width), Float(tex.height), Float(px.width), Float(px.height))
                enc.setFragmentBytes(&fit, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                lp.yuv = tex.yuv
                enc.setFragmentBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 1)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                ScrollBench.noteTileDraw(ObjectIdentifier(it.slot), now)
            } else if let panel = Self.panelPipeline {
                // no picture yet: black, as the tile's MonitorView background
                enc.setRenderPipelineState(panel)
                var color = SIMD4<Float>(0, 0, 0, 1)
                var sz = SIMD4<Float>(Float(px.width), Float(px.height), 0, 0)
                enc.setFragmentBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                enc.setFragmentBytes(&sz, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            it.slot.lastFrame = it.frame
            it.slot.lastPlacement = it.placement
        }
        enc.endEncoding()
        drawnVersion = version
        cmd.addCompletedHandler { _ in _ = keep }
        cmd.present(drawable)
        cmd.commit()
    }
}

/// The grid's own thread with a run loop for its CAMetalDisplayLink (never the main thread).
private enum TileGridThread {
    static let runLoop: RunLoop = {
        let lock = NSLock()
        var rl: RunLoop?
        let ready = DispatchSemaphore(value: 0)
        let t = Thread {
            RunLoop.current.add(NSMachPort(), forMode: .default)     // keeps the run loop alive
            lock.lock(); rl = RunLoop.current; lock.unlock()
            ready.signal()
            while true { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        t.name = "HongMix.tileGrid"
        t.qualityOfService = .userInteractive
        t.start()
        // 2.9.6: never wait forever on the main thread (a starved / stuck thread start would freeze the UI)
        _ = ready.wait(timeout: .now() + 1)
        lock.lock(); let got = rl; lock.unlock()
        if let got { return got }
        AppLog.error("Tile grid: its thread did not start within 1 s; the tile display link runs on the main run loop")
        return RunLoop.main
    }()
}

/// Invisible marker inside a tile: reports its rect (the tile's panel, or its picture area) to the grid view.
final class TileGridMarkerView: NSView {
    enum Role { case panel, picture }
    static let all = NSHashTable<TileGridMarkerView>.weakObjects()
    let id: UUID
    let role: Role
    var radius: CGFloat = 0
    var color = SIMD4<Float>(0, 0, 0, 1)
    private weak var input: InputSource?
    private weak var grid: TileGridView?
    private var demandOn = false

    init(input: InputSource, role: Role) {
        self.id = input.id
        self.role = role
        self.input = input
        super.init(frame: .zero)
        Self.all.add(self)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { attach() } else { detach() }
    }

    override func layout() { super.layout(); report() }
    override func setFrameOrigin(_ p: NSPoint) { super.setFrameOrigin(p); report() }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); report() }

    /// The grid view of this window (it may arrive after the marker: it then calls attach() itself).
    func attach() {
        guard let window else { return }
        if grid?.window !== window {
            // one input area per window (the main window's InputGrid)
            grid = TileGridView.views.allObjects.first { $0.window === window }
        }
        guard let grid, let input else { return }
        grid.register(self)
        resolveColor()
        if role == .picture {
            grid.slot(for: id).setSource({ [weak input] in input?.monitorFrame() },
                                         placement: { [weak input] in input?.videoAdjust })
            if !demandOn { demandOn = true; input.setInputTileVisible(true) }
        }
        report()
    }

    /// The panel colour, in the colour space of the screen the grid draws for (main thread; on attach / update).
    var swiftColor: Color = .black
    func resolveColor() {
        guard role == .panel else { return }
        let space = window?.screen?.colorSpace ?? NSColorSpace.sRGB
        if let c = NSColor(swiftColor).usingColorSpace(space) {
            let a = Float(c.alphaComponent)
            color = SIMD4<Float>(Float(c.redComponent) * a, Float(c.greenComponent) * a, Float(c.blueComponent) * a, a)
        }
    }

    func detach() {
        if demandOn { demandOn = false; input?.setInputTileVisible(false) }
        guard let grid else { return }
        grid.unregister(self)
        let role = role
        grid.update(id) { g in if role == .panel { g.panel = nil } else { g.picture = nil } }
        self.grid = nil
    }

    func report() {
        guard let grid, window != nil, window === grid.window else { return }
        let r = convert(bounds, to: grid)
        let role = role, radius = radius, color = color
        grid.update(id) { g in
            if role == .panel { g.panel = r; g.radius = radius; g.color = color } else { g.picture = r }
        }
    }
}

/// SwiftUI side of a marker: the tile's panel background (role .panel) or its picture area (role .picture).
struct TileGridMarker: NSViewRepresentable {
    let input: InputSource
    let role: TileGridMarkerView.Role
    var radius: CGFloat = 0
    var color: Color = .black

    func makeNSView(context: Context) -> TileGridMarkerView {
        let v = TileGridMarkerView(input: input, role: role)
        apply(v)
        return v
    }

    func sizeThatFits(_ p: ProposedViewSize, nsView: TileGridMarkerView, context: Context) -> CGSize? { FillSize.of(p) }
    func updateNSView(_ v: TileGridMarkerView, context: Context) {
        apply(v)
        v.report()
    }

    private func apply(_ v: TileGridMarkerView) {
        v.radius = radius
        v.swiftColor = color
        v.resolveColor()
    }

    static func dismantleNSView(_ v: TileGridMarkerView, coordinator: ()) { v.detach() }
}

/// SwiftUI host of the grid view (the input area's scroll view background).
struct TileGridHost: NSViewRepresentable {
    func makeNSView(context: Context) -> TileGridView { TileGridView(frame: .zero) }
    func sizeThatFits(_ p: ProposedViewSize, nsView: TileGridView, context: Context) -> CGSize? { FillSize.of(p) }
    func updateNSView(_ v: TileGridView, context: Context) {}
}

/// 2.9.6 option "tiles made once" (`defaults write <bundle id> tileGridEager -bool true`, read at launch, off by
/// default). The input area's LazyVGrid builds and tears down whole InputBoxes (menus, @AppStorage, bevels) as rows
/// scroll in and out: that is the main-thread work on every scroll step. This layout places every tile once, with
/// the same adaptive columns, so scrolling only moves layers (SwiftUI does not lay out again on a scroll offset).
/// Off-screen tiles still leave the display loop and drop their thumbnail demand (MonitorLayerView.visibleRect).
enum TileFlow {
    static let key = "tileGridEager"
    static let enabled = UserDefaults.standard.bool(forKey: key)
}

/// Adaptive columns as `GridItem(.adaptive(minimum:maximum:))`: as many as fit at `minWidth`, each as wide as the
/// width allows up to `maxWidth`, rows top-aligned and as tall as their tallest tile.
struct TileFlowLayout: Layout {
    var minWidth: CGFloat
    var maxWidth: CGFloat
    var spacing: CGFloat

    private func columns(_ proposed: CGFloat) -> (n: Int, w: CGFloat) {
        // An unspecified/infinite proposal (SwiftUI sizing probes) must not reach Int(): it traps.
        let width = proposed.isFinite && proposed > 0 ? proposed : minWidth
        let n = max(1, Int((width + spacing) / (minWidth + spacing)))
        let w = min(maxWidth, max(minWidth, (width - spacing * CGFloat(n - 1)) / CGFloat(n)))
        return (n, w)
    }

    private func rows(_ subviews: Subviews, n: Int, w: CGFloat) -> [CGFloat] {
        var out: [CGFloat] = []
        var i = 0
        while i < subviews.count {
            var h: CGFloat = 0
            for j in i..<min(subviews.count, i + n) {
                h = max(h, subviews[j].sizeThatFits(ProposedViewSize(width: w, height: nil)).height)
            }
            out.append(h)
            i += n
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let avail = proposal.width ?? minWidth
        let (n, w) = columns(avail)
        let r = rows(subviews, n: n, w: w)
        let used = CGFloat(min(n, subviews.count))
        let natural = used * w + (used - 1) * spacing
        let pw = proposal.width ?? natural
        return CGSize(width: pw.isFinite ? pw : natural,
                      height: r.reduce(0, +) + spacing * CGFloat(max(0, r.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (n, w) = columns(bounds.width)
        let r = rows(subviews, n: n, w: w)
        var y = bounds.minY
        for (row, h) in r.enumerated() {
            for col in 0..<n {
                let i = row * n + col
                guard i < subviews.count else { break }
                subviews[i].place(at: CGPoint(x: bounds.minX + CGFloat(col) * (w + spacing), y: y), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: w, height: nil))
            }
            y += h + spacing
        }
    }
}
