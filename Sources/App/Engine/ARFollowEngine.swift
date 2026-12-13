import Foundation
import CoreGraphics
import CoreVideo
import QuartzCore
import Vision
import os

/// One AR follow: the graphic (a title or any input with a transparent background, shown on an overlay
/// channel) sits next to an object in a camera's picture and moves with it.
struct ARFollowSettings: Equatable {
    var camera: UUID
    var anchor: ARAnchor = .above
    /// Space between the object and the graphic, as a fraction of the picture.
    var gap: CGFloat = 0.02
}

/// Finds things worth following in a picture: people (rider, player, presenter) and any other clear subject
/// (a horse, a car). Apple has no horse or car detector; the subject mask cuts out whatever stands out.
enum ARFinder {
    /// Boxes in picture coordinates (0…1, top-left): people first (a person rectangle, or for a small rider
    /// on a horse, whom the person detector misses, the outline of their body pose), then other subjects.
    /// Runs Vision synchronously: call off the main thread.
    static func find(_ pb: CVPixelBuffer) -> (people: [CGRect], other: [CGRect]) {
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        let poses = VNDetectHumanBodyPoseRequest()
        let subjects = VNGenerateForegroundInstanceMaskRequest()
        let h = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up)
        try? h.perform([humans, poses, subjects])
        var people = (humans.results ?? []).map { topLeft($0.boundingBox) }
        for o in poses.results ?? [] {
            guard let b = poseBox(o), !people.contains(where: { $0.contains(CGPoint(x: b.midX, y: b.midY)) }) else { continue }
            people.append(b)
        }
        let other = (subjects.results?.first.map { instanceBoxes($0.instanceMask) } ?? [])
        // tiny specks are noise, not something to put a title on
        let big = { (r: CGRect) in r.width * r.height > 0.0004 }
        return (people.filter(big), other.filter(big))
    }

    /// Everything the finder sees, people first.
    static func all(_ pb: CVPixelBuffer) -> [CGRect] { let f = find(pb); return f.people + f.other }

    /// What "follow the biggest" takes: the biggest person, else the biggest other subject.
    static func biggest(_ f: (people: [CGRect], other: [CGRect])) -> CGRect? {
        let area = { (a: CGRect, b: CGRect) in a.width * a.height < b.width * b.height }
        return f.people.max(by: area) ?? f.other.max(by: area)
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
    private static func instanceBoxes(_ mask: CVPixelBuffer) -> [CGRect] {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return [] }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask), row = CVPixelBufferGetBytesPerRow(mask)
        let p = base.assumingMemoryBound(to: UInt8.self)
        var lo = [Int: (Int, Int)](), hi = [Int: (Int, Int)]()
        for y in 0..<h {
            for x in 0..<w {
                let v = Int(p[y * row + x])
                guard v > 0 else { continue }
                let a = lo[v] ?? (x, y), b = hi[v] ?? (x, y)
                lo[v] = (min(a.0, x), min(a.1, y)); hi[v] = (max(b.0, x), max(b.1, y))
            }
        }
        return lo.keys.sorted().compactMap { k in
            guard let a = lo[k], let b = hi[k] else { return nil }
            return CGRect(x: CGFloat(a.0) / CGFloat(w), y: CGFloat(a.1) / CGFloat(h),
                          width: CGFloat(b.0 - a.0 + 1) / CGFloat(w), height: CGFloat(b.1 - a.1 + 1) / CGFloat(h))
        }
    }
}

/// All AR follows. Main thread: start / stop / settings (and the published state the window shows).
/// Tracker queues: measurements. Render thread: `shift` — a short unfair lock over fixed slots, no allocation.
final class ARFollowEngine: ObservableObject {
    static let shared = ARFollowEngine()
    static let maxFollows = 8

    enum Status: Equatable { case following, lost }
    /// Per graphic input (main thread).
    @Published private(set) var follows: [UUID: ARFollowSettings] = [:]
    @Published private(set) var status: [UUID: Status] = [:]

