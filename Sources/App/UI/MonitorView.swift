import SwiftUI
import AppKit
import Metal
import QuartzCore
import CoreVideo
import IOSurface
import os

/// On-screen monitors (Preview, Output, input thumbnails, fullscreen) are drawn by one background
/// display thread straight into CAMetalLayers. Nothing here runs on the main thread, so the UI,
/// web pages and buttons never make the monitors stutter (and vice versa).
final class MonitorRenderer {
    private static var sharedPipeline: MTLRenderPipelineState?
    private static var tilePipeline: MTLRenderPipelineState?
    private static var drawCount = 0
    private(set) static var drawsPerSecond = 0
    static func publishDrawStats() {
        MonitorDisplayLoop.shared.lock.lock()
        drawsPerSecond = drawCount
        drawCount = 0
        MonitorDisplayLoop.shared.lock.unlock()
    }

    let layer: CAMetalLayer
    var countDraws = false
    var fps: Int
    private let lock = NSLock()
    private var _source: () -> CVPixelBuffer?
    /// Optional: place the frame like Program does (input tiles). nil = plain fit.
    private var _placement: (() -> VideoAdjust?)?
    private var lastPlacement: VideoAdjust?
    var placement: (() -> VideoAdjust?)? {
        get { lock.lock(); defer { lock.unlock() }; return _placement }
        set { lock.lock(); _placement = newValue; lock.unlock() }
    }
    /// Input Settings preview: also show colour correction, colour key and opacity (tiles leave them off).
    private var _premultiplied: (() -> Bool)?
    /// fullLook: whether the source frame is premultiplied (an input's composed frame is), as in Program.
    var premultiplied: (() -> Bool)? {
        get { lock.lock(); defer { lock.unlock() }; return _premultiplied }
        set { lock.lock(); _premultiplied = newValue; lock.unlock() }
    }
    private var _fullLook = false
    var fullLook: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _fullLook }
        set { lock.lock(); _fullLook = newValue; lock.unlock() }
    }
    /// Key tab: draw the alpha as black / white (tuning a key).
    private var _showMatte = false
    private var lastShowMatte = false
    var showMatte: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _showMatte }
        set { lock.lock(); _showMatte = newValue; lock.unlock() }
    }
    /// 2.9.5: input tiles hold their picture while the tile area scrolls (option, TileScroll).
    var pausesWhileScrolling = false
    /// 2.9.6: an input tile (drawn after Program / Preview and the other monitors, in its own command buffer).
    var isTile = false
    /// 2.9.5 `tileLayerThumbs`: draw into a small IOSurface ring and hand it to this plain CALayer as its
    /// contents (display thread, no CAMetalLayer drawable to wait for, no main-thread work per frame).
    let contentsLayer: CALayer?
    private var thumbRing: [(surface: IOSurface, texture: MTLTexture)] = []
    private var thumbRingSize: CGSize = .zero
    private var thumbNext = 0
    private let thumbInFlight = OSAllocatedUnfairLock(initialState: false)
    /// Main thread → display thread: the tile is inside the visible part of its scroll view, and since when it is not.
    private let onScreen = OSAllocatedUnfairLock(initialState: (visible: true, since: CFTimeInterval(0)))
    func setOnScreen(_ v: Bool) {
        let now = CACurrentMediaTime()
        onScreen.withLock { if $0.visible != v { $0 = (v, now) } }
    }
    /// #153: the window sits minimized in the Dock (main thread → display thread): draw twice a second, not 60×.
    /// Never stopped and the sources keep running, so the full rate starts again with the picture of that moment.
    private let inDock = OSAllocatedUnfairLock(initialState: false)
    func setInDock(_ v: Bool) { inDock.withLock { $0 = v } }
    /// Colour space of the screen the tile is on (main thread sets it, as CGColorSpace's property list): the
    /// surfaces carry it, so the picture looks as on the CAMetalLayer path, which leaves colour unmatched there.
    private let thumbColorLock = NSLock()
    private var thumbColorSpace: CFPropertyList?
    func setColorSpace(_ plist: CFPropertyList?) {
        thumbColorLock.lock(); thumbColorSpace = plist; thumbColorLock.unlock()
    }
    private var _size: CGSize = .zero
    private var lastFrame: CVPixelBuffer?
    private var lastSize: CGSize = .zero
    private var lastDraw: CFTimeInterval = 0

    var source: () -> CVPixelBuffer? {
        get { lock.lock(); defer { lock.unlock() }; return _source }
        set { lock.lock(); _source = newValue; lock.unlock() }
    }

    /// Set from the main thread on layout.
    func setDrawableSize(_ s: CGSize) {
        lock.lock()
        _size = s
        lock.unlock()
    }

    init(layer: CAMetalLayer, fps: Int, contentsLayer: CALayer? = nil, source: @escaping () -> CVPixelBuffer?) {
        self.layer = layer
        self.contentsLayer = contentsLayer
        self.fps = fps
        self._source = source
        let ctx = MetalContext.shared
        if MonitorRenderer.sharedPipeline == nil {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = ctx.library.makeFunction(name: "displayVertex")
            desc.fragmentFunction = ctx.library.makeFunction(name: "displayFragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            MonitorRenderer.sharedPipeline = try? ctx.device.makeRenderPipelineState(descriptor: desc)
        }
        if MonitorRenderer.tilePipeline == nil, let f = ctx.library.makeFunction(name: "tileFragment") {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = ctx.library.makeFunction(name: "displayVertex")
            desc.fragmentFunction = f
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            MonitorRenderer.tilePipeline = try? ctx.device.makeRenderPipelineState(descriptor: desc)
        }
    }

    /// Display thread. Encodes into `cmd` if there is something new to show.
    func render(into cmd: MTLCommandBuffer, cache: CVMetalTextureCache, now: CFTimeInterval, keep: inout [CVMetalTexture],
                assign: inout [(MonitorRenderer, IOSurface)]) -> CAMetalDrawable? {
        lock.lock()
        let size = _size
        let src = _source
        let placementSource = _placement
        let full = _fullLook
        let premulSource = _premultiplied
        let matte = _showMatte
        lock.unlock()
        guard size.width >= 2, size.height >= 2, let pipeline = MonitorRenderer.sharedPipeline else { return nil }
        // 2.9.6: half a 60 Hz vsync of slack (was 2 ms): a frame that is due now is not pushed a whole vsync
        // later, which made 30 fps tiles step 33 / 50 / 66 ms
        if fps < 50 && now - lastDraw < 1.0 / Double(max(1, fps)) - 0.008 { return nil }
        // #153: outputs (fullscreen, display map, output windows: 120 fps monitors) are never slowed
        if fps < 100, lastFrame != nil, now - lastDraw < 0.5, inDock.withLock({ $0 }) { return nil }
        if pausesWhileScrolling, lastFrame != nil, size == lastSize, TileScroll.holding(now) { return nil }
        if contentsLayer != nil {
            // off screen for more than 0.2 s (hysteresis: a tile at the edge of a scroll keeps drawing): skip
            let vis = onScreen.withLock { $0 }
            if !vis.visible && now - vis.since > 0.2 && lastFrame != nil { return nil }
            if thumbInFlight.withLock({ $0 }) { return nil }      // the last thumbnail is still on the GPU
        }
        let frame = src()
        let placement = placementSource?().flatMap { $0.isIdentityPlacement && !full ? nil : $0 }
        if let f = frame, f === lastFrame, size == lastSize, placement == lastPlacement, matte == lastShowMatte { return nil }   // nothing new
        if frame == nil && lastFrame == nil && size == lastSize { return nil }
        var drawable: CAMetalDrawable?
        var thumbSurface: IOSurface?
        let target: MTLTexture
        if contentsLayer != nil {
            guard let t = nextThumbTarget(size) else { return nil }
            target = t.texture
            thumbSurface = t.surface
        } else {
            if layer.drawableSize != size { layer.drawableSize = size }
            guard let d = layer.nextDrawable() else { return nil }
            drawable = d
            target = d.texture
        }
        let tw = Float(target.width), th = Float(target.height)
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = target
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].storeAction = .store
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return nil }
        if let pb = frame, let tex = MetalContext.sourceTextures(for: pb, cache: cache) {
            keep.append(contentsOf: tex.keep)
            var lp: LayerParams
            if let a = placement, let tile = MonitorRenderer.tilePipeline {
                // Same placement maths as Program. Tiles leave colour/key off (quick, readable); the Input
                // Settings preview (fullLook) keeps them, with the frame's alpha read as Program reads it.
                var pa = a
                if !full { pa.resetColor(); pa.keyOn = false; pa.alpha = 1 }
                lp = pa.layerParams(premultiplied: full && (premulSource?() ?? false))
                lp.has = 1
                lp.srcW = Float(tex.width); lp.srcH = Float(tex.height)
                lp.showMatte = matte ? 1 : 0
                enc.setRenderPipelineState(tile)
            } else {
                lp = LayerParams()
                enc.setRenderPipelineState(pipeline)
            }
            enc.setFragmentTexture(tex.luma, index: 0)
            enc.setFragmentTexture(tex.chroma ?? tex.luma, index: 1)
            var fit = SIMD4<Float>(Float(tex.width), Float(tex.height), tw, th)
            enc.setFragmentBytes(&fit, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            lp.yuv = tex.yuv
            enc.setFragmentBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        enc.endEncoding()
        lastFrame = frame
        lastSize = size
        lastPlacement = placement
        lastShowMatte = matte
        lastDraw = now
        if isTile { ScrollBench.noteTileDraw(ObjectIdentifier(self), now) }
        if countDraws {
            MonitorDisplayLoop.shared.lock.lock()
            MonitorRenderer.drawCount += 1
            MonitorDisplayLoop.shared.lock.unlock()
        }
        if let s = thumbSurface {
            thumbInFlight.withLock { $0 = true }
            assign.append((self, s))
        }
        return drawable
    }

    /// Display thread, after the GPU finished the thumbnail: show it. One transaction for all tiles of a frame.
    static func showThumbnails(_ list: [(MonitorRenderer, IOSurface)]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (r, s) in list { r.contentsLayer?.contents = s }
        CATransaction.commit()
        for (r, _) in list { r.thumbInFlight.withLock { $0 = false } }
    }

    /// Display thread: the next surface of a 3-deep ring at the tile's size (at most 480 px wide). The one shown
    /// now and the one before it are never drawn into (the ring is 3 and a frame waits for the last one's GPU).
    private func nextThumbTarget(_ size: CGSize) -> (surface: IOSurface, texture: MTLTexture)? {
        let scale = min(1, 480 / max(1, size.width))
        let want = CGSize(width: max(2, (size.width * scale).rounded()), height: max(2, (size.height * scale).rounded()))
        if want != thumbRingSize || thumbRing.isEmpty {
            thumbRing.removeAll()
            thumbColorLock.lock(); let cs = thumbColorSpace; thumbColorLock.unlock()
            for _ in 0..<3 {
                let props: [IOSurfacePropertyKey: Any] = [
                    .width: Int(want.width), .height: Int(want.height), .bytesPerElement: 4,
                    .pixelFormat: kCVPixelFormatType_32BGRA,
                ]
                guard let surface = IOSurface(properties: props) else { return nil }
                if let cs { IOSurfaceSetValue(surface, kIOSurfaceColorSpace, cs) }
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(want.width),
                                                                 height: Int(want.height), mipmapped: false)
                d.usage = [.renderTarget, .shaderRead]
                d.storageMode = .shared
                guard let t = MetalContext.shared.device.makeTexture(descriptor: d, iosurface: surface, plane: 0) else { return nil }
                thumbRing.append((surface, t))
            }
            thumbRingSize = want
            thumbNext = 0
        }
        let t = thumbRing[thumbNext]
        thumbNext = (thumbNext + 1) % thumbRing.count
        return t
    }
}

