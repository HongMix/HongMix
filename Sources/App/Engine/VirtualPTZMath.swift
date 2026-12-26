import Foundation
import CoreGraphics

// 3.0.0 Virtual PTZ: the pure part (no UI, no Metal, no Vision) so tests/virtualptz can compile it alone.
// Coordinates: the source picture, 0…1, origin top-left. A box keeps the output's aspect: only its centre and
// width are stored, the height follows from the source and output aspects.

/// The output region of one Virtual PTZ input: centre and width (fraction of the source width).
struct VPTZBox: Codable, Equatable {
    var cx: Double = 0.5
    var cy: Double = 0.5
    var w: Double = 1

    init(cx: Double = 0.5, cy: Double = 0.5, w: Double = 1) { self.cx = cx; self.cy = cy; self.w = w }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys, _ d: Double) -> Double {
            let x = ((try? c.decodeIfPresent(Double.self, forKey: k)) ?? nil) ?? d
            return x.isFinite ? x : d
        }
        cx = v(.cx, 0.5); cy = v(.cy, 0.5); w = v(.w, 1)
    }
}

/// Source and output shapes. `src` / `out` = width / height.
struct VPTZGeometry: Equatable {
    var src: Double = 16.0 / 9
    var out: Double = 16.0 / 9
    /// Source width in pixels (zoom-quality warning); 0 = unknown.
    var srcPixels: Double = 1920
    var outPixels: Double = 1920

    /// Narrowest box: 10× zoom.
    static let minW = 0.1

    /// Box height as a fraction of the source height.
    func height(_ w: Double) -> Double { w * src / max(0.01, out) }
    /// Widest box that still fits the source with the output's aspect.
    var maxW: Double { min(1, max(0.01, out) / max(0.01, src)) }

    /// The box inside the source: width limited, centre moved so no edge leaves the picture.
    func clamp(_ b: VPTZBox) -> VPTZBox {
        let w = min(maxW, max(Self.minW, b.w.isFinite ? b.w : 1))
        let h = height(w)
        func c(_ v: Double, _ half: Double) -> Double {
            guard v.isFinite else { return 0.5 }
            return half >= 0.5 ? 0.5 : min(1 - half, max(half, v))
        }
        return VPTZBox(cx: c(b.cx, w / 2), cy: c(b.cy, h / 2), w: w)
    }

    func rect(_ b: VPTZBox) -> CGRect {
        let h = height(b.w)
        return CGRect(x: b.cx - b.w / 2, y: b.cy - h / 2, width: b.w, height: h)
    }

    /// Box from a rectangle the operator drew (keeps its centre; the output's aspect wins on the other side).
    func box(around r: CGRect) -> VPTZBox {
        let w = max(Double(r.width), Double(r.height) * out / max(0.01, src))
        return clamp(VPTZBox(cx: Double(r.midX), cy: Double(r.midY), w: w))
    }

    var full: VPTZBox { clamp(VPTZBox(cx: 0.5, cy: 0.5, w: 1)) }

    /// How many output pixels one source pixel becomes (> 1.5: the picture gets soft).
    func upscale(_ b: VPTZBox) -> Double {
        guard srcPixels > 0, outPixels > 0 else { return 1 }
        return outPixels / (b.w * srcPixels)
    }
    static let softAbove = 1.5

    /// Zoom as the operator reads it (1× = whole picture width).
    func zoom(_ b: VPTZBox) -> Double { maxW / max(0.001, b.w) }
}

/// Where the mixer shader (sampleLayer, fit mode) has to put the source so the box fills the output.
struct VPTZPlacement: Equatable {
    var zoom: Float
    var panX: Float
    var panY: Float

    /// fitUV scales the source by (1, da/sa) or (sa/da, 1); zoom undoes that over the box, pan centres it.
    init(_ b: VPTZBox, _ g: VPTZGeometry) {
        let sx = g.src > g.out ? 1 : g.src / max(0.01, g.out)
        let h = g.height(b.w)
        zoom = Float(1 / max(0.0001, b.w * sx))
        panX = Float((1 - 2 * b.cx) / max(0.0001, b.w))
        panY = Float((2 * b.cy - 1) / max(0.0001, h))
    }
}

enum VPTZHorizontal: String, Codable, CaseIterable { case center, left, right }

