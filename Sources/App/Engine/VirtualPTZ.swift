import Foundation
import Combine
import CoreGraphics
import CoreVideo
import QuartzCore
import Vision
import os

// 3.0.0 Virtual PTZ: an input that shows a moving region of another input's picture. It is a virtual input
// (VirtualInput.swift: the original's frames, no second decode) whose placement — zoom and pan in the mixer
// shader — comes from a box that moves by time. The math is in VirtualPTZMath.swift.
//
// Threads: the render / display threads read the box (VirtualPTZLive: one short unfair lock, a value copy, no
// heap). People are found by Vision on a small proxy (ARProxy) a few times a second on each source's own
// utility queue. Everything else (settings, UI, API) runs on the main thread.

/// The moving box of one Virtual PTZ input.
final class VirtualPTZLive {
    /// On the heap: `&` on a stored os_unfair_lock has no stable address.
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var m = VPTZMotion()

    init(_ c: VirtualPTZConfig) {
        m.followSettings = c.follow
        m.jump(c.box)
    }
    deinit { lock.deinitialize(count: 1); lock.deallocate() }

    /// Render / display thread: step to `now` and return the box with its geometry.
    func step(_ now: Double) -> (VPTZBox, VPTZGeometry) {
        os_unfair_lock_lock(lock)
        let b = m.step(now), g = m.geo
        os_unfair_lock_unlock(lock)
        return (b, g)
    }

    /// The placement on top of the input's own look: the box fills the output (mirror and crop would sample
    /// outside it, so they are off for a Virtual PTZ input).
    func apply(_ a: inout VideoAdjust) {
        let (b, g) = step(CACurrentMediaTime())
        let p = VPTZPlacement(b, g)
        a.zoom = p.zoom; a.zoomX = 1; a.zoomY = 1; a.fitMode = 0
        a.panX = p.panX; a.panY = p.panY
        a.cropL = 0; a.cropT = 0; a.cropR = 0; a.cropB = 0
        a.mirror = false
    }

    /// A copy of the whole state without moving it (UI, save, API).
    var peek: VPTZMotion {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        return m
    }

    func with<T>(_ body: (inout VPTZMotion) -> T) -> T {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        return body(&m)
    }
}

/// Main thread: Virtual PTZ inputs, their people detectors, the window's selection, the API.
final class VirtualPTZEngine: ObservableObject {
    static let shared = VirtualPTZEngine()

    /// The input the window / joystick / API without Input works on.
    @Published var selected: UUID?
    /// People per source (letters A–D), refreshed a few times a second while someone needs them.
    @Published private(set) var people: [UUID: [VPTZPeopleTracker.Person]] = [:]
    /// The window's create sheet (also opened from a tile's menu and the Add Input list): the source to start with.
    @Published var createFor: UUID?
    @Published var showCreate = false
    /// One-time warning: this input's box was moved while it was on air.
    @Published private(set) var onAirWarning: UUID?
    /// Sources the window is showing (people are looked for while it is open).
    var watching: Set<UUID> = [] { didSet { if watching != oldValue { refreshDetectors() } } }

    private var detectors: [UUID: VPTZDetector] = [:]
    private var warned: Set<UUID> = []
    private var busWatch: AnyCancellable?
    private var lastProgram: UUID?
    private var ticks = 0

    static func isVPTZ(_ i: InputSource?) -> Bool { (i as? VirtualInput)?.ptz != nil }

    /// Tile menu: the Virtual PTZ window with its create sheet, `source` picked.
    static func openCreate(for source: InputSource) {
        let root = (source as? VirtualInput)?.source ?? source
        shared.createFor = root.id
        shared.showCreate = true
        ContentView.apiOpenWindow?("virtualptz")
    }
    /// Double-click on a Virtual PTZ tile: its editor.
    static func openEditor(_ v: InputSource) {
        shared.selected = v.id
        ContentView.apiOpenWindow?("virtualptz")
    }