/// One thread drives every monitor at the display refresh rate.
final class MonitorDisplayLoop {
    static let shared = MonitorDisplayLoop()
    let lock = NSLock()
    private var renderers: [ObjectIdentifier: () -> MonitorRenderer?] = [:]
    private let queue: MTLCommandQueue
    private let cache: CVMetalTextureCache
    private var displayLink: CVDisplayLink?
    /// Last time the display link drew (CACurrentMediaTime; lock). A link whose display went to sleep,
    /// was unplugged or is on another Space stops calling back — the watchdog then draws instead.
    private var lastTick: CFTimeInterval = 0
    private var watchdog: DispatchSourceTimer?
    private var currentDisplay: CGDirectDisplayID = 0
    private var screenObservers: [NSObjectProtocol] = []

    private init() {
        let dev = MetalContext.shared.device
        queue = dev.makeCommandQueue()!
        queue.label = "HongMix.monitors"
        var c: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, dev, nil, &c)
        cache = c!
    }

    func add(_ r: MonitorRenderer) {
        lock.lock()
        renderers[ObjectIdentifier(r)] = { [weak r] in r }
        lock.unlock()
        startIfNeeded()
    }

    func remove(_ r: MonitorRenderer) {
        lock.lock()
        renderers.removeValue(forKey: ObjectIdentifier(r))
        lock.unlock()
    }

    private func startIfNeeded() {
        guard displayLink == nil else { return }
        var link: CVDisplayLink?
        guard CVDisplayLinkCreateWithActiveCGDisplays(&link) == kCVReturnSuccess, let link else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        CVDisplayLinkSetOutputCallback(link, { _, _, _, _, _, context in
            guard let context else { return kCVReturnError }
            Unmanaged<MonitorDisplayLoop>.fromOpaque(context).takeUnretainedValue().drawFrame()
            return kCVReturnSuccess
        }, context)
        displayLink = link
        CVDisplayLinkStart(link)
        followMainWindowScreen()
        // Re-target when a window changes screen or displays are added/removed/woken.
        let nc = NotificationCenter.default
        for name in [NSWindow.didChangeScreenNotification, NSWindow.didBecomeMainNotification,
                     NSApplication.didChangeScreenParametersNotification, NSWorkspace.screensDidWakeNotification] {
            let center = name == NSWorkspace.screensDidWakeNotification ? NSWorkspace.shared.notificationCenter : nc
            screenObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.followMainWindowScreen()
            })
        }
        // Watchdog: if the link stops (display asleep / gone), keep drawing at ~60 Hz from a timer.
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "HongMix.monitors.watchdog", qos: .userInteractive))
        t.schedule(deadline: .now() + 0.1, repeating: .milliseconds(16), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stalled = CACurrentMediaTime() - self.lastTick > 0.1
            self.lock.unlock()
            if stalled { self.drawFrame(fromWatchdog: true) }
        }
        t.resume()
        watchdog = t
    }

    /// Main thread: drive the monitors from the refresh clock of the screen the main window is on.
    private func followMainWindowScreen() {
        guard let link = displayLink else { return }
        let win = NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.screen != nil }
        guard let n = win?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        let id = CGDirectDisplayID(n.uint32Value)
        guard id != currentDisplay else { return }
        currentDisplay = id
        CVDisplayLinkSetCurrentCGDisplay(link, id)
        if !CVDisplayLinkIsRunning(link) { CVDisplayLinkStart(link) }
    }

    /// Called by CoreVideo on the display's real vertical-refresh clock. A free-running 60 Hz sleep
    /// loop beats against 59.94 media and produces a visible hitch even when decode/render drop 0.
    private let drawLock = NSLock()     // link and watchdog never draw at the same time
    /// 3.0.0: per-vsync scratch lists, only touched under `drawLock` and emptied after each draw (no renderer kept).
    private var monitorScratch: [MonitorRenderer] = []
    private var tileScratch: [MonitorRenderer] = []
    private func drawFrame(fromWatchdog: Bool = false) {
        let start = CACurrentMediaTime()
        if !fromWatchdog {
            lock.lock(); lastTick = start; lock.unlock()
        }
        guard drawLock.try() else { return }
        defer { drawLock.unlock() }
        autoreleasepool {
            lock.lock()
            let list = renderers.values.compactMap { $0() }
            lock.unlock()
            guard !list.isEmpty else { return }
            // 2.9.6: Program / Preview and the other monitors first, committed on their own; input tiles after,
            // in a second command buffer, so a tile (or its drawable) never holds the monitors back.
            for r in list { if r.isTile { tileScratch.append(r) } else { monitorScratch.append(r) } }
            encode(monitorScratch, now: start)
            encode(tileScratch, now: start)
            monitorScratch.removeAll(keepingCapacity: true)
            tileScratch.removeAll(keepingCapacity: true)
        }
    }

    private func encode(_ list: [MonitorRenderer], now: CFTimeInterval) {
        guard !list.isEmpty, let cmd = queue.makeCommandBuffer() else { return }
        var keep: [CVMetalTexture] = []
        var drawables: [CAMetalDrawable] = []
        var assign: [(MonitorRenderer, IOSurface)] = []
        for r in list {
            if let d = r.render(into: cmd, cache: cache, now: now, keep: &keep, assign: &assign) { drawables.append(d) }
        }
        if drawables.isEmpty && assign.isEmpty { return }
        for d in drawables { cmd.present(d) }
        let shown = assign
        cmd.addCompletedHandler { _ in
            _ = keep
            if !shown.isEmpty { MonitorRenderer.showThumbnails(shown) }
        }
        cmd.commit()
    }
}