/// Auto-follow framing. Never zooms: the box keeps the size the operator drew.
struct VPTZFollowSettings: Codable, Equatable {
    /// Space above the head, fraction of the box height.
    var headroom: Double = 0.08
    /// Where the person sits across: centre, or on the left / right third.
    var horizontal: VPTZHorizontal = .center
    /// 0 = smooth (slow glide) … 1 = fast.
    var speed: Double = 0.4
    /// Small movement ignored, fraction of the box size.
    var deadzone: Double = 0.06
    /// Person gone for a few seconds: glide to the whole picture (off: hold the last framing).
    var wideWhenLost = false

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VPTZFollowSettings()
        func f(_ k: CodingKeys, _ v: Double, _ lo: Double, _ hi: Double) -> Double {
            let x = ((try? c.decodeIfPresent(Double.self, forKey: k)) ?? nil) ?? v
            return x.isFinite ? min(hi, max(lo, x)) : v
        }
        headroom = f(.headroom, d.headroom, 0, 0.4)
        speed = f(.speed, d.speed, 0, 1)
        deadzone = f(.deadzone, d.deadzone, 0, 0.4)
        horizontal = ((try? c.decodeIfPresent(VPTZHorizontal.self, forKey: .horizontal)) ?? nil) ?? d.horizontal
        wideWhenLost = ((try? c.decodeIfPresent(Bool.self, forKey: .wideWhenLost)) ?? nil) ?? false
    }

    /// Spring stiffness (1/s): smooth 0.8 … fast 6.
    var rate: Double { 0.8 + 5.2 * speed * speed }
    /// Speed limit in box widths per second: smooth 0.35 … fast 3.
    var maxSpeed: Double { 0.35 + 2.65 * speed }
}

enum VPTZFollow {
    /// The box that frames `person` (source coordinates) with the box's own size, or nil = stay (inside the deadzone).
    static func target(person p: CGRect, current: VPTZBox, geo: VPTZGeometry, settings s: VPTZFollowSettings) -> VPTZBox {
        let w = current.w, h = geo.height(w)
        var cx = Double(p.midX)
        switch s.horizontal {
        case .center: break
        case .left: cx += w / 6       // person on the left third
        case .right: cx -= w / 6
        }
        // head (top of the person) sits `headroom` below the box top; a person taller than the box: same rule
        let cy = Double(p.minY) - s.headroom * h + h / 2
        var t = current
        if abs(cx - current.cx) > s.deadzone * w { t.cx = cx }
        if abs(cy - current.cy) > s.deadzone * h { t.cy = cy }
        return geo.clamp(t)
    }
}

/// In / out easing for eased moves and preset recalls.
enum VPTZEase {
    static func inOut(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }
    /// Centre straight, width in even zoom steps (log), so a zoom never seems to speed up at the end.
    static func lerp(_ a: VPTZBox, _ b: VPTZBox, _ t: Double) -> VPTZBox {
        let w = exp(log(max(1e-4, a.w)) + (log(max(1e-4, b.w)) - log(max(1e-4, a.w))) * t)
        return VPTZBox(cx: a.cx + (b.cx - a.cx) * t, cy: a.cy + (b.cy - a.cy) * t, w: w)
    }
}

/// The moving box, stepped by time (render thread, display thread, UI: any caller; the newest time wins).
/// Plain value, no heap: copied under one short lock by VirtualPTZLive.
struct VPTZMotion {
    struct Ease { var from: VPTZBox; var to: VPTZBox; var start: Double; var duration: Double }

    var box = VPTZBox()
    var geo = VPTZGeometry()
    private(set) var vx = 0.0, vy = 0.0          // follow spring velocity (source units / s)
    private(set) var ease: Ease?
    /// Joystick rates −1…1 (+x right, +y down, +z zoom in); they stop by themselves at `joyUntil` (no keep-alive).
    private(set) var joy = (x: 0.0, y: 0.0, z: 0.0)
    private(set) var joyUntil = 0.0
    private(set) var follow: VPTZBox?
    var followSettings = VPTZFollowSettings()
    private(set) var lastT = -1.0
    /// Changes when the operator takes over: a detection that started before may not move the box any more.
    private(set) var followToken = 0

