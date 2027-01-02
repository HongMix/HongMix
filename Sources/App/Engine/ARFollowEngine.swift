import Foundation
import Combine
import CoreGraphics
import CoreVideo
import QuartzCore
import Vision
import VideoToolbox
import os

/// One AR follow: the graphic (a title or any input with a transparent background, shown on an overlay
/// channel) sits next to an object in a camera's picture and moves with it.
struct ARFollowSettings: Equatable {
    var camera: UUID
    var anchor: ARAnchor = .above
    /// Space between the object and the graphic, as a fraction of the picture.
    var gap: CGFloat = 0.02
}

/// A small copy of a camera frame for Vision (≤ 640 px wide, BGRA): the scaler does it in hardware, any source
/// format (UYVY, v210, 420v, BGRA) in. The picture on air is never touched. Not thread-safe: one owner queue.
final class ARProxy {
    static let width = 640
    private var session: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var poolSize = (0, 0)

    deinit { if let s = session { VTPixelTransferSessionInvalidate(s) } }

    /// The proxy of `src`; `src` itself when it is already small BGRA, nil when it can't be made.
    func scaled(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(src), h = CVPixelBufferGetHeight(src)
        guard w > 0, h > 0 else { return nil }
        if w <= Self.width, CVPixelBufferGetPixelFormatType(src) == kCVPixelFormatType_32BGRA { return src }
        let ow = min(w, Self.width), oh = max(2, (h * ow / w) & ~1)
        if pool == nil || poolSize != (ow, oh) {
            pool = nil
            poolSize = (ow, oh)
            let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                          kCVPixelBufferWidthKey: ow, kCVPixelBufferHeightKey: oh,
                                          kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()]
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 3] as CFDictionary, attrs as CFDictionary, &pool)
        }
        if session == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session) }
        var out: CVPixelBuffer?
        guard let pool, let session, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out,
              VTPixelTransferSessionTransferImage(session, from: src, to: out) == noErr else { return nil }
        return out
    }
}

/// Finds things worth following in a picture: people (rider, player, presenter) and any other clear subject
/// (a horse, a car). Apple has no horse or car detector; the subject mask cuts out whatever stands out.
enum ARFinder {
    /// The finder's own queue (low priority, one search at a time): the window's suggestions, ARFollowAuto and a
    /// tracker looking for its lost object all queue here, never on the render or main thread.
    static let queue = DispatchQueue(label: "hongmix.ar.finder", qos: .utility, autoreleaseFrequency: .workItem)
    private static let proxy = ARProxy()   // only on `queue`

    /// Search a camera frame on `queue`; `done` runs on the main thread.
    static func search(_ pb: CVPixelBuffer, done: @escaping @MainActor ((people: [CGRect], other: [CGRect])) -> Void) {
        queue.async {
            let f = find(pb)
            DispatchQueue.main.async { done(f) }
        }
    }