/// NSView hosting a CAMetalLayer that the display thread draws into.
final class MonitorLayerView: NSView {
    let metalLayer = CAMetalLayer()
    /// 2.9.5 `tileLayerThumbs`: an input tile hosts this plain layer; the display thread sets its contents.
    let thumbLayer: CALayer?
    var renderer: MonitorRenderer?
    var visibilityChange: ((Bool) -> Void)?
    private var isMonitorVisible = false
    private var isRendererRegistered = false

    /// Weak list of the input tiles on the layer path (main thread): the scroll benchmark finds the grid through it.
    static let tileViews = NSHashTable<MonitorLayerView>.weakObjects()

    init(frame: NSRect, layerThumbs: Bool) {
        if layerThumbs {
            let l = CALayer()
            l.contentsGravity = .resize
            l.backgroundColor = NSColor.black.cgColor
            l.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
            thumbLayer = l
        } else {
            thumbLayer = nil
        }
        super.init(frame: frame)
        if let thumbLayer {
            layer = thumbLayer            // layer-hosting: AppKit never draws into it
            wantsLayer = true
            return
        }
        wantsLayer = true
        metalLayer.device = MetalContext.shared.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.maximumDrawableCount = 3
        metalLayer.allowsNextDrawableTimeout = true
        metalLayer.backgroundColor = NSColor.black.cgColor
        metalLayer.needsDisplayOnBoundsChange = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { thumbLayer ?? metalLayer }

    override func layout() {
        super.layout()
        updateSize()
        updateMonitorVisibility()
    }

    /// Window › Zoom changes the frame (on-screen size) while the bounds can stay: re-size the drawable then too.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if thumbLayer != nil { renderer?.setColorSpace(window?.screen?.colorSpace?.cgColorSpace?.copyPropertyList()) }
        updateSize()
        updateMonitorVisibility()
        observeScrolling()
        observeDock()
    }