    func inputs(_ e: SwitcherEngine) -> [VirtualInput] {
        e.inputs.compactMap { $0 as? VirtualInput }.filter { $0.ptz != nil }
    }
    func input(_ id: UUID?, _ e: SwitcherEngine) -> VirtualInput? {
        guard let id else { return nil }
        return e.inputs.first { $0.id == id } as? VirtualInput
    }
    /// Virtual PTZ inputs that show `source`'s picture (closing the source warns).
    static func users(of source: InputSource, in e: SwitcherEngine) -> Int {
        e.inputs.filter { ($0 as? VirtualInput)?.ptz != nil && ($0 as? VirtualInput)?.originalID == source.id }.count
    }

    // MARK: tick (SwitcherEngine.mediaTick, 20× a second, main thread)

    func tick(_ e: SwitcherEngine) {
        ticks += 1
        // shapes: once a second is plenty (a source changing resolution is rare); the first tick at once
        guard ticks % 20 == 1 else { return }
        let vs = inputs(e)
        if vs.isEmpty {
            if !detectors.isEmpty { refreshDetectors() }
            return
        }
        watchBus(e)
        let out = Double(e.format.width) / Double(max(1, e.format.height))
        for v in vs {
            guard let live = v.ptz else { continue }
            var g = live.peek.geo
            if let f = v.source?.video.latest() {
                let w = CVPixelBufferGetWidth(f), h = CVPixelBufferGetHeight(f)
                if w > 0, h > 0 { g.src = Double(w) / Double(h); g.srcPixels = Double(w) }
            }
            g.out = out; g.outPixels = Double(e.format.width)
            live.with { $0.setGeometry(g) }
        }
        refreshDetectors()
    }

    // MARK: detectors

    /// One detector per source that has a following Virtual PTZ input or is shown in the window.
    func refreshDetectors() {
        guard let e = SwitcherEngine.main else { return }
        let vs = inputs(e)
        var need: [UUID: [VPTZDetector.Follower]] = [:]
        for v in vs {
            guard let src = v.originalID, let c = v.vptz, let live = v.ptz else { continue }
            if c.following {
                need[src, default: []].append(VPTZDetector.Follower(live: live, settings: c.follow, slot: c.followSlot,
                                                                     width: v.followWidth ?? live.peek.box.w))
            } else if need[src] == nil {
                need[src] = []
            }
        }
        for (src, list) in need where list.isEmpty && !watching.contains(src) { need[src] = nil }
        for s in watching where need[s] == nil && e.inputs.contains(where: { $0.id == s }) { need[s] = [] }
        for (id, d) in detectors where need[id] == nil {
            d.stop()
            detectors[id] = nil
            people[id] = nil
        }
        for (id, followers) in need {
            guard let src = e.inputs.first(where: { $0.id == id && !($0 is VirtualInput) }) else { continue }
            let d = detectors[id] ?? {
                let d = VPTZDetector(source: src) { [weak self] p in
                    guard let self, self.detectors[id] != nil, self.people[id] != p else { return }
                    self.people[id] = p
                }
                detectors[id] = d
                return d
            }()
            d.set(followers: followers, rate: followers.isEmpty ? 3 : 5)
        }
    }

    /// Settings changed (follow, letter, speed…): the detector picks them up.
    func settingsChanged(_ v: VirtualInput) {
        guard let live = v.ptz, let c = v.vptz else { return }
        live.with { $0.followSettings = c.follow }
        if !c.following { live.with { $0.setFollow(nil) } }
        refreshDetectors()
    }

    // MARK: Program changes (one camera that moves)

    private func watchBus(_ e: SwitcherEngine) {
        guard busWatch == nil else { return }
        lastProgram = e.programID
        // synchronous (no receive(on:)): the glide is set before the next render tick shows the new input
        busWatch = e.programIDSubject.sink { [weak self] p in self?.programChanged(to: p) }
    }

    private func programChanged(to p: UUID?) {
        let old = lastProgram
        lastProgram = p
        guard let e = SwitcherEngine.main, let new = input(p, e), let nc = new.vptz, nc.mode == .glide,
              let from = input(old, e), from.ptz != nil, from.originalID == new.originalID,
              let a = from.ptz?.peek, let live = new.ptz else { return }
        let start = a.box, now = CACurrentMediaTime()
        let seconds = nc.smooth ? nc.moveSeconds : 1.5
        live.with { m in
            let to = m.follow ?? m.resting
            m.jump(start)
            m.move(to: to, duration: seconds, now: now)
        }
    }