    /// After this long without a step (nobody drew the input) the follow box jumps to where it belongs.
    static let gapSnap = 0.5
    /// Joystick: box widths per second at full deflection; zoom: e-folds per second.
    static let joyPan = 0.8, joyZoom = 0.9

    var moving: Bool { ease != nil || joyUntil > lastT }
    /// Where the box is going (end of an eased move, the follow target), or where it is.
    var resting: VPTZBox { ease?.to ?? follow ?? box }

    mutating func jump(_ b: VPTZBox) { box = geo.clamp(b); ease = nil; vx = 0; vy = 0; if follow != nil { follow = box } }

    mutating func move(to b: VPTZBox, duration: Double, now: Double) {
        let to = geo.clamp(b)
        guard duration > 0.01 else { jump(to); return }
        ease = Ease(from: box, to: to, start: now, duration: duration)
        vx = 0; vy = 0
        if follow != nil { follow = to }
    }

    mutating func joystick(x: Double, y: Double, z: Double, now: Double, hold: Double = 0.5) {
        joy = (max(-2, min(2, x)), max(-2, min(2, y)), max(-2, min(2, z)))   // 3.0.2: ±2 (PTZ Control Speed > 60 %)
        joyUntil = (joy.x == 0 && joy.y == 0 && joy.z == 0) ? 0 : now + hold
        if joyUntil > 0 { ease = nil }
    }

    /// nil = not following (manual).
    mutating func setFollow(_ target: VPTZBox?) {
        follow = target.map { geo.clamp($0) }
        if target == nil { vx = 0; vy = 0 }
    }

    /// Follow ends (manual take-over).
    mutating func release() {
        followToken &+= 1
        setFollow(nil)
    }

    /// The detector's "person found": `acquire` = first sight, `back` = found after going wide. false = the
    /// operator took over since the detector got `token`, nothing moved.
    @discardableResult
    mutating func steerFound(person: CGRect, width: Double, settings: VPTZFollowSettings, acquire: Bool, back: Bool,
                             token: Int, now: Double) -> Bool {
        guard token == followToken else { return false }
        let base = follow ?? box
        let t = VPTZFollow.target(person: person, current: VPTZBox(cx: base.cx, cy: base.cy, w: width),
                                  geo: geo, settings: settings)
        followSettings = settings
        if acquire, ease == nil, VPTZFollow.far(box, t, settings) {
            // first sight (or found again): one eased move onto the person instead of the slow spring
            // crawl (real footage: 2.4–4.4 s to settle with the spring alone)
            setFollow(t)
            move(to: t, duration: VPTZFollow.acquireSeconds(settings), now: now)
        } else if back || (ease == nil && abs(box.w - t.w) > 0.002) {
            setFollow(t)
            move(to: t, duration: 1.5, now: now)   // size back to the operator's box, gently
        } else {
            setFollow(t)
        }
        return true
    }

    /// The detector's "person lost, go wide". Same rule as `steerFound`.
    @discardableResult
    mutating func steerWide(token: Int, now: Double) -> Bool {
        guard token == followToken else { return false }
        let full = geo.full
        setFollow(full)
        move(to: full, duration: 1.5, now: now)
        return true
    }

    mutating func setGeometry(_ g: VPTZGeometry) {
        guard g != geo else { return }
        geo = g
        box = g.clamp(box)
        if let e = ease { ease = Ease(from: g.clamp(e.from), to: g.clamp(e.to), start: e.start, duration: e.duration) }
        if let f = follow { follow = g.clamp(f) }
    }

