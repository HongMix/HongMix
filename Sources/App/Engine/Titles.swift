import Foundation
import CoreGraphics
import CoreText
import CoreVideo
import AppKit
import QuartzCore

// MARK: - Title model

enum TitleFieldKind: String, Codable, CaseIterable {
    case text, image, shape
    case table                          // rows / columns from CSV text (data source: whole table)
    case video                          // 3.0.1: movie (MOV / ProRes 4444 alpha, MP4) or PNG-sequence folder in `imagePath`
    case lottie                         // 3.0.1: After Effects animation exported as Lottie JSON in `imagePath`
}

/// Special behaviour for text fields.
enum TitleTextMode: String, Codable, CaseIterable {
    case plain, countdown, clock, ticker
}

/// One colour stop of a shape gradient (position 0…1 along the gradient line).
struct TitleGradientStop: Codable, Equatable {
    var pos: Double
    var color: String                   // #RRGGBB or #RRGGBBAA
}

/// One named element of a title (e.g. "Headline.Text", "Logo.Source", "Background.Fill").
struct TitleField: Codable, Equatable, Identifiable {
    var id: String                      // element name used by SetText/SelectedName
    var kind: TitleFieldKind = .text
    var mode: TitleTextMode = .plain
    var text: String = ""
    var color: String = "#FFFFFF"       // text colour, or fill colour for shapes (#RRGGBB or #RRGGBBAA)
    var visible: Bool = true
    var x: Double = 0                   // normalised frame (0..1, top-left origin)
    var y: Double = 0
    var w: Double = 0.5
    var h: Double = 0.1
    var fontSize: Double = 0.05         // fraction of frame height
    var fontName: String = "Helvetica Neue"
    var bold: Bool = true
    var align: String = "left"          // left | center | right
    var imagePath: String = ""
    var cornerRadius: Double = 0        // fraction of frame height
    var color2: String = ""             // shapes: gradient end colour (left → right); "" = solid
    var shadow: Bool = false            // text: soft drop shadow
    var strokeColor: String = ""        // text: outline colour ("" = none)
    var strokeWidth: Double = 0         // text: outline width, % of font size
    // 3.0.0 (vMix GT import): all default to "as before", so existing titles draw exactly as they did
    var wrap = false                    // text: lay out in the box (line breaks, wrapping, vertical align) instead of one line
    var valign = ""                     // text: "" = old single line, or top | center | bottom (uses the box layout)
    var lineSpacing: Double = 0         // text: line height as a multiple of the font's own (0 = the font's own)
    var weight = ""                     // text: thin … black ("" = the `bold` switch)
    var uppercase = false               // text: draw in capitals (the stored text stays as typed)
    var gradient: [TitleGradientStop] = []   // shapes: 2+ colour stops, wins over `color2`
    var gradX0: Double = 0              // gradient line, fractions of the box
    var gradY0: Double = 0.5
    var gradX1: Double = 1
    var gradY1: Double = 0.5
    var borderColor = ""                // shapes: outline colour ("" = none)
    var borderWidth: Double = 0         // shapes: outline width, fraction of frame height
    var ellipse = false                 // shapes: ellipse instead of rectangle
    var opacity: Double = 1             // whole element
    var rotation: Double = 0            // degrees clockwise about the box centre
    var stretch = false                 // images: fill the box (no aspect ratio)
    var originalFont = ""               // GT import: the font the file asked for when it isn't installed
    // table: `text` holds CSV (first row = header when tableHeader); font / size / colour / bold / shadow /
    // outline / corner radius as for text
    var tableHeader = true              // first row is the header (drawn in the header style)
    var tableColumns = ""               // columns shown: "1,3-4,Score" ("" = all)
    var tableRows = 0                   // rows per page (0 = as many as fit the font size)
    var tablePage = 0                   // page shown (SetTablePage)
    var tablePageSeconds: Double = 0    // > 0: turn the page every n seconds
    var tableHighlight = -1             // highlighted data row (data source: the selected row)
    var tableFollow = true              // show the page holding the highlighted row (off after SetTablePage)
    var tableHeaderFill = "#1E3A66E6"
    var tableHeaderColor = "#FFFFFF"
    var tableRowFill = "#0B1F3AD9"
    var tableAltFill = "#13294BD9"      // every other row ("" = same as the row fill)
    var tableHighlightFill = "#E3B02AF2"
    var tableHighlightColor = "#0B1F3A"
    // 3.0.1 — media layers (video / lottie). Times are seconds from the take (In).
    var mediaLoop = false               // play again from the start (else hold the last frame)
    var mediaInEnd: Double = 0          // > 0: the In part ends here; the media holds this frame while on air
    var mediaOutStart: Double = 0       // > 0: Out plays the media from here to its end
    var mediaRate: Double = 0           // PNG sequence frames per second (0 = 30)
    var mediaHoldPlay = false           // 3.0.1: on air, play on from the In point to just before Out (AE-like); false = hold the In frame
    var lottieField = ""                // this text field is the text of layer `lottieLayer` inside lottie field `lottieField`
    var lottieLayer = ""
    // 3.0.1 — per-field timeline ("" / 0 = the document's own In/Out, as before)
    var animIn = ""                     // TitleAnimation raw value, or "none"
    var animOut = ""
    var inDelay: Double = 0             // seconds after the take before this field comes in
    var inDuration: Double = 0          // 0 = the document's animateSeconds
    var outDelay: Double = 0
    var outDuration: Double = 0
    var showUntil: Double = 0           // > 0: goes out by itself this many seconds after the take
    var locked = false                  // editor: can't be selected / moved on the canvas
    // 3.0.1 (vMix GT storyboards Continuous / DataChanging·DataChanged)
    var animLoop = ""                   // "" none · pulse · blink · float — while the field is fully in
    var animChange = ""                 // "" none · a TitleAnimation raw value (old text goes out, new comes in) · "cross"
    var glowColor = ""                  // 3.0.1 text: soft glow around the letters ("" = none)
    var glowSize: Double = 0.25         // glow blur, fraction of the font size

    /// Uses the per-field timeline (anything else draws exactly as before 3.0.1).
    var hasOwnTiming: Bool {
        !animIn.isEmpty || !animOut.isEmpty || inDelay > 0 || inDuration > 0 || outDelay > 0 || outDuration > 0
            || showUntil > 0 || kind == .video || kind == .lottie || !animLoop.isEmpty || !animChange.isEmpty
    }
    var isLottieText: Bool { !lottieField.isEmpty }
    /// What data, the API and the Title Desk write.
    func sameContent(_ o: TitleField) -> Bool {
        text == o.text && imagePath == o.imagePath && color == o.color && visible == o.visible
    }
    /// A one-line field shows a text with line breaks as one line, without the breaks.
    var losesLineBreaks: Bool {
        kind == .text && (mode == .ticker || (mode == .plain && !wrap && valign.isEmpty)) && text.contains(where: \.isNewline)
    }

    init(id: String, kind: TitleFieldKind = .text, mode: TitleTextMode = .plain, text: String = "",
         color: String = "#FFFFFF", x: Double, y: Double, w: Double, h: Double, fontSize: Double = 0.05,
         bold: Bool = true, align: String = "left", cornerRadius: Double = 0) {
        self.id = id
        self.kind = kind
        self.mode = mode
        self.text = text
        self.color = color
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.fontSize = fontSize
        self.bold = bold
        self.align = align
        self.cornerRadius = cornerRadius
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TitleField(id: "Field", x: 0, y: 0, w: 0.5, h: 0.1)
        id = c.value(.id, d.id)
        kind = c.value(.kind, d.kind)
        mode = c.value(.mode, d.mode)
        text = c.value(.text, d.text)
        color = c.value(.color, d.color)
        visible = c.value(.visible, d.visible)
        x = c.value(.x, d.x)
        y = c.value(.y, d.y)
        w = c.value(.w, d.w)
        h = c.value(.h, d.h)
        fontSize = c.value(.fontSize, d.fontSize)
        fontName = c.value(.fontName, d.fontName)
        bold = c.value(.bold, d.bold)
        align = c.value(.align, d.align)
        imagePath = c.value(.imagePath, d.imagePath)
        cornerRadius = c.value(.cornerRadius, d.cornerRadius)
        color2 = c.value(.color2, d.color2)
        shadow = c.value(.shadow, d.shadow)
        strokeColor = c.value(.strokeColor, d.strokeColor)
        strokeWidth = c.value(.strokeWidth, d.strokeWidth)
        wrap = c.value(.wrap, d.wrap)
        valign = c.value(.valign, d.valign)
        lineSpacing = c.value(.lineSpacing, d.lineSpacing)
        weight = c.value(.weight, d.weight)
        uppercase = c.value(.uppercase, d.uppercase)
        gradient = c.value(.gradient, d.gradient)
        gradX0 = c.value(.gradX0, d.gradX0)
        gradY0 = c.value(.gradY0, d.gradY0)
        gradX1 = c.value(.gradX1, d.gradX1)
        gradY1 = c.value(.gradY1, d.gradY1)
        borderColor = c.value(.borderColor, d.borderColor)
        borderWidth = c.value(.borderWidth, d.borderWidth)
        ellipse = c.value(.ellipse, d.ellipse)
        opacity = c.value(.opacity, d.opacity)
        rotation = c.value(.rotation, d.rotation)
        stretch = c.value(.stretch, d.stretch)
        originalFont = c.value(.originalFont, d.originalFont)
        tableHeader = c.value(.tableHeader, d.tableHeader)
        tableColumns = c.value(.tableColumns, d.tableColumns)
        tableRows = c.value(.tableRows, d.tableRows)
        tablePage = c.value(.tablePage, d.tablePage)
        tablePageSeconds = c.value(.tablePageSeconds, d.tablePageSeconds)
        tableHighlight = c.value(.tableHighlight, d.tableHighlight)
        tableFollow = c.value(.tableFollow, d.tableFollow)
        tableHeaderFill = c.value(.tableHeaderFill, d.tableHeaderFill)
        tableHeaderColor = c.value(.tableHeaderColor, d.tableHeaderColor)
        tableRowFill = c.value(.tableRowFill, d.tableRowFill)
        tableAltFill = c.value(.tableAltFill, d.tableAltFill)
        tableHighlightFill = c.value(.tableHighlightFill, d.tableHighlightFill)
        tableHighlightColor = c.value(.tableHighlightColor, d.tableHighlightColor)
        mediaLoop = c.value(.mediaLoop, d.mediaLoop)
        mediaInEnd = c.value(.mediaInEnd, d.mediaInEnd)
        mediaOutStart = c.value(.mediaOutStart, d.mediaOutStart)
        mediaRate = c.value(.mediaRate, d.mediaRate)
        mediaHoldPlay = c.value(.mediaHoldPlay, d.mediaHoldPlay)
        lottieField = c.value(.lottieField, d.lottieField)
        lottieLayer = c.value(.lottieLayer, d.lottieLayer)
        animIn = c.value(.animIn, d.animIn)
        animOut = c.value(.animOut, d.animOut)
        inDelay = c.value(.inDelay, d.inDelay)
        inDuration = c.value(.inDuration, d.inDuration)
        outDelay = c.value(.outDelay, d.outDelay)
        outDuration = c.value(.outDuration, d.outDuration)
        showUntil = c.value(.showUntil, d.showUntil)
        locked = c.value(.locked, d.locked)
        animLoop = c.value(.animLoop, d.animLoop)
        animChange = c.value(.animChange, d.animChange)
        glowColor = c.value(.glowColor, d.glowColor)
        glowSize = c.value(.glowSize, d.glowSize)
    }