    // MARK: operations (main thread; UI and API)

    /// The box was moved by the operator: say once that it is on air.
    private func noteMove(_ v: VirtualInput, _ e: SwitcherEngine) {
        guard e.tally(of: v) == 1, !warned.contains(v.id) else { return }
        warned.insert(v.id)
        onAirWarning = v.id
        e.lastMessage = Lf("⚠︎ 방송 중인 가상 PTZ '%@'의 화면이 움직입니다", v.name)
    }

    /// Manual control takes over from auto-follow.
    private func manual(_ v: VirtualInput) {
        if v.vptz?.following == true { v.vptz?.following = false }
    }

    func setBox(_ v: VirtualInput, _ b: VPTZBox, animated: Bool = false, e: SwitcherEngine, keepFollow: Bool = false) {
        guard let live = v.ptz else { return }
        if !keepFollow { manual(v) }
        noteMove(v, e)
        let d = animated ? (v.vptz?.moveDuration ?? 0) : 0, now = CACurrentMediaTime()
        live.with { $0.move(to: b, duration: d, now: now) }
        if keepFollow { v.followWidth = live.peek.geo.clamp(b).w; refreshDetectors() }
    }

    /// Steps: pan / tilt in box widths / heights, zoom > 0 = closer (0.1 = 10 %).
    func step(_ v: VirtualInput, pan: Double = 0, tilt: Double = 0, zoom: Double = 0, e: SwitcherEngine) {
        guard let live = v.ptz else { return }
        let m = live.peek
        var b = m.resting
        b.cx += pan * b.w
        b.cy += tilt * m.geo.height(b.w)
        if zoom != 0 { b.w /= max(0.1, 1 + zoom) }
        let d = (v.vptz?.smooth ?? true) ? 0.3 : 0
        manual(v)
        noteMove(v, e)
        let now = CACurrentMediaTime()
        live.with { $0.move(to: b, duration: d, now: now) }
    }

    /// Joystick: rates −1…1, they stop by themselves 0.5 s after the last call.
    func joystick(_ v: VirtualInput, x: Double, y: Double, z: Double, e: SwitcherEngine) {
        guard let live = v.ptz else { return }
        if x != 0 || y != 0 || z != 0 { manual(v); noteMove(v, e) }
        let now = CACurrentMediaTime()
        live.with { $0.joystick(x: x, y: y, z: z, now: now) }
    }

    func recall(_ v: VirtualInput, preset n: Int, e: SwitcherEngine) -> Bool {
        guard let p = v.vptz?.presets.first(where: { $0.number == n }) else { return false }
        manual(v)
        noteMove(v, e)
        // a separate camera that is not on air jumps (nobody sees it); on air or "one camera" mode it glides
        let onAir = e.tally(of: v) == 1
        let d = (onAir || v.vptz?.mode == .glide) ? (v.vptz?.moveDuration ?? 0) : 0
        let now = CACurrentMediaTime()
        v.ptz?.with { $0.move(to: p.box, duration: d, now: now) }
        v.lastPreset = n
        return true
    }

    func save(_ v: VirtualInput, preset n: Int, name: String? = nil) {
        guard var c = v.vptz, let live = v.ptz else { return }
        let b = live.peek.resting
        if let k = c.presets.firstIndex(where: { $0.number == n }) {
            c.presets[k].box = b
            if let name, !name.isEmpty { c.presets[k].name = name }
        } else {
            c.presets.append(VPTZPreset(number: n, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? "\(n)", box: b))
            c.presets.sort { $0.number < $1.number }
        }
        v.vptz = c
        v.lastPreset = n
    }

    func deletePreset(_ v: VirtualInput, _ n: Int) { v.vptz?.presets.removeAll { $0.number == n } }