    /// #153: slow drawing while the window is minimized. Covered windows keep drawing: another app may be
    /// capturing them. The occlusion change is watched too, as it can come before "did deminiaturize".
    private weak var observedWindow: NSWindow?
    private func observeDock() {
        if window !== observedWindow {
            let nc = NotificationCenter.default
            let names = [NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                         NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification]
            if let old = observedWindow { for n in names { nc.removeObserver(self, name: n, object: old) } }
            observedWindow = window
            if let w = window { for n in names { nc.addObserver(self, selector: #selector(dockStateChanged), name: n, object: w) } }
        }
        updateDockState()
    }

    @objc private func dockStateChanged(_ n: Notification) { updateDockState() }

    private func updateDockState() {
        renderer?.setInDock(window.map { $0.isMiniaturized && !$0.occlusionState.contains(.visible) } ?? false)
    }

    /// 2.9.5: visibility is checked again whenever the enclosing scroll view scrolls, so a tile scrolled out of
    /// sight leaves the display loop and drops its thumbnail demand (and one scrolled in comes back at once).
    private weak var observedClip: NSClipView?
    private func observeScrolling() {
        let clip = window == nil ? nil : enclosingScrollView?.contentView
        guard clip !== observedClip else { return }
        if let old = observedClip { NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: old) }
        observedClip = clip
        guard let clip else { return }
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipScrolled), name: NSView.boundsDidChangeNotification, object: clip)
    }