    /// Boxes in picture coordinates (0…1, top-left): people first (a person rectangle, or for a small rider
    /// on a horse, whom the person detector misses, the outline of their body pose), then other subjects.
    /// Runs Vision synchronously on a small proxy of the frame: call on `queue` only.
    static func find(_ frame: CVPixelBuffer) -> (people: [CGRect], other: [CGRect]) {
        guard let pb = proxy.scaled(frame) else { return ([], []) }
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        let poses = VNDetectHumanBodyPoseRequest()
        let subjects = VNGenerateForegroundInstanceMaskRequest()
        let h = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up)
        try? h.perform([humans, poses, subjects])
        // 2.9.6 (247): only confident person detections (a face on a lineup card or a graphic is not a person to follow)
        var people = (humans.results ?? []).filter { $0.confidence >= minPersonConfidence }.map { topLeft($0.boundingBox) }
        for o in poses.results ?? [] where o.confidence >= minPersonConfidence {
            guard let b = poseBox(o), !people.contains(where: { $0.contains(CGPoint(x: b.midX, y: b.midY)) }) else { continue }
            people.append(b)
        }
        let other = (subjects.results?.first.map { instanceBoxes($0.instanceMask) } ?? [])
        // tiny specks are noise, not something to put a title on
        let big = { (r: CGRect) in r.width * r.height > 0.0004 }
        return (people.filter(big), other.filter(big))
    }

    /// Below this a person rectangle or body pose is not counted as a person (real people on a show: 0.55–0.65).
    static let minPersonConfidence: Float = 0.45

    /// What "follow the biggest" takes: the biggest person, else (`orOther`, the operator chose it) the biggest
    /// other subject. 2.9.6 (247): ARFollowAuto takes people only, so it never locks onto graphics.
    static func biggest(_ f: (people: [CGRect], other: [CGRect]), orOther: Bool = true) -> CGRect? {
        ARPick.biggest(f.people) ?? (orOther ? ARPick.biggest(f.other) : nil)
    }

    /// The box around a body pose's confident points, raised a little for the head (joints stop at the eyes).
    private static func poseBox(_ o: VNHumanBodyPoseObservation) -> CGRect? {
        guard let pts = try? o.recognizedPoints(.all) else { return nil }
        let f = pts.values.filter { $0.confidence > 0.3 }.map { CGPoint(x: $0.location.x, y: 1 - $0.location.y) }
        guard f.count >= 4, let x0 = f.map(\.x).min(), let x1 = f.map(\.x).max(),
              let y0 = f.map(\.y).min(), let y1 = f.map(\.y).max() else { return nil }
        let head = (y1 - y0) * 0.15
        return CGRect(x: x0, y: max(0, y0 - head), width: x1 - x0, height: y1 - y0 + head)
    }

    /// Vision's normalised rect (origin bottom-left) → picture coordinates (origin top-left).
    static func topLeft(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height) }
    static func vision(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height) }

    /// The bounding box of each instance in a label mask (one byte per pixel: 0 = background, n = instance n).
    /// Flat per-label arrays (no dictionaries): one pass over a proxy-sized mask.
    private static func instanceBoxes(_ mask: CVPixelBuffer) -> [CGRect] {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return [] }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask), row = CVPixelBufferGetBytesPerRow(mask)
        let p = base.assumingMemoryBound(to: UInt8.self)
        var x0 = [Int](repeating: Int.max, count: 256), y0 = x0
        var x1 = [Int](repeating: -1, count: 256), y1 = x1
        for y in 0..<h {
            let r = p + y * row
            for x in 0..<w {
                let v = Int(r[x])
                guard v > 0 else { continue }
                if x < x0[v] { x0[v] = x }
                if x > x1[v] { x1[v] = x }
                if y < y0[v] { y0[v] = y }
                if y > y1[v] { y1[v] = y }
            }
        }
        return (1..<256).compactMap { k in
            guard x1[k] >= 0 else { return nil }
            return CGRect(x: CGFloat(x0[k]) / CGFloat(w), y: CGFloat(y0[k]) / CGFloat(h),
                          width: CGFloat(x1[k] - x0[k] + 1) / CGFloat(w), height: CGFloat(y1[k] - y0[k] + 1) / CGFloat(h))
        }
    }
}

/// All AR follows. Main thread: start / stop / settings, the Program/Preview gate (and the published state the
/// window shows). Tracker queues: measurements. Render thread: `shift` — a counter read, then (only with follows)
/// a short unfair lock that copies one fixed slot; no allocation, no waiting on Vision.
final class ARFollowEngine: ObservableObject {
    static let shared = ARFollowEngine()
    static let maxFollows = 8

    /// `idle`: the camera is on neither Preview nor Program, so nothing runs.
    enum Status: Equatable { case following, lost, idle }
    /// Per graphic input (main thread).
    @Published private(set) var follows: [UUID: ARFollowSettings] = [:]
    @Published private(set) var status: [UUID: Status] = [:]
    /// 2.9.6: ARFollowAuto answers at once and searches in the background; the result per graphic input
    /// ("searching", "found", "nothing") is in /api/state › inputs[].arFollowAuto (main thread).
    var autoSearch: [UUID: String] = [:]