    // small builders used by the template definitions
    func with(_ edit: (inout TitleField) -> Void) -> TitleField { var f = self; edit(&f); return f }
}

// MARK: - Colour helpers

enum HexColor {
    static func parse(_ s: String) -> (CGFloat, CGFloat, CGFloat, CGFloat)? {
        var h = s.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
        if h.count == 6 {
            return (CGFloat((v >> 16) & 0xFF) / 255, CGFloat((v >> 8) & 0xFF) / 255, CGFloat(v & 0xFF) / 255, 1)
        }
        return (CGFloat((v >> 24) & 0xFF) / 255, CGFloat((v >> 16) & 0xFF) / 255, CGFloat((v >> 8) & 0xFF) / 255,
                CGFloat(v & 0xFF) / 255)
    }

    static func cgColor(_ s: String, fallback: CGColor = CGColor(gray: 1, alpha: 1)) -> CGColor {
        guard let c = parse(s) else { return fallback }
        return CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
    }
}

// MARK: - Title input (GT-style graphics rendered with CoreText)

final class TitleInput: InputSource {
    @Published var document: TitleDocument {
        didSet {
            stateLock.lock()
            // on its way out on air the picture keeps what it shows; reads, saving and ⌘Z have the new document
            picture.write(document, hold: onAir && (life.leaving || fading) && document.template != .liveCaptions)
            let later = picture.waiting != nil
            stateLock.unlock()
            media.warm(document)
            if later { for f in document.fields where f.visible && f.kind == .image && f.imagePath.hasPrefix("http") { _ = images.image(f.imagePath) } }
            invalidate()
        }
    }
    @Published private(set) var countdownRunning = false
    @Published private(set) var countdownPaused = false
    /// It reached zero and stands at 00:00 (the editor's button says Start again).
    @Published private(set) var countdownFinished = false
    /// Fields that data, the API or the Title Desk wrote while the editor was open: ⌘Z leaves their content alone.
    var liveFields: Set<String> = []
    /// The document as `writeLive` left it last: one that differs was changed by the operator.
    var lastLive: TitleDocument?
    @Published var renderPaused = false {
        didSet { if !renderPaused { invalidate() } }
    }

    private let renderQueue = DispatchQueue(label: "title.render", qos: .userInitiated)
    private let timerLock = NSLock()
    private var timerNow: DispatchSourceTimer?
    /// Set and cleared by start() and stop(), read on renderQueue.
    private var timer: DispatchSourceTimer? {
        get { timerLock.withLock { timerNow } }
        set { timerLock.withLock { timerNow = newValue } }
    }
    private var pool: CVPixelBufferPool?
    private let width = 1920, height = 1080
    private let stateLock = NSLock()
    private var dirty = true
    /// Not used by any output/preview/overlay/layer: a scrolling ticker only feeds the 6 fps input tile,
    /// so it is redrawn at 6 fps instead of 30 (stateLock). Changes, animations and clocks still draw at once.
    private var offAir = false
    private var lastTickerDraw: CFTimeInterval = 0
    /// In a picture that is on air (the engine says so, stateLock).
    private var onAir = false
    private var fading = false                      // stateLock: its overlay goes out (with or without the title's own Out)
    func setOnAir(_ v: Bool) {
        stateLock.lock()
        onAir = v
        if !v { fading = false }
        let changed = !v && picture.release()
        if changed { dirty = true }
        stateLock.unlock()
        if changed { wake() }
    }
    /// Its overlay goes out: what is written from now on waits (`TitlePicture`).
    func leaves() { stateLock.lock(); onAir = true; fading = true; stateLock.unlock() }
    /// It stays in the picture after all.
    func stays() {
        stateLock.lock()
        fading = false
        let changed = !life.leaving && picture.release()
        if changed { dirty = true }
        stateLock.unlock()
        if changed { wake() }
    }
    func setOffAir(_ v: Bool) {
        stateLock.lock()
        let wasOff = offAir
        offAir = v
        if wasOff && !v { dirty = true }   // back in use: redraw on the very next tick
        stateLock.unlock()
        if wasOff && !v { wake() }
    }
    private var countdown = TitleCountdown()        // stateLock
    private var life = TitleLife()                  // stateLock: In / Out, whole title and per field
    private var takeCount = 0                       // stateLock: Ins so far
    private let storeLock = NSLock()
    private var shownTake = 0                       // storeLock: the In the shown picture belongs to
    private var blank: CVPixelBuffer?               // an empty picture, made once
    private var room = false                        // storeLock: as the last whole picture was
    /// A good part of the frame is free (a lower third): cut to Program, the picture before stays below it.
    var leavesRoom: Bool { storeLock.lock(); defer { storeLock.unlock() }; return room }
    /// BGRA: at least a tenth of the frame is more than half transparent.
    static func hasRoom(_ base: UnsafeMutableRawPointer, width: Int, height: Int, row: Int) -> Bool {
        let nx = 32, ny = 18
        var free = 0
        for y in 0..<ny {
            let line = base + (2 * y + 1) * height / (2 * ny) * row
            for x in 0..<nx where line.load(fromByteOffset: (2 * x + 1) * width / (2 * nx) * 4 + 3, as: UInt8.self) < 128 { free += 1 }
        }
        return free * 10 >= nx * ny
    }
    private let media = TitleMediaCache(background: true)   // 3.0.1: files open off the render thread
    // 3.0.1 "when the data changes" animation (stateLock): last text seen per field, running changes
    private var seenText: [String: String] = [:]
    private var changeAt: [String: (at: CFTimeInterval, old: String)] = [:]

    /// Caller holds stateLock.
    private func timelineClock(_ now: CFTimeInterval) -> TitleClock {
        guard life.taken else { return .resting }
        var c = life.clock(now)
        for (id, ch) in changeAt { c.changes[id] = TitleChange(t: now - ch.at, old: ch.old) }
        return c
    }

    /// Caller holds stateLock. Starts a change animation for every taken field whose text changed.
    private func noteTextChanges(_ doc: TitleDocument, now: CFTimeInterval) {
        for f in doc.fields where !f.animChange.isEmpty && f.kind == .text {
            if let old = seenText[f.id], old != f.text, life.taken, !life.leaving {
                changeAt[f.id] = (now, old)
            }
            seenText[f.id] = f.text
        }
        for (id, ch) in changeAt {
            let dur = doc.fields.first { $0.id == id }.map { TitleTimeline.inDuration($0, doc) } ?? 0
            if now - ch.at > dur + 0.05 { changeAt[id] = nil }
        }
    }
    private var tickerOrigin: CFTimeInterval = CACurrentMediaTime()
    /// Any thread: it is on air and shows this media file.
    private func airs(_ path: String) -> Bool {
        stateLock.withLock { onAir && docSnapshot.fields.contains { $0.visible && $0.imagePath == path } }
    }
    private var picture: TitlePicture               // stateLock
    private var docSnapshot: TitleDocument { picture.shown }        // render-thread copy (stateLock)
    // live captions (stateLock): rows + line scroll animation
    private var capFrame: CaptionFrame?
    private var capFromY: [Int: CGFloat] = [:]      // row id → y when the change started
    private var capLastY: [Int: CGFloat] = [:]      // row id → y last drawn
    private var capExiting: [(CaptionRenderer.Placed, CGFloat)] = []
    private var capStart: CFTimeInterval = 0

    override var alphaPremultiplied: Bool { true }

    /// Live captions: new rows; existing lines slide to their new place, old lines fade upward.
    func setCaptionFrame(_ f: CaptionFrame) {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard f != capFrame else { return }
        let old = capFrame
        capFrame = f
        let animate = f.style.animationMs >= 1 && old != nil && old?.style == f.style
        if animate, let old {
            capFromY = capLastY
            let keep = Set(f.rows.map(\.id))
            let gone = old.rows.filter { !keep.contains($0.id) && !$0.text.isEmpty }
            if !gone.isEmpty {
                let placed = CaptionRenderer.layout(old, W: CGFloat(width), H: CGFloat(height))
                capExiting = placed.filter { p in gone.contains { $0.id == p.row.id } }
                    .map { ($0, capLastY[$0.row.id] ?? $0.rect.minY) }
            } else {
                capExiting = []
            }
            capStart = programGrid(CACurrentMediaTime())
        } else {
            capFromY = [:]; capExiting = []; capStart = 0
        }
        dirty = true
        wake(atOnce: true)
    }