    /// Follow person `slot` (0…3 = A…D) with the box's current size; nil slot = keep the letter.
    func follow(_ v: VirtualInput, on: Bool, slot: Int? = nil) {
        guard var c = v.vptz, let live = v.ptz else { return }
        if let slot { c.followSlot = max(0, min(3, slot)) }
        if on && !c.following { v.followWidth = live.peek.resting.w }
        c.following = on
        if on { live.with { $0.setFollow($0.resting) } }
        v.vptz = c
    }

    // MARK: create

    enum Start: String, CaseIterable { case center, full, people }

    /// New Virtual PTZ inputs of `source` (a virtual input: its original), one per name. `people` boxes are
    /// worked out from the people found in the source (or centred when nobody is found).
    @discardableResult
    func create(source: InputSource, names: [String], start: Start, people found: [CGRect] = [], e: SwitcherEngine) -> [UUID] {
        let root = (source as? VirtualInput)?.source ?? source
        guard !(root is VirtualInput), !root.kind.isAudioOnly else { return [] }
        var g = VPTZGeometry()
        if let f = root.video.latest() {
            let w = CVPixelBufferGetWidth(f), h = CVPixelBufferGetHeight(f)
            if w > 0, h > 0 { g.src = Double(w) / Double(h); g.srcPixels = Double(w) }
        }
        g.out = Double(e.format.width) / Double(max(1, e.format.height)); g.outPixels = Double(e.format.width)
        let list = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let ppl = found.sorted { $0.minX < $1.minX }
        var made: [UUID] = []
        for (k, name) in (list.isEmpty ? [Lf("%@ PTZ", root.name)] : list).enumerated() {
            var c = root.currentConfig()
            c.id = UUID()
            c.name = name
            c.virtualOf = root.id.uuidString
            c.muted = true                  // sound stays with the original
            c.audioFX.au = []
            c.triggers = []
            c.backupInputID = nil
            c.multiCorder = false           // ISO off at creation; when turned on it records the cropped picture
            c.layers = []
            c.neverOnAir = false
            // its own placement comes from the box; the original's colour stays
            c.adjust.zoom = 1; c.adjust.zoomX = 1; c.adjust.zoomY = 1; c.adjust.fitMode = 0
            c.adjust.panX = 0; c.adjust.panY = 0; c.adjust.mirror = false
            c.adjust.cropL = 0; c.adjust.cropT = 0; c.adjust.cropR = 0; c.adjust.cropB = 0
            var v = VirtualPTZConfig()
            switch start {
            case .full: v.box = g.full
            case .center: v.box = g.clamp(VPTZBox(cx: 0.5, cy: 0.5, w: 0.5))
            case .people:
                if k < ppl.count {
                    v.box = Self.frame(ppl[k], g)
                } else if let all = ppl.first.map({ ppl.dropFirst().reduce($0) { $0.union($1) } }) {
                    v.box = g.box(around: all.insetBy(dx: -all.width * 0.15, dy: -all.height * 0.1))   // two-shot
                } else {
                    v.box = g.clamp(VPTZBox(cx: 0.5, cy: 0.5, w: 0.5))
                }
            }
            c.vptz = v
            e.addInput(c)
            made.append(c.id)
        }
        if let f = made.first { selected = f }
        return made
    }

    /// A single: head and shoulders to the waist, head near the top.
    static func frame(_ p: CGRect, _ g: VPTZGeometry) -> VPTZBox {
        let h = min(1, Double(p.height) * 0.75)
        let w = max(Double(p.width) * 2.2, h * g.out / max(0.01, g.src))
        let hb = g.height(w)
        return g.clamp(VPTZBox(cx: Double(p.midX), cy: Double(p.minY) - 0.08 * hb + hb / 2, w: w))
    }

    /// Find people in `source` once (create sheet / API), off the main thread; `done` on main.
    func findPeople(in source: InputSource, done: @escaping ([CGRect]) -> Void) {
        guard let f = source.video.latest() else { done([]); return }
        VPTZDetector.oneShot.async {
            let r = VPTZDetector.find(f, proxy: VPTZDetector.oneShotProxy)
            DispatchQueue.main.async { done(r) }
        }
    }

    // MARK: API (APIFunctions routes every "virtualptz…" function here)