    /// Advance to `now` and return the box to draw.
    @discardableResult
    mutating func step(_ now: Double) -> VPTZBox {
        if lastT < 0 { lastT = now }
        let gap = now - lastT
        guard gap > 0 else { return box }
        let dt = min(0.1, gap)
        lastT = now
        if joyUntil > now {
            let w = box.w
            box.cx += joy.x * Self.joyPan * w * dt
            box.cy += joy.y * Self.joyPan * geo.height(w) * dt
            box.w = w * exp(-joy.z * Self.joyZoom * dt)
            box = geo.clamp(box)
            if follow != nil { follow = box }
            return box
        }
        if let e = ease {
            let t = (now - e.start) / max(0.01, e.duration)
            if t >= 1 { box = e.to; ease = nil } else { box = VPTZEase.lerp(e.from, e.to, VPTZEase.inOut(t)) }
            return box
        }
        guard let f = follow else { return box }
        if gap > Self.gapSnap { box = f; vx = 0; vy = 0; return box }
        // critically damped spring: starts and stops gently; a speed limit keeps long moves calm
        let k = followSettings.rate
        let ax = k * k * (f.cx - box.cx) - 2 * k * vx
        let ay = k * k * (f.cy - box.cy) - 2 * k * vy
        vx += ax * dt; vy += ay * dt
        let lim = followSettings.maxSpeed * box.w
        let sp = (vx * vx + vy * vy).squareRoot()
        if sp > lim, sp > 0 { vx *= lim / sp; vy *= lim / sp }
        box.cx += vx * dt; box.cy += vy * dt
        let c = geo.clamp(box)
        if c.cx != box.cx { vx = 0 }
        if c.cy != box.cy { vy = 0 }
        box = c
        return box
    }
}

/// People in one source with stable letters A–D (slot 0…3). Detections arrive a few times a second; a person
/// who is missed for a moment keeps the letter, and someone found again near where a lost person was takes
/// that person's letter back.
struct VPTZPeopleTracker {
    struct Person: Equatable {
        var slot: Int
        var box: CGRect
        var lastSeen: Double
        var visible: Bool
    }
    static let slots = 4
    /// Not seen for longer: shown as lost (the letter is kept for `forget`).
    static let hold = 1.0
    static let forget = 10.0

    private(set) var people: [Person] = []

    static func letter(_ slot: Int) -> String { ["A", "B", "C", "D"][max(0, min(3, slot))] }

    func person(_ slot: Int) -> Person? { people.first { $0.slot == slot } }

    private static func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let ia = Double(i.width * i.height)
        return ia / (Double(a.width * a.height) + Double(b.width * b.height) - ia)
    }
    /// Close enough to be the same person: centres within `k` × the smaller width, and a similar size
    /// (a shot change to a close-up or a wide is someone new; real show footage: a letter jumped at cuts).
    private static func near(_ a: CGRect, _ b: CGRect, _ k: Double) -> Double? {
        let ratio = Double(max(a.width, b.width) / max(1e-6, min(a.width, b.width)))
        guard ratio <= 1.8 else { return nil }
        let d = hypot(Double(a.midX - b.midX), Double(a.midY - b.midY))
        let lim = k * Double(min(a.width, b.width))
        return d <= lim ? d / max(1e-6, lim) : nil
    }

    mutating func update(_ detections: [CGRect], at t: Double) {
        people.removeAll { t - $0.lastSeen > Self.forget }
        // biggest first: with more than four people the four biggest get letters
        var dets = detections.filter { $0.width > 0 && $0.height > 0 }.sorted { $0.width * $0.height > $1.width * $1.height }
        var matched = Set<Int>()
        // 1) overlap with the people seen lately, best pairs first
        var pairs: [(Double, Int, Int)] = []
        for (pi, p) in people.enumerated() {
            for (di, d) in dets.enumerated() {
                let o = Self.iou(p.box, d)
                let score = o > 0.1 ? 1 + o : (Self.near(p.box, d, p.visible ? 0.8 : 1.5).map { 1 - $0 } ?? -1)
                if score > 0 { pairs.append((score, pi, di)) }
            }
        }
        pairs.sort { $0.0 > $1.0 }
        var usedDet = Set<Int>()
        for (_, pi, di) in pairs where !matched.contains(pi) && !usedDet.contains(di) {
            matched.insert(pi); usedDet.insert(di)
            people[pi].box = dets[di]; people[pi].lastSeen = t; people[pi].visible = true
        }
        dets = dets.enumerated().filter { !usedDet.contains($0.offset) }.map(\.element)
        for k in people.indices where !matched.contains(k) && t - people[k].lastSeen > Self.hold { people[k].visible = false }
        // 2) new people: a free letter, else the letter of the person lost the longest
        for d in dets {
            let taken = Set(people.map(\.slot))
            if let s = (0..<Self.slots).first(where: { !taken.contains($0) }) {
                people.append(Person(slot: s, box: d, lastSeen: t, visible: true))
            } else if let k = people.indices.filter({ !people[$0].visible }).min(by: { people[$0].lastSeen < people[$1].lastSeen }) {
                people[k] = Person(slot: people[k].slot, box: d, lastSeen: t, visible: true)
            }
        }
        people.sort { $0.slot < $1.slot }
    }
}