    override init(config: InputConfig) {
        let doc = config.title ?? TitleDocument(template: .lowerThird)
        self.document = doc
        self.picture = TitlePicture(doc)
        super.init(config: config)
        images.onLoad = { [weak self] in self?.invalidate() }
        countdown.reset(to: doc.countdownSeconds)
        audioFollowsVideo = false
        if doc.template == .liveCaptions { capFrame = CaptionEngine.latestFrame }
        media.onLoad = { [weak self] in self?.invalidate() }
        media.airs = { [weak self] in self?.airs($0) == true }
        media.warm(doc)
    }

    override func currentConfig() -> InputConfig {
        var c = super.currentConfig()
        c.title = document
        return c
    }

    override func start() {
        guard timer == nil else { return }
        pool = PixelBufferFactory.makePool(width: width, height: height, minimumCount: 4)
        if blank == nil, let pool, let pb = PixelBufferFactory.makeBuffer(pool: pool) {
            CVPixelBufferLockBaseAddress(pb, [])
            if let base = CVPixelBufferGetBaseAddress(pb) { memset(base, 0, CVPixelBufferGetBytesPerRow(pb) * height) }
            CVPixelBufferUnlockBaseAddress(pb, [])
            blank = pb
        }
        let t = DispatchSource.makeTimerSource(queue: renderQueue)
        t.schedule(deadline: .now(), repeating: .milliseconds(33))   // 30 Hz; tick() speeds up for an on-air ticker
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        postStatus(Int32(MC_STATE_RUNNING), document.template.label)
    }

    override func stop() {
        timer?.cancel()
        timer = nil
    }

    private func invalidate() {
        stateLock.lock()
        dirty = true
        stateLock.unlock()
        wake()
    }

    /// #153: something changed while the timer is slow: tick now (it goes back to 30 Hz by itself).
    /// `atOnce`: an animation starts, its first frame does not wait for the 30 Hz timer either.
    private func wake(atOnce: Bool = false) {
        renderQueue.async { [weak self] in
            guard let self, self.idleTimer || atOnce, self.timer != nil else { return }
            self.tick()
        }
    }

    /// Re-render when something changed, or continuously while animating / ticking / counting.
    private func tick() {
        let now = CACurrentMediaTime()
        stateLock.lock()
        let doc = docSnapshot
        // animations move one step per program frame (all start times and clocks lie on that grid), and end on a frame that shows their end
        let grid = programGrid(now)
        if !docSnapshot.fields.isEmpty, docSnapshot.fields.contains(where: { !$0.animChange.isEmpty }) {
            noteTextChanges(doc, now: grid)
        }
        let clock = timelineClock(grid)
        let animating = life.start > 0 || capStart > 0
        let changedNow = dirty
        dirty = false
        let throttled = offAir, live = onAir
        stateLock.unlock()
        if renderPaused { return }
        // Tickers move every frame; clocks/countdowns only when the shown text changes (once a second) —
        // a full-frame CoreGraphics redraw 30×/s for a clock cost ~1 CPU core per title.
        let ticker = doc.fields.contains { $0.visible && $0.mode == .ticker }
        // 3.0.1: a moving per-field timeline / playing media layer redraws every program frame
        let timed = TitleTimeline.isTimed(doc)
        let moving = animating || (timed && TitleTimeline.isMoving(doc, clock, durations: { media.duration($0) }))
        if timed, !moving, now - lastMediaCheck > 5 {       // a disk plugged in late, a file that appeared
            lastMediaCheck = now
            media.warm(doc)
        }
        if now - lastFileCheck > 5 {                        // on air only a picture that was missing may appear
            lastFileCheck = now
            images.refresh(doc.fields.compactMap { $0.visible && $0.kind == .image ? $0.imagePath : nil }, onlyMissing: live)
            if !live { media.refresh(doc) }                 // on air what plays stays
        }
        var key = ""
        if doc.fields.contains(where: { $0.visible && $0.mode == .clock }) { key += TitleInput.clockString() }
        if doc.fields.contains(where: { $0.visible && $0.mode == .countdown }) {
            stateLock.lock()
            key += TitleInput.formatCountdown(countdown.left(now))
            let done = countdown.completes(now)
            stateLock.unlock()
            if done { emit(.countdownCompleted); publishCountdown() }
        }
        for f in doc.fields where f.visible && f.kind == .table && f.tablePageSeconds > 0 {
            key += "p\(Int(min((now - tickerOrigin) / f.tablePageSeconds, 1e12)))"
        }
        let changed = key != lastLiveKey
        lastLiveKey = key
        // On air the ticker moves exactly one step per program frame (its clock is quantised to the frame
        // grid), so every frame shows an equal move — a free-running 30 Hz redraw against 25p judders.
        let frames = Self.programFrames(), step = frames.step(now)
        let tickerDue = ticker && (throttled ? now - lastTickerDraw >= 1.0 / Double(InputTileRate.fps) - 0.005
                                             : step != lastTickerStep)
        // at the program rate only while a ticker is on air or something moves; else 30 Hz
        let fast = (ticker && !throttled) || moving
        // #153: in no picture at full rate and nothing in it can move by itself (no ticker, clock, countdown, table
        // pages or timed fields; `key` is empty then): 5 Hz. Every change calls wake(), so the frame is never older.
        let idle = throttled && !changedNow && !moving && !ticker && key.isEmpty && !timed
        if fast != fastTimer || idle != idleTimer {
            fastTimer = fast
            idleTimer = idle
            let ms = idle ? 200 : 33
            if !fast { timer?.schedule(deadline: .now() + .milliseconds(ms), repeating: .milliseconds(ms)) }
        }
        // each step at its own program frame (it was polled every 8 or 16 ms, beside the frames of 59.94 and 29.97)
        defer {
            if fast {
                let wait = max(0, frames.next(after: now) - CACurrentMediaTime()) + 0.0001
                timer?.schedule(deadline: .now() + .nanoseconds(Int(wait * 1e9)), repeating: .nanoseconds(Int(1e9 / frames.fps)))
            }
        }
        let motionDue = moving ? step != lastTickerStep : wasMoving
        wasMoving = moving
        if changedNow || motionDue || tickerDue || changed {
            render(now: now)
            lastTickerDraw = now
            lastTickerStep = step
        }
    }
    private var lastLiveKey = ""
    private var lastTickerStep = -1
    private var wasMoving = false                   // render queue, as the ones around it
    private var lastMediaCheck: CFTimeInterval = 0
    private var lastFileCheck: CFTimeInterval = 0
    private var fastTimer = false
    private var idleTimer = false                   // render queue (#153)
    /// Ticker time on the program frame grid (equal steps per frame).
    private func tickerClock(_ now: CFTimeInterval) -> Double { programGrid(now) - tickerOrigin }
    private func programGrid(_ now: CFTimeInterval) -> CFTimeInterval { Self.programFrames().time(now) }
    /// The same frames for every title, tied to the render tick.
    private static let framesLock = NSLock()
    nonisolated(unsafe) private static var frames = TitleFrames()
    private static func programFrames() -> TitleFrames {
        framesLock.lock(); defer { framesLock.unlock() }
        frames.follow(tickAt: VideoSlot.renderTickAt, fps: max(1, VideoSlot.programFPS))
        return frames
    }

    // MARK: Countdown (Title API: SetCountdown/StartCountdown/StopCountdown/PauseCountdown/AdjustCountdown/ChangeCountdown)

    static func parseTime(_ s: String) -> Double? {
        let parts = s.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        if parts.contains(where: { $0.map { !$0.isFinite || abs($0) > 1e9 } ?? true }) || parts.isEmpty { return nil }
        let v = parts.compactMap { $0 }
        switch v.count {
        case 1: return v[0]
        case 2: return v[0] * 60 + v[1]
        default: return v[v.count - 3] * 3600 + v[v.count - 2] * 60 + v[v.count - 1]
        }
    }

    /// Web remote: seconds left, running, paused.
    var countdownStatus: (remaining: Double, running: Bool, paused: Bool) {
        let now = CACurrentMediaTime()
        stateLock.lock()
        defer { stateLock.unlock() }
        return (countdown.left(now), countdown.running, countdown.paused)
    }

    func setCountdown(_ seconds: Double) {
        stateLock.lock()
        countdown.reset(to: seconds)
        dirty = true
        stateLock.unlock()
        document.countdownSeconds = max(0, seconds)
        publishCountdown()
    }

    func startCountdown() {
        let set = document.countdownSeconds
        stateLock.lock()
        countdown.start(CACurrentMediaTime(), set: set)
        stateLock.unlock()
        publishCountdown()
    }

    /// vMix StopCountdown behavior: stop and restore the configured starting duration.
    func stopCountdown() {
        resetCountdown()
    }

    /// Restore the title's configured countdown duration and leave it stopped.
    func resetCountdown() {
        stateLock.lock()
        countdown.reset(to: document.countdownSeconds)
        dirty = true
        stateLock.unlock()
        publishCountdown()
    }

    func pauseCountdown() {
        let now = CACurrentMediaTime()
        stateLock.lock()
        if countdown.paused { countdown.resume(now) } else { countdown.pause(now) }
        stateLock.unlock()
        publishCountdown()
    }

    /// Pause without toggling (SuspendCountdown).
    func suspendCountdown() {
        let now = CACurrentMediaTime()
        stateLock.lock()
        countdown.pause(now)
        stateLock.unlock()
        publishCountdown()
    }