    @objc private func clipScrolled(_ n: Notification) {
        if renderer?.pausesWhileScrolling == true { TileScroll.scrolled() }
        updateMonitorVisibility()
    }

    /// 2.9.6: the AppKit tile grid moved this tile (reflow, a tile added/removed, the window resized) without a
    /// scroll: check again whether it is on screen.
    func refreshVisibility() { updateMonitorVisibility() }

    private func updateMonitorVisibility() {
        let visible = window != nil && !visibleRect.isEmpty && visibleRect.width >= 2 && visibleRect.height >= 2
        if thumbLayer != nil {
            // Layer path: scrolling only tells the display loop (it skips tiles out of sight). Demand and the
            // display-loop registration follow the window alone, so sources and decoders never see a scroll.
            renderer?.setOnScreen(visible)
            let inWindow = window != nil
            if inWindow != isMonitorVisible {
                isMonitorVisible = inWindow
                visibilityChange?(inWindow)
            }
            guard let renderer, inWindow != isRendererRegistered else { return }
            isRendererRegistered = inWindow
            if inWindow { MonitorDisplayLoop.shared.add(renderer) } else { MonitorDisplayLoop.shared.remove(renderer) }
            return
        }
        if visible != isMonitorVisible {
            isMonitorVisible = visible
            visibilityChange?(visible)
        }
        guard let renderer, visible != isRendererRegistered else { return }
        isRendererRegistered = visible
        if visible { MonitorDisplayLoop.shared.add(renderer) }
        else { MonitorDisplayLoop.shared.remove(renderer) }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    func stopMonitoring() {
        if isMonitorVisible { isMonitorVisible = false; visibilityChange?(false) }
        if isRendererRegistered, let renderer { MonitorDisplayLoop.shared.remove(renderer) }
        isRendererRegistered = false
    }

    private func updateSize() {
        let scale = window?.backingScaleFactor ?? 2
        // Window › Zoom (scaleEffect) scales this view's frame but not its bounds: size the drawable for what is
        // on screen, or a zoomed Program / Preview monitor is upscaled and soft. Unzoomed: the same as bounds.
        let onScreen = window != nil ? convert(bounds, to: nil).size : bounds.size
        let zoom = bounds.width > 0 ? max(1, onScreen.width / bounds.width) : 1
        metalLayer.contentsScale = scale * zoom
        thumbLayer?.contentsScale = scale * zoom
        renderer?.setDrawableSize(CGSize(width: bounds.width * scale * zoom, height: bounds.height * scale * zoom))
    }
}

struct MonitorView: NSViewRepresentable {
    let fps: Int
    var countDraws = false
    var onActiveChange: ((Bool) -> Void)? = nil
    /// Input tiles: show the input placed as in Program (fill/stretch, zoom, crop).
    var placement: (() -> VideoAdjust?)? = nil
    /// Show colour correction, key and opacity as well (Input Settings preview).
    var fullLook = false
    var premultiplied: (() -> Bool)? = nil
    /// Key tab: the alpha as black / white.
    var showMatte = false
    /// Input tiles: hold the picture while scrolling when TileScroll.key is on.
    var tile = false
    let source: () -> CVPixelBuffer?