    private struct Slot {
        var graphic: UUID?
        var settings = ARFollowSettings(camera: UUID())
        var track = ARTrack()
        var content: CGRect?   // the graphic's visible part within its frame
        var glide = ARGlide(), glidedAt = 0.0   // render side: the smoothed position
    }
    /// On the heap: `&` on a stored os_unfair_lock has no stable address (the lock may not work).
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var slots = [Slot](repeating: Slot(), count: maxFollows)
    private var trackers: [UUID: ARObjectTracker] = [:]

    /// Start following `box` (picture 0…1, top-left) in `camera` with `graphic`. False when all slots are taken.
    @discardableResult
    func follow(graphic: InputSource, camera: InputSource, box: CGRect, settings: ARFollowSettings? = nil) -> Bool {
        let s = settings ?? follows[graphic.id] ?? ARFollowSettings(camera: camera.id)
        var cfg = s; cfg.camera = camera.id
        os_unfair_lock_lock(lock)
        let k = slots.firstIndex { $0.graphic == graphic.id } ?? slots.firstIndex { $0.graphic == nil }
        if let k { slots[k] = Slot(graphic: graphic.id, settings: cfg) }
        os_unfair_lock_unlock(lock)
        guard k != nil else { return false }
        trackers[graphic.id]?.stop()
        trackers[graphic.id] = ARObjectTracker(graphic: graphic, camera: camera, box: box, engine: self)
        follows[graphic.id] = cfg
        status[graphic.id] = .following
        return true
    }

    func stop(graphic: UUID) {
        trackers.removeValue(forKey: graphic)?.stop()
        os_unfair_lock_lock(lock)
        for k in slots.indices where slots[k].graphic == graphic { slots[k] = Slot() }
        os_unfair_lock_unlock(lock)
        follows[graphic] = nil
        status[graphic] = nil
    }

    func stopAll() { for g in Array(follows.keys) { stop(graphic: g) } }

    /// Above / below / left / right and the gap, while following.
    func set(_ s: ARFollowSettings, for graphic: UUID) {
        guard follows[graphic] != nil else { return }
        var cfg = s; cfg.camera = follows[graphic]!.camera
        follows[graphic] = cfg
        os_unfair_lock_lock(lock)
        for k in slots.indices where slots[k].graphic == graphic { slots[k].settings = cfg }
        os_unfair_lock_unlock(lock)
    }

    // MARK: tracker queues

    fileprivate func measure(_ graphic: UUID, _ box: CGRect?, confidence: Float, at t: Double) -> (lost: Bool, last: CGRect?) {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        guard let k = slots.firstIndex(where: { $0.graphic == graphic }) else { return (false, nil) }
        slots[k].track.measure(box, confidence: confidence, at: t)
        return (slots[k].track.lost(at: t), slots[k].track.box(at: t) ?? box)
    }

    fileprivate func setContent(_ graphic: UUID, _ r: CGRect?) {
        os_unfair_lock_lock(lock)
        for k in slots.indices where slots[k].graphic == graphic { slots[k].content = r }
        os_unfair_lock_unlock(lock)
    }

    fileprivate func report(_ graphic: UUID, lost: Bool) {
        let s: Status = lost ? .lost : .following
        DispatchQueue.main.async { if self.status[graphic] != nil, self.status[graphic] != s { self.status[graphic] = s } }
    }

    // MARK: render thread