    func adjustCountdown(by seconds: Double) {
        stateLock.lock()
        countdown.adjust(seconds, CACurrentMediaTime())
        dirty = true
        stateLock.unlock()
        publishCountdown()
    }

    /// Change the remaining time without stopping (ChangeCountdown).
    func changeCountdown(to seconds: Double) {
        let now = CACurrentMediaTime()
        stateLock.lock()
        countdown.change(to: seconds, now)
        dirty = true
        stateLock.unlock()
        publishCountdown()
    }

    private func publishCountdown() {
        stateLock.lock()
        let r = countdown.running, p = countdown.paused, f = countdown.finished(CACurrentMediaTime())
        stateLock.unlock()
        DispatchQueue.main.async {
            self.countdownRunning = r
            self.countdownPaused = p
            if self.countdownFinished != f { self.countdownFinished = f }
        }
    }

    // MARK: Animation (TitleBeginAnimation)

    /// Editor and API. In: from the beginning, or back from where it is while its Out runs.
    func beginAnimation(out: Bool = false) {
        if out { goOut() } else if !document.outWithOverlay || !turnRound() { take() }     // (setting off: from the beginning, as in 3.0.4)
    }

    /// In from the beginning. The complete (or the last) title must not be seen first, so its first frame replaces the picture before
    /// this returns: empty for nearly every title, else drawn now (40 ms at most, then empty).
    /// `complete`: everything is in at once. Not drawn in time: the picture it had at rest (complete as well) stays until it is.
    private func take(until deadline: DispatchTime = .now() + 0.04, complete: Bool = false) {
        stateLock.lock()
        fading = false
        picture.release()
        let at = programGrid(CACurrentMediaTime())
        if complete { life.takeComplete(at, settled: TitleTimeline.settled(docSnapshot)) } else { life.take(at) }
        changeAt = [:]
        seenText = Dictionary(docSnapshot.fields.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
        takeCount += 1
        dirty = true
        let n = takeCount, doc = docSnapshot
        stateLock.unlock()
        guard timer != nil, !renderPaused, doc.template != .liveCaptions else { wake(atOnce: true); return }
        if !complete, TitleTimeline.startsEmpty(doc) {
            storeBlank(n)
            wake(atOnce: true)
            return
        }
        let drawn = DispatchSemaphore(value: 0)
        renderQueue.async { [weak self] in self?.tick(); drawn.signal() }
        if drawn.wait(timeout: deadline) == .timedOut, !complete { storeBlank(n) }
    }

    private func storeBlank(_ n: Int) {
        storeLock.lock(); defer { storeLock.unlock() }
        guard n > shownTake, let blank else { return }
        shownTake = n
        video.store(blank)
    }

    /// While its Out runs: back in from where it is. False = there is nothing to turn round (it is gone, or never left), or a movie's Out
    /// part can't run backwards: then only an In from the beginning is right.
    private func turnRound() -> Bool {
        let left = outNow(starting: false)
        stateLock.lock(); defer { stateLock.unlock() }
        guard life.leaving, left.seconds > 0, picture.waiting == nil,
              !docSnapshot.fields.contains(where: { $0.visible && ($0.kind == .video || $0.kind == .lottie) && $0.mediaOutStart > 0 })
        else { return false }
        life.turnRound(programGrid(CACurrentMediaTime()), seconds: docSnapshot.animateSeconds)
        wake(atOnce: true)
        return true
    }

    /// IN on a title that is in the picture already: one that is going out (or gone) comes back, one that is in stays as it is.
    /// False = it must come in from the beginning (`didGoLive`): a movie's Out part, or new text was written meanwhile.
    func comeBack() -> Bool {
        stateLock.lock()
        let leaving = life.leaving, waiting = picture.waiting != nil
        stateLock.unlock()
        return !waiting && (!leaving || turnRound())
    }

    /// Its overlay goes out. Starts the title's own Out and tells how long that needs and whether nothing is left then.
    /// 0 = it has none, or shows nothing any more: the overlay leaves with its own effect.
    func playOut() -> (seconds: Double, clears: Bool) {
        guard document.template != .liveCaptions, !renderPaused, timer != nil else { return (0, false) }
        let left = outNow(starting: true)
        if left.seconds > 0 || left.empty { goOut() }       // nothing in yet: then nothing comes in any more
        return (left.seconds, left.clears)
    }

    private func goOut() {
        stateLock.lock()
        life.out(programGrid(CACurrentMediaTime()), seconds: docSnapshot.animateSeconds, settled: TitleTimeline.settled(docSnapshot))
        stateLock.unlock()
        wake(atOnce: true)
    }

    /// Seconds the running Out still needs (`starting`: as if it began now).
    private func outNow(starting: Bool) -> (seconds: Double, clears: Bool, empty: Bool) {
        let now = programGrid(CACurrentMediaTime())
        stateLock.lock()
        var l = life
        let doc = docSnapshot
        stateLock.unlock()
        if starting { l.out(now, seconds: doc.animateSeconds, settled: TitleTimeline.settled(doc)) }
        guard l.leaving else { return (0, false, false) }
        if !TitleTimeline.isTimed(doc) {
            let s = l.amount(now, seconds: doc.animateSeconds) * max(0.05, doc.animateSeconds)
            return (s, true, s <= 0)
        }
        let c = l.clock(now), left = TitleTimeline.outLeft(doc, c, durations: { media.duration($0) })
        return (left.seconds, left.clears, TitleTimeline.showsNothing(doc, c, durations: { media.duration($0) }))
    }

    /// Off every picture (engine): a title that went out, or whose fields left by themselves, shows itself complete again in Preview.
    func rest() {
        stateLock.lock()
        let needed = life.leaving || (life.taken && docSnapshot.fields.contains { $0.showUntil > 0 })
        if needed { life = TitleLife(); changeAt = [:] }
        fading = false
        let changed = picture.release() || needed
        if changed { dirty = true }
        stateLock.unlock()
        if changed { wake() }
    }

    override func didGoLive() { goLive(until: .now() + 0.04) }

    /// Any thread: how many Ins it has had. With `goLiveAlone` a stinger's cut gets its In even while the main thread is busy.
    var ins: Int { stateLock.withLock { takeCount } }
    /// Off the main thread, right before the cut: starts the In unless it had one since `ins`, or is in a picture already.
    func goLiveAlone(since ins: Int, until deadline: DispatchTime) -> Bool {
        guard stateLock.withLock({ takeCount == ins && !onAir }) else { return false }
        setOffAir(false)
        take(until: deadline)
        setOnAir(true)
        return true
    }
    /// The rest of that In, for the main thread.
    func wentLiveAlone() {
        if document.autoStartCountdown, document.fields.contains(where: { $0.visible && $0.mode == .countdown }) { startCountdown() }
    }

    /// `deadline`: for its first picture (one for all titles of a switch).
    func goLive(until deadline: DispatchTime, complete: Bool = false) {
        take(until: deadline, complete: complete)
        // countdown title: start counting as soon as it is on air (vMix-style); a finished one starts over
        if document.autoStartCountdown, document.fields.contains(where: { $0.visible && $0.mode == .countdown }) {
            startCountdown()
        }
    }

    // MARK: Field API (SetText, SetTextColour, SetTextVisible, SetImage, SetImageVisible, SetColor)

    func fieldIndex(name: String?, index: Int?) -> Int? {
        if let n = name, !n.isEmpty {
            if let i = document.fields.firstIndex(where: { $0.id.caseInsensitiveCompare(n) == .orderedSame }) { return i }
            // allow "Headline" for "Headline.Text"
            if let i = document.fields.firstIndex(where: {
                $0.id.split(separator: ".").first.map(String.init)?.caseInsensitiveCompare(n) == .orderedSame
            }) { return i }
            return nil
        }
        if let i = index {
            let texts = document.fields.indices.filter { document.fields[$0].kind == .text }
            return texts.indices.contains(i) ? texts[i] : nil
        }
        return document.fields.firstIndex { $0.kind == .text }
    }

    func imageFieldIndex(name: String?, index: Int?) -> Int? {
        if let n = name, !n.isEmpty { return fieldIndex(name: n, index: nil) }
        let images = document.fields.indices.filter { document.fields[$0].kind == .image }
        let i = index ?? 0
        return images.indices.contains(i) ? images[i] : nil
    }

    /// A document from data, the API or the Title Desk (not the editor): notes what it wrote, see `liveFields`.
    func writeLive(_ doc: TitleDocument) {
        for (a, b) in zip(document.fields, doc.fields) where a.id == b.id && !a.sameContent(b) { liveFields.insert(a.id) }
        document = doc
        lastLive = document
    }

    /// A clock written as text (scoreboard): it runs on while the title goes out.
    func writeRunning(_ id: String, _ text: String) {
        guard let i = document.fields.firstIndex(where: { $0.id == id }), document.fields[i].text != text else { return }
        stateLock.lock(); picture.run(id, text); stateLock.unlock()
        document.fields[i].text = text
        liveFields.insert(id); lastLive = document
    }

    func applyPreset(_ index: Int) {
        guard document.presets.indices.contains(index) else { return }
        var doc = document
        for (k, v) in doc.presets[index] {
            if let i = doc.fields.firstIndex(where: { $0.id == k }) { doc.fields[i].text = v }
        }
        doc.selectedPreset = index
        document = doc
    }

    func savePreset() {
        var set: [String: String] = [:]
        for f in document.fields where f.kind == .text && f.mode == .plain { set[f.id] = f.text }
        document.presets.append(set)
        document.selectedPreset = document.presets.count - 1
    }

    /// Text currently displayed for a field (for XML state).
    func displayText(_ f: TitleField) -> String {
        switch f.mode {
        case .plain, .ticker: return f.text
        case .clock: return TitleInput.clockString()
        case .countdown:
            stateLock.lock()
            let r = countdown.left(CACurrentMediaTime())
            stateLock.unlock()
            return TitleInput.formatCountdown(r)
        }
    }

    static func formatCountdown(_ s: Double) -> String {
        let total = s.isNaN ? 0 : Int(ceil(min(max(s, -1e12), 1e12)))       // Int(_:) of a larger number stops the app
        let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func clockString() -> String {
        clockFormatter.string(from: Date())
    }

    // MARK: Rendering

    private func render(now: CFTimeInterval) {
        guard let pool = pool, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return }
        stateLock.lock()
        let doc = docSnapshot           // together with takeCount: an In since tick() began has the new text
        let cdText = TitleInput.formatCountdown(countdown.left(now))
        let grid = programGrid(now)
        let clock = timelineClock(grid), take = takeCount
        let anim = life.amount(grid, seconds: doc.animateSeconds)
        let whole = anim >= 1 && !life.leaving && (!life.taken || grid - life.takeAt >= TitleTimeline.settled(doc))
        if life.arrived(grid, seconds: doc.animateSeconds) { life.stand() }
        tickers.onAir(onAir, takes: take)
        stateLock.unlock()
        tickers.atOnce = doc.tickerAtOnce
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        memset(base, 0, CVPixelBufferGetBytesPerRow(pb) * height)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                 bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return }
        if doc.template == .liveCaptions {
            drawCaptions(in: cg, now: grid)
        } else {
            TitleRenderer.draw(doc, in: cg, width: CGFloat(width), height: CGFloat(height), anim: anim,
                               countdown: cdText, tickerTime: tickerClock(now), images: images,
                               time: clock, media: media, tickers: tickers)
        }
        // a picture begun before the last In belongs to the time before it
        storeLock.lock()
        if take >= shownTake { shownTake = take; video.store(pb) }
        if whole { room = Self.hasRoom(base, width: width, height: height, row: CVPixelBufferGetBytesPerRow(pb)) }
        storeLock.unlock()
    }