    func api(_ fn: String, value: String, input: InputSource?, engine e: SwitcherEngine) -> String? {
        if fn == "virtualptzcreate" {
            guard let src = input else { return "Input (the source) required" }
            var names: [String] = [], start = Start.center
            for part in value.split(separator: ",", omittingEmptySubsequences: true).map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if part.lowercased().hasPrefix("start=") {
                    guard let s = Start(rawValue: String(part.dropFirst(6)).lowercased()) else { return "start=center|full|people" }
                    start = s
                } else { names.append(part) }
            }
            let root = (src as? VirtualInput)?.source ?? src
            guard !(root is VirtualInput), !root.kind.isAudioOnly else { return "This input can't have a Virtual PTZ" }
            if start == .people {
                findPeople(in: root) { [weak self] p in self?.create(source: root, names: names, start: .people, people: p, e: e) }
                return nil
            }
            return create(source: root, names: names, start: start, e: e).isEmpty ? "This input can't have a Virtual PTZ" : nil
        }
        let target = input ?? self.input(selected, e)
        guard let v = target as? VirtualInput, v.ptz != nil else {
            return target == nil ? "Input not found (no Virtual PTZ selected)" : "Input is not a Virtual PTZ"
        }
        func num(_ d: Double) -> Double? {
            if value.isEmpty { return d }
            guard let x = Double(value.replacingOccurrences(of: ",", with: ".")), x.isFinite else { return nil }
            return x
        }
        switch fn {
        case "virtualptzselect":
            selected = v.id
        case "virtualptzpan":
            guard let s = num(0.1) else { return "Value=step (−1…1, box widths)" }
            step(v, pan: max(-1, min(1, s)), e: e)
        case "virtualptztilt":
            guard let s = num(0.1) else { return "Value=step (−1…1, box heights; + = down)" }
            step(v, tilt: max(-1, min(1, s)), e: e)
        case "virtualptzzoom":
            guard let s = num(0.1) else { return "Value=step (+0.1 = 10 % closer, −0.1 = wider)" }
            step(v, zoom: max(-0.9, min(4, s)), e: e)
        case "virtualptzsetbox":
            let p = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let n = p.prefix(3).compactMap { Double($0) }.filter(\.isFinite)
            guard n.count == 3, n[2] > 0 else { return "Value=x,y,w (top-left and width, 0…1 of the source)[,smooth]" }
            let g = v.ptz!.peek.geo
            let h = g.height(n[2])
            setBox(v, VPTZBox(cx: n[0] + n[2] / 2, cy: n[1] + h / 2, w: n[2]), animated: p.dropFirst(3).first?.lowercased() == "smooth", e: e)
        case "virtualptzrecallpreset":
            guard let n = Int(value) else { return "Value=preset number" }
            if !recall(v, preset: n, e: e) { return "No preset \(n)" }
        case "virtualptzsavepreset":
            let p = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let n = p.first.flatMap({ Int($0) }), (1...99).contains(n) else { return "Value=preset number (1–99)[,name]" }
            save(v, preset: n, name: p.count > 1 ? p[1] : nil)
        case "virtualptzfollowon", "virtualptzfollowoff", "virtualptzfollowonoff":
            let cur = v.vptz?.following ?? false
            follow(v, on: fn.hasSuffix("onoff") ? !cur : fn.hasSuffix("on"))
        case "virtualptzfollowface":
            guard let k = ["a", "b", "c", "d"].firstIndex(of: value.lowercased()) else { return "Value=A|B|C|D" }
            follow(v, on: true, slot: k)
        case "virtualptzspeed":
            guard let s = Double(value), s.isFinite else { return "Value=0…1 (0 = smooth, 1 = fast)" }
            v.vptz?.follow.speed = max(0, min(1, s))
        case "virtualptzjoystickspeed":       // 3.0.2 (#150): PTZ Control Speed knob (joystick, zoom fader, keys)
            guard let s = Double(value), s.isFinite else { return "Value=0.05…1 (default 0.6)" }
            v.vptz?.driveSpeed = max(0.05, min(1, s))
        case "virtualptzsmooth":              // 3.0.2 (#150): PTZ Control Smooth knob (ease in / out, seconds)
            guard let s = Double(value), s.isFinite else { return "Value=0…2 seconds (default 0.3)" }
            v.vptz?.driveSmooth = max(0, min(2, s))
        case "virtualptzmode":
            guard let m = VPTZCameraMode.allCases.first(where: { $0.rawValue == value.lowercased() }) else { return "Value=Cut|Glide" }
            v.vptz?.mode = m
        default:
            return "Unknown function"
        }
        return nil
    }

    /// /companion.json › virtualPTZ: one entry per Virtual PTZ input.
    func companionState(_ e: SwitcherEngine) -> [[String: Any]] {
        inputs(e).map { v in
            let c = v.vptz ?? VirtualPTZConfig()
            let m = v.ptz?.peek ?? VPTZMotion()
            let zoom = (m.geo.zoom(m.box) * 10).rounded() / 10
            let face = c.following ? VPTZPeopleTracker.letter(c.followSlot) : ""
            let seen = c.following && (people[v.originalID ?? UUID()]?.first { $0.slot == c.followSlot }?.visible ?? false)
            return ["input": e.number(of: v), "name": v.name, "source": e.number(ofID: v.originalID),
                    "zoom": zoom.isFinite ? zoom : 1, "mode": c.following ? "auto" : "manual", "face": face,
                    "following": c.following, "personSeen": seen, "onAir": e.tally(of: v) == 1,
                    "selected": selected == v.id, "preset": v.lastPreset ?? 0, "cameraMode": c.mode.rawValue]
        }
    }
}