/// How a Virtual PTZ input moves between framings (per input).
enum VPTZCameraMode: String, Codable, CaseIterable {
    /// Separate camera: taking it cuts to its own framing (default).
    case cut
    /// One camera that moves: taken from another Virtual PTZ input of the same source, the box glides from that
    /// input's framing to its own.
    case glide
}

struct VPTZPreset: Codable, Equatable, Identifiable {
    var number: Int
    var name: String
    var box: VPTZBox
    var id: Int { number }
}

/// Saved with the input (InputConfig.vptz). Every field optional on load.
struct VirtualPTZConfig: Codable, Equatable {
    var box = VPTZBox()
    var presets: [VPTZPreset] = []
    var follow = VPTZFollowSettings()
    var following = false
    /// Followed person: 0…3 = A…D.
    var followSlot = 0
    /// Auto-follow's chosen box width. Saved only while following: `box` may be the whole picture then
    /// ("go wide when lost"). nil in older projects.
    var followWidth: Double?
    /// The width to go back to after loading (older projects: the saved box's); nil = not following.
    var startFollowWidth: Double? { following ? followWidth ?? box.w : nil }
    /// Moves and preset recalls: eased (default) or instant.
    var smooth = true
    var moveSeconds = 1.5
    var mode: VPTZCameraMode = .cut
    /// 3.0.2 (#150): PTZ Control surface — Speed (joystick and zoom, 0.05…1) and Smooth (ease in / out, 0…2 s).
    /// Here, not in VirtualPTZDrive.swift: the math compiles on its own (scripts/test-all.sh virtualptz).
    static let defaultDriveSpeed = 0.6, defaultDriveSmooth = 0.3
    var driveSpeed = VirtualPTZConfig.defaultDriveSpeed
    var driveSmooth = VirtualPTZConfig.defaultDriveSmooth

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? d }
        box = v(.box, VPTZBox())
        presets = v(.presets, [])
        follow = v(.follow, VPTZFollowSettings())
        following = v(.following, false)
        followSlot = max(0, min(3, v(.followSlot, 0)))
        let fw: Double = v(.followWidth, 0)
        followWidth = fw.isFinite && fw > 0 ? min(1, fw) : nil
        smooth = v(.smooth, true)
        let s: Double = v(.moveSeconds, 1.5)
        moveSeconds = s.isFinite ? min(10, max(0.2, s)) : 1.5
        mode = v(.mode, VPTZCameraMode.cut)
        let sp: Double = v(.driveSpeed, VirtualPTZConfig.defaultDriveSpeed)
        driveSpeed = sp.isFinite ? min(1, max(0.05, sp)) : VirtualPTZConfig.defaultDriveSpeed
        let sm: Double = v(.driveSmooth, VirtualPTZConfig.defaultDriveSmooth)
        driveSmooth = sm.isFinite ? min(2, max(0, sm)) : VirtualPTZConfig.defaultDriveSmooth
    }

    var moveDuration: Double { smooth ? moveSeconds : 0 }

    /// "Manual · 2.1×" / "Auto · face B" for the overview row and Companion.
    func modeText(zoom: Double) -> String {
        following ? "auto \(VPTZPeopleTracker.letter(followSlot))" : String(format: "manual %.1fx", zoom)
    }
}

extension VPTZFollow {
    /// Acquire move (first sight of the person, or found again): 1.4 s at "smooth" … 0.6 s at "fast".
    static func acquireSeconds(_ s: VPTZFollowSettings) -> Double { 1.4 - 0.8 * min(1, max(0, s.speed)) }
    /// Worth an acquire move: the box is off the target by more than the deadzone (or a different size).
    static func far(_ a: VPTZBox, _ b: VPTZBox, _ s: VPTZFollowSettings) -> Bool {
        abs(a.cx - b.cx) > s.deadzone * a.w || abs(a.cy - b.cy) > s.deadzone * a.w || abs(a.w - b.w) > 0.002
    }
}