    private let images = TitleImageCache()
    private let tickers = TitleTickers()            // render queue

    /// Render thread.
    private func drawCaptions(in cg: CGContext, now: CFTimeInterval) {
        stateLock.lock()
        let f = capFrame
        let from = capFromY, exiting = capExiting, start = capStart
        stateLock.unlock()
        guard let f else { return }
        let W = CGFloat(width), H = CGFloat(height)
        let placed = CaptionRenderer.layout(f, W: W, H: H)
        let ms = max(1, f.style.animationMs) / 1000
        let raw = start > 0 ? min(1, (now - start) / ms) : 1
        let e = CGFloat(1 - pow(1 - raw, 3))            // ease-out
        let k = H / 1080
        cg.saveGState()
        cg.translateBy(x: 0, y: H)
        cg.scaleBy(x: 1, y: -1)
        CaptionRenderer.drawChrome(f.style, rowsVisible: !placed.isEmpty, firstRow: placed.first?.rect, in: cg, W: W, H: H)
        var drawnY: [Int: CGFloat] = [:]
        for p in placed {
            var r = p.rect
            var a: CGFloat = 1
            if raw < 1 {
                if let y0 = from[p.row.id] {
                    r.origin.y = y0 + (p.rect.minY - y0) * e
                } else {
                    r.origin.y = p.rect.minY + 17 * k * (1 - e)
                    a = e
                }
            }
            drawnY[p.row.id] = r.minY
            CaptionRenderer.drawRow(p, st: f.style, rect: r, alpha: a, in: cg, H: H)
        }
        if raw < 1 {
            for (p, y0) in exiting {
                var r = p.rect
                r.origin.y = y0 - 26 * k * e
                CaptionRenderer.drawRow(p, st: f.style, rect: r, alpha: 1 - e, in: cg, H: H)
            }
        }
        cg.restoreGState()
        stateLock.lock()
        capLastY = drawnY
        if raw >= 1 { capStart = 0; capExiting = [] }
        stateLock.unlock()
    }
}

/// Loads (and caches) title images from files or URLs. Web images load in the background (a data source can
/// switch logos every row; the render thread must not wait on the network) — `onLoad` asks for a redraw.
final class TitleImageCache {
    private var cache: [String: CGImage] = [:]
    private var loading: Set<String> = []
    private var failed: [String: Date] = [:]
    private var dates: [String: Date] = [:]         // local files: as they were when read (missing: distantPast)
    private var checking: Set<String> = []
    private let lock = NSLock()
    var onLoad: (() -> Void)?
    /// Thumbnails / one-off renders: wait for web images instead of drawing without them.
    var waitForWeb = false

    func image(_ path: String) -> CGImage? {
        if path.isEmpty { return nil }
        lock.lock()
        if let c = cache[path] { lock.unlock(); return c }
        let isWeb = path.hasPrefix("http://") || path.hasPrefix("https://")
        if isWeb, !waitForWeb {
            let retry = failed[path].map { Date().timeIntervalSince($0) > 30 } ?? true
            if !loading.contains(path), retry, let url = URL(string: path) {
                loading.insert(path)
                lock.unlock()
                URLSession.shared.dataTask(with: url) { [weak self] d, _, _ in
                    guard let self else { return }
                    let img = d.flatMap { NSImage(data: $0) }?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    self.lock.lock()
                    self.loading.remove(path)
                    if let img { self.store(path, img) } else { self.failed[path] = Date() }
                    self.lock.unlock()
                    if img != nil { self.onLoad?() }
                    else {      // nothing else draws a title that stands still: ask again when it may be tried again
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 31) { [weak self] in self?.onLoad?() }
                    }
                }.resume()
                return nil
            }
            lock.unlock()
            return nil
        }
        lock.unlock()
        if !isWeb { noteDate(path) }
        let image: NSImage? = isWeb ? URL(string: path).flatMap { NSImage(contentsOf: $0) }
                                    : NSImage(contentsOfFile: (path as NSString).expandingTildeInPath)
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        lock.lock(); store(path, cg); lock.unlock()
        return cg
    }

    private static func fileDate(_ path: String) -> Date {
        let full = (path as NSString).expandingTildeInPath
        return (try? FileManager.default.attributesOfItem(atPath: full))?[.modificationDate] as? Date ?? .distantPast
    }
    /// Before reading, so a save during it counts as newer.
    private func noteDate(_ path: String) {
        let d = Self.fileDate(path)
        lock.lock(); if dates.count >= 256 { dates.removeAll() }; dates[path] = d; lock.unlock()
    }

    /// Files saved again under the same name, or that were missing: read them again (in the background).
    func refresh(_ paths: [String], onlyMissing: Bool) {
        let local = paths.filter { !$0.isEmpty && !$0.hasPrefix("http://") && !$0.hasPrefix("https://") }
        for p in Set(local) {
            guard lock.withLock({ checking.insert(p).inserted }) else { continue }       // its disk has not answered yet
            VolumeQueues.looks.async(p) { [weak self] in
                guard let self else { return }
                defer { self.lock.withLock { _ = self.checking.remove(p) } }
                self.lock.lock(); let was = self.dates[p]; self.lock.unlock()
                // gone for the moment: the picture it has stays
                guard let was, !onlyMissing || was == .distantPast, case let d = Self.fileDate(p), d != .distantPast, d != was else { return }
                self.lock.lock()
                self.cache[p] = nil; self.vectors[p] = nil; self.pdfDocs[p] = nil; self.dates[p] = nil
                self.lock.unlock()
                self.onLoad?()
            }
        }
    }

    // 3.0.1: AI / PDF art stays vector. It is rasterised at the pixel size it is drawn at (one image per
    // file, redone only when the drawn size grows or shrinks a lot), so it is sharp at any output size.
    private var pdfDocs: [String: CGPDFDocument] = [:]
    private var vectors: [String: CGImage] = [:]

    static func isVector(_ path: String) -> Bool {
        let e = (path as NSString).pathExtension.lowercased()
        return e == "pdf" || e == "ai"
    }

    /// Page box (points) of a vector file's first page.
    func vectorBox(_ path: String) -> CGRect? {
        lock.lock(); defer { lock.unlock() }
        return pdfPage(path)?.getBoxRect(.cropBox)
    }

    func vector(_ path: String, pixelWidth pw: Int, pixelHeight ph: Int) -> CGImage? {
        guard pw > 0, ph > 0 else { return nil }
        let w = min(4096, pw), h = min(4096, ph)
        lock.lock(); defer { lock.unlock() }
        if let c = vectors[path], c.width >= Int(Double(w) * 0.98), c.width <= w * 5 / 2 { return c }
        guard let page = pdfPage(path) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: CGFloat(w) / box.width, y: CGFloat(h) / box.height)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        guard let img = ctx.makeImage() else { return nil }
        if vectors.count >= 32 { vectors.removeAll(keepingCapacity: true) }
        vectors[path] = img
        return img
    }

    /// Caller holds the lock.
    private func pdfPage(_ path: String) -> CGPDFPage? {
        if let d = pdfDocs[path] { return d.page(at: 1) }
        if dates[path] == nil { dates[path] = Self.fileDate(path) }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let d = CGPDFDocument(url as CFURL) else { return nil }
        if pdfDocs.count >= 32 { pdfDocs.removeAll(keepingCapacity: true) }
        pdfDocs[path] = d
        return d.page(at: 1)
    }

    /// Caller holds the lock. Data-driven logos can be many: keep the cache bounded.
    private func store(_ path: String, _ img: CGImage) {
        if cache.count >= 96 { cache.removeAll(keepingCapacity: true) }
        cache[path] = img
    }
}