/// Finds people in one source a few times a second on its own queue and moves the following boxes.
final class VPTZDetector {
    struct Follower {
        let live: VirtualPTZLive
        var settings: VPTZFollowSettings
        var slot: Int
        /// The box size the operator chose (back to it after "go wide when person lost").
        var width: Double
    }

    /// One-shot searches (create sheet, API): one at a time, low priority.
    static let oneShot = DispatchQueue(label: "hongmix.vptz.find", qos: .utility, autoreleaseFrequency: .workItem)
    static let oneShotProxy = ARProxy()   // only on `oneShot`

    private let q = DispatchQueue(label: "hongmix.vptz.detect", qos: .utility, autoreleaseFrequency: .workItem)
    private weak var source: InputSource?
    private let publish: ([VPTZPeopleTracker.Person]) -> Void
    // q only:
    private var timer: DispatchSourceTimer?
    private var rate = 0.0
    private let proxy = ARProxy()
    private var tracker = VPTZPeopleTracker()
    private var lastFrame: CVPixelBuffer?
    private var followers: [Follower] = []
    private var lostSince: [ObjectIdentifier: Double] = [:]
    private var wide: Set<ObjectIdentifier> = []
    private var locked: Set<ObjectIdentifier> = []   // followers that have their person (first sight eases in)
    private var stopped = false

    init(source: InputSource, publish: @escaping ([VPTZPeopleTracker.Person]) -> Void) {
        self.source = source
        self.publish = publish
    }

    deinit { timer?.cancel() }