    private struct Slot {
        var graphic: UUID?
        var settings = ARFollowSettings(camera: UUID())
        var track = ARTrack()
        var content: CGRect?   // where the graphic's visible part is in the picture
        var generation = 0     // a new follow in this slot starts a new glide
    }
    /// On the heap: `&` on a stored os_unfair_lock has no stable address (the lock may not work).
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var slots = [Slot](repeating: Slot(), count: maxFollows)
    private var generations = 0
    /// Follows in use; written under the lock, read without it by the render thread (an aligned word: at worst
    /// one frame sees the old count, and the lock decides). 0 = no AR follow, `shift` returns at once.
    private var activeCount = 0

    /// Render thread only: the smoothed position per slot.
    private struct Glide { var generation = -1; var glide = ARGlide(); var at = 0.0 }
    private var glides = [Glide](repeating: Glide(), count: maxFollows)

    private var trackers: [UUID: ARObjectTracker] = [:]
    private var busWatch: AnyCancellable?
    private var program: UUID?, preview: UUID?, busKnown = false
    /// The camera that stays in the picture below a title: its tracker runs on (main thread).
    var below: UUID? { didSet { if below != oldValue, busKnown { busChanged(program: program, preview: preview) } } }

    /// Start following `box` (picture 0…1, top-left) in `camera` with `graphic`. False when all slots are taken.
    @discardableResult
    /// `target`: what it may re-acquire after a cut (nil: the tracker tells from the first search).
    func follow(graphic: InputSource, camera: InputSource, box: CGRect, settings: ARFollowSettings? = nil,
                target: ARTarget? = nil) -> Bool {
        let s = settings ?? follows[graphic.id] ?? ARFollowSettings(camera: camera.id)
        var cfg = s; cfg.camera = camera.id
        os_unfair_lock_lock(lock)
        let k = slots.firstIndex { $0.graphic == graphic.id } ?? slots.firstIndex { $0.graphic == nil }
        if let k {
            generations += 1
            slots[k] = Slot(graphic: graphic.id, settings: cfg, generation: generations)
            activeCount = slots.lazy.filter { $0.graphic != nil }.count
        }
        os_unfair_lock_unlock(lock)
        guard k != nil else { return false }
        watchBus()
        trackers[graphic.id]?.stop()
        let tr = ARObjectTracker(graphic: graphic, camera: camera, box: box, target: target, engine: self)
        trackers[graphic.id] = tr
        follows[graphic.id] = cfg
        let on = !busKnown || ARBus.tracks(camera: camera.id, program: program, preview: preview) || camera.id == below
        status[graphic.id] = on ? .following : .idle
        tr.setActive(on)
        return true
    }

    func stop(graphic: UUID) {
        trackers.removeValue(forKey: graphic)?.stop()
        os_unfair_lock_lock(lock)
        for k in slots.indices where slots[k].graphic == graphic { slots[k] = Slot() }
        activeCount = slots.lazy.filter { $0.graphic != nil }.count
        os_unfair_lock_unlock(lock)
        follows[graphic] = nil
        status[graphic] = nil
    }

    func stopAll() { for g in Array(follows.keys) { stop(graphic: g) } }

    /// Above / below / left / right and the gap, while following.
    func set(_ s: ARFollowSettings, for graphic: UUID) {
        guard let old = follows[graphic] else { return }
        var cfg = s; cfg.camera = old.camera
        follows[graphic] = cfg
        os_unfair_lock_lock(lock)
        for k in slots.indices where slots[k].graphic == graphic { slots[k].settings = cfg }
        os_unfair_lock_unlock(lock)
    }

    // MARK: Program / Preview gate (main thread)