/// Draws a title document (shared by the live input, the template gallery thumbnails and the editor).
enum TitleRenderer {
    /// `anim`: 0 = fully out … 1 = fully in (linear progress; eased here).
    static func draw(_ doc: TitleDocument, in cg: CGContext, width W: CGFloat, height H: CGFloat, anim: Double,
                     countdown: String, tickerTime: Double, images: TitleImageCache,
                     time: TitleClock? = nil, media: TitleMediaCache? = nil, tickers: TitleTickers? = nil) {
        let clock = TitleInput.clockString()
        // 3.0.1: titles with per-field timing / media layers take their own path; every other title is unchanged
        if TitleTimeline.isTimed(doc) {
            drawTimed(doc, in: cg, width: W, height: H, clock: clock, countdown: countdown, tickerTime: tickerTime,
                      images: images, time: time ?? .resting, media: media ?? TitleMediaCache.shared, tickers: tickers)
            return
        }
        let a = max(0, min(1, anim))
        let e = CGFloat(a * a * (3 - 2 * a))
        // top-left origin for layout, text drawn with a local flip
        cg.saveGState()
        cg.translateBy(x: 0, y: H)
        cg.scaleBy(x: 1, y: -1)
        let visible = doc.fields.filter { $0.visible }
        var baseAlpha: CGFloat = 1                      // the in/out effect's alpha (per-element opacity multiplies it)
        let box = visible.reduce(CGRect.null) {
            // (3.0.0: a shape outline reaches half its width outside the box; 0 for every older title)
            $0.union(CGRect(x: $1.x * W, y: $1.y * H, width: $1.w * W, height: $1.h * H).insetBy(dx: -$1.borderWidth * H / 2, dy: -$1.borderWidth * H / 2))
        }
        switch doc.inOutEffect {
        case .fade:
            cg.setAlpha(e); baseAlpha = e
            cg.translateBy(x: 0, y: (1 - e) * H * 0.03)
        case .slideLeft:
            cg.setAlpha(min(1, e * 2.5)); baseAlpha = min(1, e * 2.5)
            let dist = box.isNull ? W * 0.5 : box.maxX + W * 0.02
            cg.translateBy(x: -(1 - e) * dist, y: 0)
        case .slideUp:
            cg.setAlpha(min(1, e * 2.5)); baseAlpha = min(1, e * 2.5)
            let dist = box.isNull ? H * 0.3 : H - box.minY + H * 0.02
            cg.translateBy(x: 0, y: (1 - e) * dist)
        case .slideRight:
            cg.setAlpha(min(1, e * 2.5)); baseAlpha = min(1, e * 2.5)
            let dist = box.isNull ? W * 0.5 : W - box.minX + W * 0.02
            cg.translateBy(x: (1 - e) * dist, y: 0)
        case .slideDown:
            cg.setAlpha(min(1, e * 2.5)); baseAlpha = min(1, e * 2.5)
            let dist = box.isNull ? H * 0.3 : box.maxY + H * 0.02
            cg.translateBy(x: 0, y: -(1 - e) * dist)
        case .wipe, .wipeFromRight, .wipeFromBottom, .wipeFromTop:
            if !box.isNull, let c = doc.inOutEffect.wipeClip(box, shown: e, H: H) { cg.clip(to: c) }
        case .pop:
            let s = 0.6 + 0.4 * e + 0.06 * sin(e * .pi)     // slight overshoot
            cg.setAlpha(min(1, e * 1.8)); baseAlpha = min(1, e * 1.8)
            if !box.isNull {
                cg.translateBy(x: box.midX, y: box.midY)
                cg.scaleBy(x: s, y: s)
                cg.translateBy(x: -box.midX, y: -box.midY)
            }
        }
        if a <= 0.001 { cg.restoreGState(); return }

        for f in visible {
            let rect = CGRect(x: f.x * W, y: f.y * H, width: f.w * W, height: f.h * H)
            // 3.0.0: per-element opacity / rotation (only when set: untouched titles take no extra step)
            let wrapped = f.opacity < 1 || f.rotation != 0
            if wrapped {
                cg.saveGState()
                if f.opacity < 1 { cg.setAlpha(baseAlpha * CGFloat(max(0, f.opacity))) }
                if f.rotation != 0 {
                    cg.translateBy(x: rect.midX, y: rect.midY)
                    cg.rotate(by: CGFloat(f.rotation) * .pi / 180)
                    cg.translateBy(x: -rect.midX, y: -rect.midY)
                }
            }
            drawContent(f, rect: rect, W: W, H: H, in: cg, doc: doc, countdown: countdown, clock: clock,
                        tickerTime: tickerTime, images: images, tickers: tickers)
            if wrapped { cg.restoreGState() }
        }
        cg.restoreGState()
    }