    /// Main thread.
    func set(followers f: [Follower], rate r: Double) {
        q.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.followers = f
            let ids = Set(f.map { ObjectIdentifier($0.live) })
            self.lostSince = self.lostSince.filter { ids.contains($0.key) }
            self.wide = self.wide.intersection(ids)
            self.locked = self.locked.intersection(ids)
            guard r != self.rate else { return }
            self.rate = r
            self.timer?.cancel()
            let t = DispatchSource.makeTimerSource(queue: self.q)
            t.schedule(deadline: .now(), repeating: 1 / r, leeway: .milliseconds(20))
            t.setEventHandler { [weak self] in self?.tick() }
            self.timer = t
            t.resume()
        }
    }

    func stop() {
        q.async { [weak self] in
            guard let self else { return }
            self.stopped = true
            self.timer?.cancel(); self.timer = nil
            self.lastFrame = nil; self.followers = []
        }
    }

    /// People boxes (picture 0…1, top-left), confident ones only. Call on the proxy's queue.
    static func find(_ frame: CVPixelBuffer, proxy: ARProxy) -> [CGRect] {
        guard let pb = proxy.scaled(frame) else { return [] }
        let r = VNDetectHumanRectanglesRequest()
        // head + torso: on shows people sit behind desks or are framed from the waist up; the full-body
        // detector missed them in about half the frames of real show footage (upper body: 0 misses)
        r.upperBodyOnly = true
        try? VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up).perform([r])
        return (r.results ?? []).filter { $0.confidence >= ARFinder.minPersonConfidence }
            .map { ARFinder.topLeft($0.boundingBox) }
            .filter { $0.width * $0.height > 0.0004 }
    }

    private func tick() {
        guard !stopped, let src = source else { return }
        let now = CACurrentMediaTime()
        guard src.video.age < 0.5, let frame = src.video.latest() else { return }
        guard frame !== lastFrame else { return }   // nothing new since the last look
        lastFrame = frame
        tracker.update(Self.find(frame, proxy: proxy), at: now)
        let ppl = tracker.people
        for f in followers { steer(f, ppl, now) }
        if let t = trace { writeTrace(t, ppl, now) }
        DispatchQueue.main.async { [publish] in publish(ppl) }
    }

    /// Test hook (off unless the defaults key `vptzTracePath` names a file): one JSON line per detection —
    /// people (letter, seen, box) and every follower's box and target — for follow tests on recorded footage.
    private lazy var trace: FileHandle? = {
        guard let p = UserDefaults.standard.string(forKey: "vptzTracePath"), !p.isEmpty,
              FileManager.default.createFile(atPath: p, contents: nil) else { return nil }
        return FileHandle(forWritingAtPath: p)
    }()

    private func writeTrace(_ h: FileHandle, _ ppl: [VPTZPeopleTracker.Person], _ now: Double) {
        func r(_ v: Double) -> String { String(format: "%.4f", v) }
        let people = ppl.map { "[\($0.slot),\($0.visible ? 1 : 0),\(r($0.box.minX)),\(r($0.box.minY)),\(r($0.box.width)),\(r($0.box.height))]" }
        let fs = followers.map { f -> String in
            let m = f.live.peek
            let t = m.follow ?? m.box
            return "[\(f.slot),\(r(m.box.cx)),\(r(m.box.cy)),\(r(m.box.w)),\(r(t.cx)),\(r(t.cy))]"
        }
        let line = "{\"t\":\(r(now)),\"p\":[\(people.joined(separator: ","))],\"f\":[\(fs.joined(separator: ","))]}\n"
        h.write(Data(line.utf8))
    }

    private func steer(_ f: Follower, _ ppl: [VPTZPeopleTracker.Person], _ now: Double) {
        let key = ObjectIdentifier(f.live)
        if let p = ppl.first(where: { $0.slot == f.slot && $0.visible }) {
            lostSince[key] = nil
            let back = wide.remove(key) != nil
            let acquire = locked.insert(key).inserted
            f.live.with { m in
                let base = m.follow ?? m.box
                let t = VPTZFollow.target(person: p.box, current: VPTZBox(cx: base.cx, cy: base.cy, w: f.width),
                                          geo: m.geo, settings: f.settings)
                m.followSettings = f.settings
                if acquire, m.ease == nil, VPTZFollow.far(m.box, t, f.settings) {
                    // first sight (or found again): one eased move onto the person instead of the slow spring
                    // crawl (real footage: 2.4–4.4 s to settle with the spring alone)
                    m.setFollow(t)
                    m.move(to: t, duration: VPTZFollow.acquireSeconds(f.settings), now: now)
                } else if back || (m.ease == nil && abs(m.box.w - t.w) > 0.002) {
                    m.setFollow(t)
                    m.move(to: t, duration: 1.5, now: now)   // size back to the operator's box, gently
                } else {
                    m.setFollow(t)
                }
            }
            return
        }
        // lost: hold where it was; optional: after 2 s glide to the whole picture
        locked.remove(key)
        let since = lostSince[key] ?? now
        lostSince[key] = since
        if f.settings.wideWhenLost, now - since > 2, !wide.contains(key) {
            wide.insert(key)
            f.live.with { m in
                let full = m.geo.full
                m.setFollow(full)
                m.move(to: full, duration: 1.5, now: now)
            }
        }
    }
}