    /// Trackers run only while their camera is on Preview (warm-up: locked before the cut) or Program.
    private func watchBus() {
        guard busWatch == nil, let e = SwitcherEngine.main else { return }
        busWatch = e.programIDSubject.combineLatest(e.previewIDSubject)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] p, v in self?.busChanged(program: p, preview: v) }
    }

    private func busChanged(program p: UUID?, preview v: UUID?) {
        program = p; preview = v; busKnown = true
        for (g, tr) in trackers {
            guard let cam = follows[g]?.camera else { continue }
            let on = ARBus.tracks(camera: cam, program: p, preview: v) || cam == below
            tr.setActive(on)
            if !on { status[g] = .idle } else if status[g] == .idle { status[g] = .following }
        }
    }

    // MARK: tracker queues

    fileprivate func measure(_ graphic: UUID, _ box: CGRect?, confidence: Float, at t: Double) -> (lost: Bool, last: CGRect?) {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        guard let k = slots.firstIndex(where: { $0.graphic == graphic }) else { return (false, nil) }
        slots[k].track.measure(box, confidence: confidence, at: t)
        return (slots[k].track.lost(at: t), slots[k].track.box(at: t) ?? box)
    }

    /// A new shot: forget the old object at once (the graphic cuts out; it fades in on the new one).
    fileprivate func restart(_ graphic: UUID) {
        os_unfair_lock_lock(lock)
        for k in slots.indices where slots[k].graphic == graphic {
            generations += 1
            slots[k].track = ARTrack(); slots[k].generation = generations   // new glide: no slide across the picture
        }
        os_unfair_lock_unlock(lock)
    }

    fileprivate func setContent(_ graphic: UUID, _ r: CGRect?) {
        os_unfair_lock_lock(lock)
        for k in slots.indices where slots[k].graphic == graphic { slots[k].content = r }
        os_unfair_lock_unlock(lock)
    }

    fileprivate func report(_ graphic: UUID, lost: Bool) {
        let s: Status = lost ? .lost : .following
        DispatchQueue.main.async {
            guard let old = self.status[graphic], old != .idle, old != s else { return }
            self.status[graphic] = s
        }
    }

    // MARK: render thread

    /// For an overlay showing `graphic`: how far to move it (picture fractions, +y down) and how much of it to
    /// show. Nil = not an AR follow (draw as usual). `program` / `preview` / `mix` are the render tick's own
    /// state, so the graphic leaves and arrives exactly with its camera (see `ARBus.weight`).
    func shift(graphic: UUID, program: UUID?, preview: UUID?, mix: Float?, at t: Double) -> (dx: CGFloat, dy: CGFloat, alpha: CGFloat)? {
        guard activeCount > 0 else { return nil }
        os_unfair_lock_lock(lock)
        guard let k = slots.firstIndex(where: { $0.graphic == graphic }) else { os_unfair_lock_unlock(lock); return nil }
        let s = slots[k]   // a plain value copy (no heap): the work below runs outside the lock
        os_unfair_lock_unlock(lock)
        if glides[k].generation != s.generation { glides[k] = Glide(generation: s.generation) }
        let w = ARBus.weight(camera: s.settings.camera, program: program, preview: preview, mix: mix)
        guard w > 0, let box = s.track.box(at: t) else {
            glides[k].glide.reset()   // next time on air it starts where it belongs, not gliding in from the old spot
            return (0, 0, 0)
        }
        // the graphic's visible part; unknown (not BGRA, nothing drawn yet) = its whole frame
        let content = s.content ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let v = ARPlace.shift(content: content, box: box, anchor: s.settings.anchor, gap: s.settings.gap)
        // several outputs draw the same frame: only the first call per tick moves it on
        let p = glides[k].glide.step(to: CGPoint(x: v.dx, y: v.dy), speed: s.track.speed, dt: t - glides[k].at)
        glides[k].at = max(t, glides[k].at)
        return (p.x, p.y, w * s.track.visibility(at: t))
    }
}