    func makeNSView(context: Context) -> MonitorLayerView {
        let v = MonitorLayerView(frame: .zero, layerThumbs: tile && TileThumbs.enabled)
        let r = MonitorRenderer(layer: v.metalLayer, fps: fps, contentsLayer: v.thumbLayer, source: source)
        r.countDraws = countDraws
        r.placement = placement
        r.fullLook = fullLook
        r.premultiplied = premultiplied
        r.showMatte = showMatte
        r.pausesWhileScrolling = tile
        r.isTile = tile
        v.renderer = r
        v.visibilityChange = onActiveChange
        if tile { MonitorLayerView.tileViews.add(v) }
        return v
    }

    func sizeThatFits(_ p: ProposedViewSize, nsView: MonitorLayerView, context: Context) -> CGSize? { FillSize.of(p) }
    func updateNSView(_ v: MonitorLayerView, context: Context) {
        v.renderer?.source = source
        v.renderer?.placement = placement
        v.renderer?.fullLook = fullLook
        v.renderer?.premultiplied = premultiplied
        v.renderer?.showMatte = showMatte
        v.renderer?.fps = fps
        v.visibilityChange = onActiveChange
    }

    static func dismantleNSView(_ v: MonitorLayerView, coordinator: ()) {
        v.stopMonitoring()
    }
}

/// 2.9.5 A/B switch `defaults write <bundle id> tileLayerThumbs -bool true` (read at launch; 2.9.6 A/B: no scroll gain, more GPU, so off by default again; when on,
/// tiles never wait for a CAMetalLayer drawable; `-bool false` = the CAMetalLayer path as before): input tiles show an IOSurface the display thread draws (at most 480 px wide, 3-deep ring per
/// tile) as plain-layer contents. Scrolling no longer toggles thumbnail demand; the display loop skips tiles out
/// of sight instead.
enum TileThumbs {
    static let key = "tileLayerThumbs"
    static let enabled = UserDefaults.standard.object(forKey: key) as? Bool ?? false
}

/// 2.9.5 option "스크롤 중 썸네일 잠시 멈춤" (off by default): input tile pictures hold still while the tile area
/// scrolls and go on about 150 ms after it stops. Tally, names and meters are SwiftUI and keep updating.
enum TileScroll {
    static let key = "tileScrollPause"
    private static let last = OSAllocatedUnfairLock(initialState: CFTimeInterval(0))
    /// Main thread, on each scroll step of the tile area.
    static func scrolled() {
        guard UserDefaults.standard.bool(forKey: key) else { return }
        let now = CACurrentMediaTime()
        last.withLock { $0 = now }
    }
    /// Display thread.
    static func holding(_ now: CFTimeInterval) -> Bool { now - last.withLock { $0 } < 0.15 }
}