    /// For an overlay showing `graphic`: how far to move it (picture fractions, +y down) and how much of it to
    /// show. Nil = not an AR follow (draw as usual). Shown only while its camera is `onAir` (Program).
    func shift(graphic: UUID, onAir: UUID?, at t: Double) -> (dx: CGFloat, dy: CGFloat, alpha: CGFloat)? {
        os_unfair_lock_lock(lock)
        guard let k = slots.firstIndex(where: { $0.graphic == graphic }) else { os_unfair_lock_unlock(lock); return nil }
        defer { os_unfair_lock_unlock(lock) }
        let s = slots[k]
        guard s.settings.camera == onAir, let box = s.track.box(at: t), let content = s.content else {
            slots[k].glide.reset()   // next time on air it starts where it belongs, not gliding in from the old spot
            return (0, 0, 0)
        }
        let v = ARPlace.shift(content: content, box: box, anchor: s.settings.anchor, gap: s.settings.gap)
        // several outputs draw the same frame: only the first call per tick moves it on
        let p = slots[k].glide.step(to: CGPoint(x: v.dx, y: v.dy), speed: s.track.speed, dt: t - s.glidedAt)
        slots[k].glidedAt = max(t, s.glidedAt)
        return (p.x, p.y, s.track.visibility(at: t))
    }
}

/// Follows one object in one camera with Vision's object tracker (25× a second on its own queue; never the
/// render thread). When it is lost, the finder looks for it again near where it was.
final class ARObjectTracker {
    private let q = DispatchQueue(label: "hongmix.ar.tracker", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var timer: DispatchSourceTimer?
    private weak var camera: InputSource?
    private weak var graphic: InputSource?
    private weak var engine: ARFollowEngine?
    private let graphicID: UUID
    private var handler = VNSequenceRequestHandler()
    private var request: VNTrackObjectRequest?
    private var lastBox: CGRect
    private var wasLost = false
    private var nextFind = 0.0, nextContent = 0.0

    init(graphic: InputSource, camera: InputSource, box: CGRect, engine: ARFollowEngine) {
        self.graphic = graphic
        self.graphicID = graphic.id
        self.camera = camera
        self.engine = engine
        self.lastBox = box
        q.async { self.seed(box) }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: 0.04, leeway: .milliseconds(5))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    func stop() { timer?.cancel(); timer = nil }

    private func seed(_ box: CGRect) {
        let r = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: ARFinder.vision(box)))
        r.trackingLevel = .accurate
        request = r
        handler = VNSequenceRequestHandler()   // a fresh sequence: the old one remembers the old object
        lastBox = box
    }

    private func tick() {
        guard let engine, let camera else { return }
        let now = CACurrentMediaTime()
        if now >= nextContent, let g = graphic {   // where the graphic's visible part is (titles change)
            nextContent = now + 0.5
            // its visible part, then where the input's own zoom and pan put it (a title shrunk to 70 %…)
            // shortcut: assumes the graphic has the picture's aspect and ignores its crop; fine for titles
            let a = g.airAdjust
            let c = AlphaTrim.crop(of: g).map {
                ARPlace.shown(CGRect(x: CGFloat($0.0), y: CGFloat($0.1), width: CGFloat(1 - $0.0 - $0.2), height: CGFloat(1 - $0.1 - $0.3)),
                              zoomX: CGFloat(a.zoom * a.zoomX), zoomY: CGFloat(a.zoom * a.zoomY), panX: CGFloat(a.panX), panY: CGFloat(a.panY))
            }
            engine.setContent(graphicID, c)
        }
        let age = camera.video.age
        guard age < 0.5, let pb = camera.video.latest() else {
            _ = engine.measure(graphicID, nil, confidence: 0, at: now)
            return
        }
        let shot = now - age   // when this picture arrived: the track predicts from there to the frame on air
        var box: CGRect?, confidence: Float = 0
        if let r = request, (try? handler.perform([r], on: pb, orientation: .up)) != nil,
           let o = r.results?.first as? VNDetectedObjectObservation {
            box = ARFinder.topLeft(o.boundingBox)
            confidence = o.confidence
            r.inputObservation = o
        }
        let m = engine.measure(graphicID, box, confidence: confidence, at: shot)
        if let b = m.last, !m.lost { lastBox = b }
        if m.lost != wasLost { wasLost = m.lost; engine.report(graphicID, lost: m.lost) }
        // lost: look for it again (twice a second) near where it was last seen
        if m.lost, now >= nextFind {
            nextFind = now + 0.5
            if let again = ARPick.again(lastBox, in: ARFinder.all(pb)) { seed(again) }
        }
    }
}