/// Follows one object in one camera with Vision's object tracker, 25× a second on its own queue on a ≤ 640 px
/// proxy — and only while the camera is on Preview or Program (`setActive`); otherwise its timer is gone and it
/// costs nothing. When it is lost, the finder (its own low-priority queue, ≤ 2× a second) looks for it again near
/// where it was. A slow tick is never queued up behind: the timer coalesces, and a frame already seen is skipped.
final class ARObjectTracker {
    private let q = DispatchQueue(label: "hongmix.ar.tracker", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var timer: DispatchSourceTimer?   // q only (as is everything below)
    private weak var camera: InputSource?
    private weak var graphic: InputSource?
    private weak var engine: ARFollowEngine?
    private let graphicID: UUID
    private let proxy = ARProxy()
    private var handler = VNSequenceRequestHandler()
    private var request: VNTrackObjectRequest?
    private var lastBox: CGRect
    private var wasLost = false
    private var active = false, stopped = false
    private var finding = false, findSoon = false
    private var nextFind = 0.0, nextContent = 0.0
    private var lastFrame: CVPixelBuffer?, lastGraphicFrame: CVPixelBuffer?
    /// 2.9.6 (247): re-acquire after a cut. `target` nil = not known yet (told from the first searches).
    private var target: ARTarget?, targetTries = 0
    private var scene = ARSceneWatch()   // cuts and dissolves in the proxy (2.9.6, 249)
    private var cutPending = false
    private var lostSince: Double?

    init(graphic: InputSource, camera: InputSource, box: CGRect, target: ARTarget?, engine: ARFollowEngine) {
        self.target = target
        self.graphic = graphic
        self.graphicID = graphic.id
        self.camera = camera
        self.engine = engine
        self.lastBox = box
        q.async { self.seed(box) }
    }

    deinit { timer?.cancel() }

    /// Main thread: on Preview / Program (true) or neither (false: the timer is cancelled, nothing runs).
    func setActive(_ on: Bool) {
        q.async { [weak self] in
            guard let self, !self.stopped, on != self.active else { return }
            self.active = on
            if on {
                // back after a pause: the object has moved; restart from the last box and look for it once
                self.seed(self.lastBox)
                self.findSoon = true
                self.nextContent = 0
                self.scene.reset(); self.cutPending = false
                let t = DispatchSource.makeTimerSource(queue: self.q)
                t.schedule(deadline: .now(), repeating: 0.04, leeway: .milliseconds(5))
                t.setEventHandler { [weak self] in self?.tick() }
                self.timer = t
                t.resume()
            } else {
                self.timer?.cancel(); self.timer = nil
                self.lastFrame = nil; self.lastGraphicFrame = nil   // don't hold camera buffers while idle
                self.scene.reset()
            }
        }
    }

    func stop() {
        q.async { [weak self] in
            guard let self else { return }
            self.stopped = true; self.active = false
            self.timer?.cancel(); self.timer = nil
            self.lastFrame = nil; self.lastGraphicFrame = nil
        }
    }

    private func seed(_ box: CGRect) {
        lostSince = nil
        let r = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: ARFinder.vision(box)))
        r.trackingLevel = .accurate
        request = r
        handler = VNSequenceRequestHandler()   // a fresh sequence: the old one remembers the old object
        lastBox = box
    }

    /// Where the graphic's visible part is, once a second and only when its picture changed (titles change).
    private func refreshContent(_ engine: ARFollowEngine, now: Double) {
        guard now >= nextContent, let g = graphic else { return }
        nextContent = now + 1
        let frame = g.composed ?? g.video.latest()
        guard frame !== lastGraphicFrame else { return }
        lastGraphicFrame = frame
        // its visible part, then where the input's own zoom and pan put it (a title shrunk to 70 %…)
        // shortcut: assumes the graphic has the picture's aspect and ignores its crop; fine for titles
        let a = g.airAdjust
        let c = AlphaTrim.crop(of: g).map { CGRect(x: CGFloat($0.0), y: CGFloat($0.1), width: CGFloat(1 - $0.0 - $0.2), height: CGFloat(1 - $0.1 - $0.3)) }
            ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        engine.setContent(graphicID, ARPlace.shown(c, zoomX: CGFloat(a.zoom * a.zoomX), zoomY: CGFloat(a.zoom * a.zoomY),
                                                   panX: CGFloat(a.panX), panY: CGFloat(a.panY)))
    }

    private func tick() {
        guard active, let engine, let camera else { return }
        let now = CACurrentMediaTime()
        refreshContent(engine, now: now)
        let age = camera.video.age
        guard age < 0.5, let frame = camera.video.latest() else {
            _ = engine.measure(graphicID, nil, confidence: 0, at: now)
            return
        }
        guard frame !== lastFrame else { return }   // no new picture since the last tick: nothing to track
        lastFrame = frame
        guard let pb = proxy.scaled(frame) else { return }
        noteScene(pb, now: now)
        let shot = now - age   // when this picture arrived: the track predicts from there to the frame on air
        var box: CGRect?, confidence: Float = 0
        if let r = request, (try? handler.perform([r], on: pb, orientation: .up)) != nil,
           let o = r.results?.first as? VNDetectedObjectObservation {
            box = ARFinder.topLeft(o.boundingBox)
            confidence = o.confidence
            r.inputObservation = o
        }
        let m = engine.measure(graphicID, box, confidence: confidence, at: shot)
        let lost = m.lost || request == nil
        if let b = m.last, !lost { lastBox = b }
        if lost != wasLost { wasLost = lost; engine.report(graphicID, lost: lost) }
        if lost { if lostSince == nil { lostSince = now } } else { lostSince = nil }
        // lost, a new shot (at once), or just back on Preview / Program: look for it again; never mid-dissolve
        if !scene.inTransition, (lost || findSoon || cutPending), !finding, cutPending || now >= nextFind {
            find(in: pb, now: now, lost: lost)
        }
    }

    /// 2.9.6 (247/249): a cut, or the end of a dissolve, makes the next search pick afresh (see ARSceneWatch).
    private func noteScene(_ pb: CVPixelBuffer, now: Double) {
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let sig = ARScene.signature(base, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb),
                                    rowBytes: CVPixelBufferGetBytesPerRow(pb))
        switch scene.step(sig, at: now) {
        case .cut, .settled: cutPending = true
        case .transition, .none: break
        }
    }

    private func find(in pb: CVPixelBuffer, now: Double, lost: Bool) {
        let cut = cutPending
        finding = true; findSoon = false; cutPending = false
        nextFind = now + (lost ? 0.3 : 0.5)
        let near = lastBox, tracking = !lost && request != nil, lostFor = lostSince.map { now - $0 }
        ARFinder.queue.async { [weak self] in
            let f = ARFinder.find(pb)
            self?.q.async {
                guard let self else { return }
                self.finding = false
                guard self.active, !self.stopped else { return }
                if self.target == nil {   // a box from a click or the API: a person if a person is there
                    if ARPick.again(near, in: f.people) != nil { self.target = .person } else {
                        self.targetTries += 1
                        if self.targetTries >= 3 { self.target = .any }
                    }
                }
                let person = self.target == .person
                switch ARReacquire.decide(near: near, candidates: person ? f.people : f.people + f.other, cut: cut,
                                          tracking: tracking, lostFor: lostFor, canFresh: person) {
                case .keep, .wait: break
                case .seed(let b): self.seed(b)
                case .fresh(let b): self.engine?.restart(self.graphicID); self.seed(b)
                case .hide:   // a new shot without a person (graphics only): nothing to follow until one shows
                    self.engine?.restart(self.graphicID)
                    self.request = nil
                }
            }
        }
    }
}