    /// One field's content in `rect` (top-left-origin context).
    static func drawContent(_ f: TitleField, rect: CGRect, W: CGFloat, H: CGFloat, in cg: CGContext, doc: TitleDocument,
                            countdown: String, clock: String, tickerTime: Double, images: TitleImageCache,
                            time: TitleClock = .resting, media: TitleMediaCache? = nil, tickers: TitleTickers? = nil) {
        switch f.kind {
        case .shape:
            cg.saveGState()
            let path: CGPath = f.ellipse
                ? CGPath(ellipseIn: rect, transform: nil)
                : f.cornerRadius > 0
                ? CGPath(roundedRect: rect, cornerWidth: min(rect.width / 2, CGFloat(f.cornerRadius) * H),
                         cornerHeight: min(rect.height / 2, CGFloat(f.cornerRadius) * H), transform: nil)
                : CGPath(rect: rect, transform: nil)
            if f.gradient.count >= 2, let grad = Self.gradient(f.gradient) {
                cg.addPath(path)
                cg.clip()
                cg.drawLinearGradient(grad,
                                      start: CGPoint(x: rect.minX + CGFloat(f.gradX0) * rect.width, y: rect.minY + CGFloat(f.gradY0) * rect.height),
                                      end: CGPoint(x: rect.minX + CGFloat(f.gradX1) * rect.width, y: rect.minY + CGFloat(f.gradY1) * rect.height),
                                      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            } else if !f.color2.isEmpty, HexColor.parse(f.color2) != nil,
               let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: [HexColor.cgColor(f.color), HexColor.cgColor(f.color2)] as CFArray,
                                     locations: [0, 1]) {
                cg.addPath(path)
                cg.clip()
                let full = rect.width >= W * 0.99 && rect.height >= H * 0.99
                cg.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.minY),
                                      end: full ? CGPoint(x: rect.maxX, y: rect.maxY) : CGPoint(x: rect.maxX, y: rect.minY),
                                      options: [])
            } else {
                cg.setFillColor(HexColor.cgColor(f.color))
                cg.addPath(path)
                TitleInk.paint { cg.fillPath() }
            }
            cg.restoreGState()
            if f.borderWidth > 0, HexColor.parse(f.borderColor) != nil {       // 3.0.0: outline
                cg.saveGState()
                cg.setStrokeColor(HexColor.cgColor(f.borderColor))
                cg.setLineWidth(max(0.5, CGFloat(f.borderWidth) * H))
                cg.addPath(path)
                TitleInk.paint { cg.strokePath() }
                cg.restoreGState()
            }
        case .image where TitleImageCache.isVector(f.imagePath):
            if let box = images.vectorBox(f.imagePath), box.width > 0, box.height > 0 {
                let ia = box.width / box.height
                var r = rect
                if f.stretch {
                } else if rect.width / max(1, rect.height) > ia {
                    r.size.width = rect.height * ia
                    r.origin.x = rect.midX - r.width / 2
                } else {
                    r.size.height = rect.width / ia
                    r.origin.y = rect.midY - r.height / 2
                }
                let dev = r.applying(cg.userSpaceToDeviceSpaceTransform)
                if let img = images.vector(f.imagePath, pixelWidth: titlePixels(dev.width), pixelHeight: titlePixels(dev.height)) {
                    cg.saveGState()
                    cg.translateBy(x: 0, y: r.maxY + r.minY)
                    cg.scaleBy(x: 1, y: -1)
                    cg.draw(img, in: r)
                    cg.restoreGState()
                }
            }
        case .image:
            if let img = images.image(f.imagePath) {
                let ia = CGFloat(img.width) / CGFloat(max(1, img.height))
                var r = rect
                if f.stretch {
                    // 3.0.0: fill the box, aspect ratio ignored
                } else if rect.width / max(1, rect.height) > ia {
                    r.size.width = rect.height * ia
                    r.origin.x = rect.midX - r.width / 2
                } else {
                    r.size.height = rect.width / ia
                    r.origin.y = rect.midY - r.height / 2
                }
                cg.saveGState()
                cg.translateBy(x: 0, y: r.maxY + r.minY)
                cg.scaleBy(x: 1, y: -1)
                cg.draw(img, in: r)
                cg.restoreGState()
            }
        case .text:
            let text: String
            switch f.mode {
            case .plain, .ticker: text = f.text
            case .countdown: text = countdown
            case .clock: text = clock
            }
            drawText(f.uppercase ? text.uppercased() : text, field: f, rect: rect, frameH: H, in: cg,
                     ticker: f.mode == .ticker ? doc.tickerSpeed : nil, tickerTime: tickerTime, tickers: tickers)
        case .table:
            drawTable(f, rect: rect, frameH: H, in: cg, time: tickerTime)
        case .video, .lottie:
            drawMedia(f, rect: rect, in: cg, doc: doc, time: time, media: media ?? TitleMediaCache.shared)
        }
    }

    /// 3.0.1: per-field In/Out (delay, own effect, auto-out) and media layers (movie, Lottie).
    static func drawTimed(_ doc: TitleDocument, in cg: CGContext, width W: CGFloat, height H: CGFloat, clock: String,
                          countdown: String, tickerTime: Double, images: TitleImageCache, time: TitleClock, media: TitleMediaCache,
                          tickers: TitleTickers? = nil) {
        cg.saveGState()
        cg.translateBy(x: 0, y: H)
        cg.scaleBy(x: 1, y: -1)
        for f0 in doc.fields where f0.visible && !f0.isLottieText {
          // a running "data changed" animation draws the old text going out, then the new one coming in
          for (f, changeAmount, changeEffect) in TitleTimeline.changePasses(f0, doc, time) {
            let rect = CGRect(x: f.x * W, y: f.y * H, width: f.w * W, height: f.h * H)
            var (amount, effect) = TitleTimeline.presence(f, doc, time)
            if let ca = changeAmount, amount >= 0.999 { amount = ca; effect = changeEffect }
            if amount <= 0.001 && !(f.kind == .video || f.kind == .lottie) { continue }
            cg.saveGState()
            var alpha: CGFloat = 1
            if f.kind == .video || f.kind == .lottie {
                // media layers animate themselves; only an explicit field effect moves them
                if !f.animIn.isEmpty || !f.animOut.isEmpty || f.showUntil > 0 {
                    alpha = TitleTimeline.apply(effect, amount: amount, rect: rect, W: W, H: H, in: cg)
                }
            } else {
                alpha = TitleTimeline.apply(effect, amount: amount, rect: rect, W: W, H: H, in: cg)
            }
            if alpha <= 0.001 { cg.restoreGState(); continue }
            if changeAmount == nil, !f.animLoop.isEmpty {
                alpha *= TitleTimeline.applyLoop(f.animLoop, t: time.rest ? 0 : time.t, amount: min(1, amount), rect: rect, H: H, in: cg)
            }
            cg.setAlpha(alpha * CGFloat(max(0, min(1, f.opacity))))
            if f.rotation != 0 {
                cg.translateBy(x: rect.midX, y: rect.midY)
                cg.rotate(by: CGFloat(f.rotation) * .pi / 180)
                cg.translateBy(x: -rect.midX, y: -rect.midY)
            }
            drawContent(f, rect: rect, W: W, H: H, in: cg, doc: doc, countdown: countdown, clock: clock,
                        tickerTime: tickerTime, images: images, time: time, media: media,
                        tickers: f.animChange.isEmpty ? tickers : nil)       // a "data changed" animation brings the new text itself
            cg.restoreGState()
          }
        }
        cg.restoreGState()
    }

    static func drawMedia(_ f: TitleField, rect: CGRect, in cg: CGContext, doc: TitleDocument, time: TitleClock, media: TitleMediaCache) {
        if f.kind == .lottie {
            guard let comp = media.lottie(f.imagePath),
                  let mt = TitleTimeline.mediaTime(f, time, duration: comp.duration) else { return }
            var opts = LottieDrawOptions()
            for s in doc.fields where s.lottieField == f.id && !s.lottieLayer.isEmpty {
                opts.texts[s.lottieLayer] = s.visible ? (s.uppercase ? s.text.uppercased() : s.text) : ""
                if HexColor.parse(s.color) != nil { opts.textColors[s.lottieLayer] = HexColor.cgColor(s.color) }
            }
            LottieRenderer.draw(comp, frame: comp.inPoint + mt * comp.frameRate, in: cg, rect: rect, options: opts)
            return
        }
        let d = media.duration(f)
        guard let mt = TitleTimeline.mediaTime(f, time, duration: d), let img = media.frame(f, at: mt) else { return }
        drawImage(img, field: f, rect: rect, in: cg)
    }

    static func drawImage(_ img: CGImage, field f: TitleField, rect: CGRect, in cg: CGContext) {
        let ia = CGFloat(img.width) / CGFloat(max(1, img.height))
        var r = rect
        if f.stretch {
        } else if rect.width / max(1, rect.height) > ia {
            r.size.width = rect.height * ia
            r.origin.x = rect.midX - r.width / 2
        } else {
            r.size.height = rect.width / ia
            r.origin.y = rect.midY - r.height / 2
        }
        cg.saveGState()
        cg.translateBy(x: 0, y: r.maxY + r.minY)
        cg.scaleBy(x: 1, y: -1)
        cg.draw(img, in: r)
        cg.restoreGState()
    }

    /// Rows per page and row height of a table field (shared with the live input's page-turn check).
    static func tableGeometry(_ f: TitleField, model m: TitleTableModel, rect: CGRect, frameH H: CGFloat)
        -> (perPage: Int, rowH: CGFloat) {
        let headerRows: CGFloat = m.header == nil ? 0 : 1
        if f.tableRows > 0 { return (f.tableRows, rect.height / (CGFloat(f.tableRows) + headerRows)) }
        let rowH = max(4, CGFloat(f.fontSize) * H * 1.7)
        let rows = rect.height / rowH   // a broken document (NaN, 1e300) must not trap on the render thread
        return (max(1, (rows.isFinite ? Int(min(rows, 10_000)) : 1) - Int(headerRows)), rowH)
    }

    /// Table field: header row, alternating row fills, highlighted (selected) row, auto-sized columns,
    /// pages of rows (turned by hand, by the highlighted row, or every n seconds).
    static func drawTable(_ f: TitleField, rect: CGRect, frameH H: CGFloat, in cg: CGContext, time: Double) {
        let m = TitleTableModel(text: f.text, header: f.tableHeader, columns: f.tableColumns)
        guard !m.columns.isEmpty, rect.width > 4, rect.height > 4 else { return }
        let (perPage, rowH) = tableGeometry(f, model: m, rect: rect, frameH: H)
        let page = m.page(perPage: perPage, chosen: f.tablePage, seconds: f.tablePageSeconds, time: time,
                          highlight: f.tableFollow ? f.tableHighlight : -1)
        let size = min(CGFloat(f.fontSize) * H, rowH * 0.62)
        let gap = rowH > 12 ? max(1, rowH * 0.07) : 0
        let pad = size * 0.45
        let weights = m.weights()
        let total = max(1, weights.reduce(0, +))
        var xs: [CGFloat] = [rect.minX]
        for w in weights { xs.append(xs.last! + rect.width * CGFloat(w / total)) }
        let radius = min(rowH / 2, CGFloat(f.cornerRadius) * H)

        func fill(_ y: CGFloat, _ hex: String) {
            guard !hex.isEmpty, HexColor.parse(hex) != nil else { return }
            let r = CGRect(x: rect.minX, y: y, width: rect.width, height: rowH - gap)
            cg.setFillColor(HexColor.cgColor(hex))
            cg.addPath(radius > 0 ? CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
                                  : CGPath(rect: r, transform: nil))
            TitleInk.paint { cg.fillPath() }
        }
        func cells(_ row: [String], _ y: CGFloat, color: String, bold: Bool) {
            for (k, c) in m.columns.enumerated() {
                let text = m.cell(row, c)
                guard !text.isEmpty else { continue }
                var cf = f
                cf.fontSize = Double(size / H)
                cf.color = color
                cf.bold = bold
                cf.align = m.align(c)
                let r = CGRect(x: xs[k] + pad, y: y, width: max(1, xs[k + 1] - xs[k] - 2 * pad), height: rowH - gap)
                drawText(text, field: cf, rect: r, frameH: H, in: cg, ticker: nil, tickerTime: 0)
            }
        }

        var y = rect.minY
        if let header = m.header {
            fill(y, f.tableHeaderFill)
            cells(header, y, color: f.tableHeaderColor, bold: true)
            y += rowH
        }
        let first = page * perPage
        for (k, row) in m.rows(page: page, perPage: perPage).enumerated() {
            let index = first + k
            let lit = index == f.tableHighlight
            fill(y, lit ? f.tableHighlightFill : (k % 2 == 1 && !f.tableAltFill.isEmpty ? f.tableAltFill : f.tableRowFill))
            cells(row, y, color: lit ? f.tableHighlightColor : f.color, bold: f.bold)
            y += rowH
        }
    }

    /// Gradient from colour stops (sorted by position). nil when a colour doesn't parse.
    static func gradient(_ stops: [TitleGradientStop]) -> CGGradient? {
        let sorted = stops.sorted { $0.pos < $1.pos }
        guard sorted.allSatisfy({ HexColor.parse($0.color) != nil }) else { return nil }
        return CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: sorted.map { HexColor.cgColor($0.color) } as CFArray,
                          locations: sorted.map { CGFloat(max(0, min(1, $0.pos))) })
    }

    /// CoreText weight (-1…1) for a weight name ("light", "semibold" …); nil = unknown name.
    static func weightValue(_ name: String) -> CGFloat? {
        switch name.lowercased() {
        case "thin": return -0.6
        case "extralight", "ultralight": return -0.5
        case "light": return -0.4
        case "regular", "normal": return 0
        case "medium": return 0.23
        case "semibold", "demibold": return 0.3
        case "bold": return 0.4
        case "extrabold", "ultrabold", "heavy": return 0.56
        case "black": return 0.62
        default: return nil
        }
    }

    static func font(_ f: TitleField, size: CGFloat) -> CTFont {
        if let w = weightValue(f.weight) {                      // 3.0.0: named weight
            let base = CTFontCreateWithName(f.fontName as CFString, size, nil)
            let attrs: [CFString: Any] = [kCTFontFamilyNameAttribute: CTFontCopyFamilyName(base),
                                          kCTFontTraitsAttribute: [kCTFontWeightTrait: w]]
            return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attrs as CFDictionary), size, nil)
        }
        if f.bold {
            let bold = CTFontCreateWithName((f.fontName + " Bold") as CFString, size, nil)
            // fall back to a traits-bold variant when "<name> Bold" doesn't exist
            if (CTFontCopyFamilyName(bold) as String) == f.fontName { return bold }
            let base = CTFontCreateWithName(f.fontName as CFString, size, nil)
            return CTFontCreateCopyWithSymbolicTraits(base, size, nil, .boldTrait, .boldTrait) ?? base
        }
        return CTFontCreateWithName(f.fontName as CFString, size, nil)
    }

    static func drawText(_ words: String, field f: TitleField, rect: CGRect, frameH: CGFloat, in cg: CGContext,
                         ticker: Double?, tickerTime: Double, tickers: TitleTickers? = nil) {
        var text = words
        if text.isEmpty, let ticker, let tickers {
            _ = tickers.pieces(f.id, text, time: tickerTime, speed: ticker, width: rect.width, gap: 0) { _ in 0 }
        }
        guard !text.isEmpty else { return }
        if ticker == nil && (f.wrap || !f.valign.isEmpty) {     // 3.0.0: box layout (imported GT titles)
            drawTextBlock(text, field: f, rect: rect, frameH: frameH, in: cg)
            return
        }
        var size = CGFloat(f.fontSize) * frameH
        func makeLine(_ s: CGFloat, stroke: Bool, _ words: String? = nil) -> CTLine {
            var attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font(f, size: s),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): HexColor.cgColor(f.color),
            ]
            if stroke {
                attrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = HexColor.cgColor(f.strokeColor)
                attrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = max(1, f.strokeWidth) * 2
            }
            return CTLineCreateWithAttributedString(NSAttributedString(string: words ?? text, attributes: attrs))
        }
        let running = ticker == nil ? nil : tickers
        func laid(_ s: String, stroke: Bool = false) -> (line: CTLine, width: CGFloat) {        // a ticker's
            guard let running else { let l = makeLine(size, stroke: stroke, s); return (l, CTLineGetBoundsWithOptions(l, .useOpticalBounds).width) }
            return running.line(s, .init(font: font(f, size: size), color: f.color, stroke: stroke ? f.strokeColor : nil, strokeWidth: stroke ? f.strokeWidth : 0)) {
                makeLine(size, stroke: stroke, s)
            }
        }
        var (line, width) = laid(text)
        if ticker == nil {
            while width > rect.width && size > 8 {      // shrink to fit
                size *= 0.92
                (line, width) = laid(text)
            }
        }
        var x = rect.minX, before: [(line: CTLine, x: CGFloat, text: String)] = []       // before: ticker texts that are on their way out
        if let speed = ticker, let tickers {
            let runs = tickers.pieces(f.id, text, time: tickerTime, speed: speed, width: rect.width, gap: size * 1.5) {
                laid($0).width
            }
            for r in runs { before.append((laid(r.text).line, rect.maxX - r.moved, r.text)) }
            guard let last = before.popLast() else { return }
            line = last.line; x = last.x
            text = last.text
        } else if let speed = ticker {
            let travel = rect.width + width
            let offset = CGFloat(tickerTime * speed) * rect.width
            x = rect.maxX - offset.truncatingRemainder(dividingBy: max(1, travel))
        } else if f.align == "center" {
            x = rect.midX - width / 2
        } else if f.align == "right" {
            x = rect.maxX - width
        }
        let ascent = CTFontGetAscent(font(f, size: size))
        let baseline = rect.midY + ascent * 0.35
        cg.saveGState()
        cg.clip(to: rect.insetBy(dx: ticker == nil ? -size : 0, dy: -size * 0.3))
        let stroked = !f.strokeColor.isEmpty && f.strokeWidth > 0 && HexColor.parse(f.strokeColor) != nil
        for r in before + [(line, x, text)] {
            cg.saveGState()
            cg.translateBy(x: r.x, y: baseline)
            cg.scaleBy(x: 1, y: -1)
            drawGlow(r.line, field: f, size: size, in: cg)
            drawLine(r.line, outline: stroked ? laid(r.text, stroke: true).line : nil, field: f, size: size, in: cg)
            cg.restoreGState()
        }
        cg.restoreGState()
    }

    /// The letters at the origin, with the field's outline under them and its drop shadow (under the lowest of the two).
    private static func drawLine(_ line: CTLine, outline: CTLine?, field f: TitleField, size: CGFloat, in cg: CGContext) {
        let lowest = outline ?? line
        cg.textPosition = .zero
        if f.shadow {
            TitleInk.line(lowest, cg, shadow: .init(offset: CGSize(width: size * 0.04, height: -size * 0.06), blur: size * 0.18,
                                                    color: CGColor(gray: 0, alpha: 0.75)), outline: outline != nil)
        } else {
            TitleInk.line(lowest, cg)
        }
        if outline != nil {
            cg.textPosition = .zero
            TitleInk.line(line, cg)
        }
    }

    /// 3.0.1: a soft glow (two blurred passes of the glyphs in the glow colour) under the text. Nothing when off.
    static func drawGlow(_ line: CTLine, field f: TitleField, size: CGFloat, in cg: CGContext) {
        guard !f.glowColor.isEmpty, HexColor.parse(f.glowColor) != nil else { return }
        let c = HexColor.cgColor(f.glowColor)
        cg.textPosition = .zero
        TitleInk.line(line, cg, shadow: .init(offset: .zero, blur: max(1, size * CGFloat(min(1, max(0.05, f.glowSize)))), color: c),
                      outline: false, times: 2)
        cg.textPosition = .zero
    }

    /// 3.0.0: text laid out inside its box: explicit line breaks, word wrapping (`wrap`), line spacing and
    /// vertical alignment. The font shrinks until everything fits, like the single-line path does.
    static func drawTextBlock(_ text: String, field f: TitleField, rect: CGRect, frameH: CGFloat, in cg: CGContext) {
        let paragraphs = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let stroked = !f.strokeColor.isEmpty && f.strokeWidth > 0 && HexColor.parse(f.strokeColor) != nil
        struct Row { var line: CTLine; var strokeLine: CTLine?; var width: CGFloat; var ascent: CGFloat; var pitch: CGFloat }
        func attrs(_ s: CGFloat, stroke: Bool) -> [NSAttributedString.Key: Any] {
            var a: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font(f, size: s),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): HexColor.cgColor(f.color),
            ]
            if stroke {
                a[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = HexColor.cgColor(f.strokeColor)
                a[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = max(1, f.strokeWidth) * 2
            }
            return a
        }
        func layout(_ s: CGFloat) -> [Row] {
            var rows: [Row] = []
            let mult = f.lineSpacing > 0 ? CGFloat(min(4, max(0.5, f.lineSpacing))) : 1
            for p in paragraphs {
                let src = p.isEmpty ? " " : p
                let plain = NSAttributedString(string: src, attributes: attrs(s, stroke: false))
                let edge = stroked ? NSAttributedString(string: src, attributes: attrs(s, stroke: true)) : nil
                var ranges: [CFRange] = []
                if f.wrap {
                    let ts = CTTypesetterCreateWithAttributedString(plain)
                    var start = 0
                    while start < plain.length {
                        let n = max(1, CTTypesetterSuggestLineBreak(ts, start, Double(max(1, rect.width))))
                        ranges.append(CFRange(location: start, length: n))
                        start += n
                    }
                } else {
                    ranges = [CFRange(location: 0, length: plain.length)]
                }
                for r in ranges {
                    let nsr = NSRange(location: r.location, length: r.length)
                    let line = CTLineCreateWithAttributedString(plain.attributedSubstring(from: nsr))
                    var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
                    let w = CGFloat(CTLineGetTypographicBounds(line, &a, &d, &l)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
                    rows.append(Row(line: line,
                                    strokeLine: edge.map { CTLineCreateWithAttributedString($0.attributedSubstring(from: nsr)) },
                                    width: max(0, w), ascent: a, pitch: (a + d + l) * mult))
                }
            }
            return rows
        }
        var size = CGFloat(f.fontSize) * frameH
        var rows = layout(size)
        var tries = 0
        func overflows(_ r: [Row]) -> Bool {
            r.reduce(0) { $0 + $1.pitch } > rect.height + 0.5 || (!f.wrap && (r.map(\.width).max() ?? 0) > rect.width + 0.5)
        }
        while overflows(rows) && size > 8 && tries < 30 {
            size *= 0.92
            rows = layout(size)
            tries += 1
        }
        let total = rows.reduce(0) { $0 + $1.pitch }
        var y = rect.minY
        switch f.valign {
        case "center": y = rect.midY - total / 2
        case "bottom": y = rect.maxY - total
        default: break
        }
        cg.saveGState()
        cg.clip(to: rect.insetBy(dx: -size * 0.25, dy: -size * 0.3))
        for r in rows {
            var x = rect.minX
            if f.align == "center" { x = rect.midX - r.width / 2 } else if f.align == "right" { x = rect.maxX - r.width }
            cg.saveGState()
            cg.translateBy(x: x, y: y + r.ascent)
            cg.scaleBy(x: 1, y: -1)
            drawGlow(r.line, field: f, size: size, in: cg)
            drawLine(r.line, outline: r.strokeLine, field: f, size: size, in: cg)
            cg.restoreGState()
            y += r.pitch
        }
        cg.restoreGState()
    }

    /// Small preview image for the template gallery / editor (transparent areas on a dark checker).
    static func thumbnail(_ doc: TitleDocument, width: Int = 384, height: Int = 216, images: TitleImageCache) -> CGImage? {
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        let cell = CGFloat(height) / 12
        for yy in 0..<13 {
            for xx in 0..<Int(CGFloat(width) / cell) + 1 {
                cg.setFillColor(CGColor(gray: (xx + yy) % 2 == 0 ? 0.22 : 0.27, alpha: 1))
                TitleInk.paint { cg.fill(CGRect(x: CGFloat(xx) * cell, y: CGFloat(yy) * cell, width: cell, height: cell)) }
            }
        }
        draw(doc, in: cg, width: CGFloat(width), height: CGFloat(height), anim: 1,
             countdown: TitleInput.formatCountdown(doc.countdownSeconds), tickerTime: 2.5, images: images)
        return cg.makeImage()
    }
}

/// Device pixels for a size from a document (finite, 1…8192): corrupt numbers must not trap while on air.
func titlePixels(_ v: CGFloat) -> Int { v.isFinite ? Int(min(8192, max(1, abs(v).rounded(.up)))) : 1 }
