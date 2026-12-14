import Foundation
import CoreGraphics

// AR follow: a title (overlay) that sits next to an object the camera sees (rider, horse, car, person) and
// moves with it. Pure logic, no Vision or Metal: picture coordinates are 0…1 with the origin top-left.

/// Where a following title sits next to its object.
enum ARAnchor: String, Codable, CaseIterable { case above, below, left, right }

enum ARPlace {
    /// Where `content` (0…1 of the graphic's own frame) appears in the picture once the input's own zoom and
    /// pan are applied, the way the mixer draws it (same aspect as the picture).
    static func shown(_ content: CGRect, zoomX: CGFloat, zoomY: CGFloat, panX: CGFloat, panY: CGFloat) -> CGRect {
        CGRect(x: (content.minX - 0.5) * zoomX + 0.5 + panX / 2, y: (content.minY - 0.5) * zoomY + 0.5 - panY / 2,
               width: content.width * zoomX, height: content.height * zoomY)
    }

    /// How far to move the whole graphic (fractions of the picture, +x right, +y down) so that `content`, its
    /// visible part, sits `gap` away from `box` on the `anchor` side. A side without room flips to the opposite
    /// side (a title never covers the rider because the head is near the top); then kept `margin` inside.
    static func shift(content: CGRect, box: CGRect, anchor: ARAnchor, gap: CGFloat, margin: CGFloat = 0.02) -> CGVector {
        func place(_ a: ARAnchor) -> CGPoint {   // the content's new top-left
            switch a {
            case .above: return CGPoint(x: box.midX - content.width / 2, y: box.minY - gap - content.height)
            case .below: return CGPoint(x: box.midX - content.width / 2, y: box.maxY + gap)
            case .left:  return CGPoint(x: box.minX - gap - content.width, y: box.midY - content.height / 2)
            case .right: return CGPoint(x: box.maxX + gap, y: box.midY - content.height / 2)
            }
        }
        func fits(_ p: CGPoint) -> Bool {
            p.x >= margin && p.y >= margin && p.x + content.width <= 1 - margin && p.y + content.height <= 1 - margin
        }
        func fitsAcross(_ a: ARAnchor, _ p: CGPoint) -> Bool {   // only the direction away from the object counts
            switch a {
            case .above, .below: return p.y >= margin && p.y + content.height <= 1 - margin
            case .left, .right: return p.x >= margin && p.x + content.width <= 1 - margin
            }
        }
        let o: ARAnchor   // the other side (a switch: this runs on the render thread, no allocation)
        switch anchor { case .above: o = .below; case .below: o = .above; case .left: o = .right; case .right: o = .left }
        var p = place(anchor)
        if !fitsAcross(anchor, p), fitsAcross(o, place(o)) { p = place(o) }
        if !fits(p) {   // slide along the edge; a graphic wider than the picture stays centred
            p.x = content.width > 1 - 2 * margin ? (1 - content.width) / 2 : min(max(p.x, margin), 1 - margin - content.width)
            p.y = content.height > 1 - 2 * margin ? (1 - content.height) / 2 : min(max(p.y, margin), 1 - margin - content.height)
        }
        return CGVector(dx: p.x - content.minX, dy: p.y - content.minY)
    }
}

/// One followed object over time: the tracker's boxes (a few dozen a second, each ~0.1 s old by the time the
/// picture is on air) in, a steady box for any render time out. An alpha-beta filter (position + speed): it
/// smooths the tracker's wobble without trailing behind a moving horse, and predicts it to the frame on air.
struct ARTrack {
    /// Below this the tracker's own confidence counts as "not seen".
    var minConfidence: Float = 0.3
    /// Not seen for this long = lost (the title fades out); a jump or a horse behind a fence is shorter.
    var lostAfter = 0.5
    /// Fade in when found, fade out once lost (seconds).
    var fade = 0.3
    /// Predicted at most this far past the last measurement; after that it holds.
    var maxLead = 0.25
    private var pos = CGPoint.zero, vel = CGVector.zero, size = CGSize.zero
    /// The object's speed (picture widths/heights a second).
    var speed: CGVector { vel }
    private var updated: Double?   // time of the last measurement used
    private var found: Double?     // when it was (last) found: the fade in starts there
    private static let alpha: CGFloat = 0.35, beta: CGFloat = 0.05, sizeAlpha: CGFloat = 0.2
    /// A miss this big in one measurement (a tenth of the picture) is a re-lock, not motion.
    private static let jump: CGFloat = 0.1

    mutating func measure(_ box: CGRect?, confidence: Float, at t: Double) {
        guard let box, confidence >= minConfidence, box.width > 0, box.height > 0 else { return }
        let z = CGPoint(x: box.midX, y: box.midY)
        guard let t0 = updated, !lost(at: t), t > t0 else {   // first sight, or found again: start fresh there
            pos = z; vel = .zero; size = box.size; updated = t; found = t; return
        }
        let dt = CGFloat(t - t0)
        let guess = CGPoint(x: pos.x + vel.dx * dt, y: pos.y + vel.dy * dt)
        let r = CGVector(dx: z.x - guess.x, dy: z.y - guess.y)
        if hypot(r.dx, r.dy) > Self.jump {   // the tracker re-locked somewhere else: go there, don't swing over
            pos = z; vel = .zero; size = box.size; updated = t; return
        }
        pos = CGPoint(x: guess.x + Self.alpha * r.dx, y: guess.y + Self.alpha * r.dy)
        vel = CGVector(dx: vel.dx + Self.beta / dt * r.dx, dy: vel.dy + Self.beta / dt * r.dy)
        size = CGSize(width: size.width + Self.sizeAlpha * (box.width - size.width),
                      height: size.height + Self.sizeAlpha * (box.height - size.height))
        updated = t
    }

    /// Where the object is at render time `t` (nil before it was seen and once it is lost).
    func box(at t: Double) -> CGRect? {
        guard let t0 = updated, visibility(at: t) > 0 || !lost(at: t) else { return nil }
        let lead = CGFloat(min(max(t - t0, 0), maxLead))
        let c = CGPoint(x: pos.x + vel.dx * lead, y: pos.y + vel.dy * lead)
        return CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
    }

    func lost(at t: Double) -> Bool { updated.map { t - $0 > lostAfter } ?? false }

    /// 0…1: how much of the title shows (fading in after it was found, out after it was lost).
    func visibility(at t: Double) -> CGFloat {
        guard let t0 = updated, let f = found else { return 0 }
        let fadeIn = (t - f) / fade, fadeOut = 1 - (t - t0 - lostAfter) / fade
        return CGFloat(min(1, max(0, min(fadeIn, fadeOut))))
    }
}

enum ARPick {
    /// The suggestion under a click; where several overlap (a rider on a horse) the smallest.
    static func at(_ p: CGPoint, in boxes: [CGRect]) -> CGRect? {
        boxes.filter { $0.contains(p) }.min { $0.width * $0.height < $1.width * $1.height }
    }

    /// After losing it at `last`: the suggestion that is most likely the same object — close by (centre within
    /// one box size) and of a similar size (area within ×2); nil when none is.
    static func again(_ last: CGRect, in boxes: [CGRect]) -> CGRect? {
        let area = last.width * last.height
        let reach = max(last.width, last.height)
        return boxes.filter { b in
            let ratio = b.width * b.height / area
            return ratio > 0.5 && ratio < 2 && hypot(b.midX - last.midX, b.midY - last.midY) < reach
        }.min { hypot($0.midX - last.midX, $0.midY - last.midY) < hypot($1.midX - last.midX, $1.midY - last.midY) }
    }

    /// The biggest box (by area); nil when there is none.
    static func biggest(_ boxes: [CGRect]) -> CGRect? { boxes.max { $0.width * $0.height < $1.width * $1.height } }
}

/// 2.9.6 (247): what a follow re-acquires after a cut or a loss. `person`: only person detections (ARFollowAuto,
/// a click on a person); never jumps onto graphics or other subjects. `any`: the operator chose another subject
/// (a horse, a car): re-acquire only near where it was, as before.
enum ARTarget: String { case person, any }

/// 2.9.6 (247): re-acquiring after a scene cut or a loss. Pure, so the tracker and the tests share it.
enum ARReacquire {
    enum Decision: Equatable {
        case keep            // the followed object is still there: carry on, no re-seed (no jitter on a false cut)
        case seed(CGRect)    // the same object, found again near where it was
        case fresh(CGRect)   // a new shot: start over on the biggest candidate (the graphic cuts there, fades in)
        case hide            // a new shot with nothing to follow (graphics only, no person): hide until one shows
        case wait            // nothing yet: keep looking
    }

    /// Lost for this long (after `ARTrack.lostAfter`) with nothing near the old spot: pick afresh.
    static let freshAfter = 0.3

    /// Boxes this much alike (intersection over union) after a cut are the same object in the same place.
    static let sameOverlap: CGFloat = 0.4

    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let n = i.width * i.height
        return n / (a.width * a.height + b.width * b.height - n)
    }

    /// `near`: the last box; `candidates`: what the finder saw of the target's kind (people for `.person`);
    /// `cut`: the shot changed (a cut, or a dissolve that just ended); `tracking`: the tracker still has it (not
    /// lost); `lostFor`: seconds since it was lost (nil = not lost); `canFresh`: may pick a new object (`.person`).
    static func decide(near: CGRect, candidates: [CGRect], cut: Bool, tracking: Bool, lostFor: Double?,
                       canFresh: Bool) -> Decision {
        if cut {
            // 2.9.6 (249): after a cut only the very same box (same place and size) is the same object. A close-up's
            // big box "near" a person in the wide is not: that glided ~2 s. Anything else is picked afresh at once.
            if let b = candidates.max(by: { overlap($0, near) < overlap($1, near) }), overlap(b, near) >= sameOverlap {
                return tracking ? .keep : .seed(b)
            }
            if canFresh { return ARPick.biggest(candidates).map { .fresh($0) } ?? .hide }
            if let b = ARPick.again(near, in: candidates) { return tracking ? .keep : .seed(b) }   // another subject: as before
            return .wait
        }
        if let b = ARPick.again(near, in: candidates) { return .seed(b) }
        if canFresh, (lostFor ?? -1) >= freshAfter, let b = ARPick.biggest(candidates) { return .fresh(b) }
        return .wait
    }
}

/// 2.9.6 (247): spotting a scene cut in the tracker's small proxy frame: a coarse grid of mean brightness, compared
/// with the grid a few ticks earlier. A cut changes most cells at once; a person moving or a slow pan does not.
enum ARScene {
    static let cols = 8, rows = 6
    /// Mean difference of the grid cells (0…1) that counts as a cut.
    static var threshold: Float = 0.08   // real shows: cuts 0.13–0.19, steady shots and pans ≤ 0.04

    /// The grid of a BGRA picture (every 4th pixel of every 4th row; ~0.5 ms on a 640 px proxy).
    static func signature(_ base: UnsafeRawPointer, width w: Int, height h: Int, rowBytes: Int) -> [Float] {
        var sum = [Float](repeating: 0, count: cols * rows), n = [Float](repeating: 0, count: cols * rows)
        guard w >= cols, h >= rows else { return sum }
        let p = base.assumingMemoryBound(to: UInt8.self)
        for y in stride(from: 0, to: h, by: 4) {
            let r = p + y * rowBytes, cy = y * rows / h
            for x in stride(from: 0, to: w, by: 4) {
                let px = r + x * 4   // B G R A
                let luma = 0.114 * Float(px[0]) + 0.587 * Float(px[1]) + 0.299 * Float(px[2])
                let k = cy * cols + x * cols / w
                sum[k] += luma; n[k] += 1
            }
        }
        for k in sum.indices { sum[k] = n[k] > 0 ? sum[k] / n[k] / 255 : 0 }
        return sum
    }

    /// Mean absolute difference of two grids (0…1); 0 when they don't match in size.
    static func change(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var d: Float = 0
        for k in a.indices { d += abs(a[k] - b[k]) }
        return d / Float(a.count)
    }

    static func isCut(_ a: [Float], _ b: [Float]) -> Bool { change(a, b) > threshold }
}

/// 2.9.6 (249): cuts and dissolves in the tracker's picture, one grid per tick (~25 a second). A cut: the grid
/// differs a lot from ~0.12 s before. A dissolve (or a fast wipe): it differs a lot from ~0.5 s before while no
/// single step is a cut; then nothing is re-picked until the picture holds still again (no jump mid-dissolve), and
/// that moment counts as a cut. Pure: the tracker and the tests share it.
struct ARSceneWatch {
    enum Event: Equatable { case none, cut, transition, settled }
    /// Mean grid difference over ~0.5 s that starts a dissolve (real shows: steady shots and pans ≤ 0.04).
    static var dissolve: Float = 0.08
    /// The dissolve has ended when the ~0.12 s change falls under this share of its value mid-dissolve (a slow fade
    /// changes little per tick, so a fixed level would end it early), and under `still` (steady shots ≤ 0.013).
    static var settleShare: Float = 0.4
    static var still: Float = 0.015
    static let shortTicks = 3, longTicks = 12
    /// A dissolve never holds the search back longer than this.
    static let maxTransition = 2.0

    private var ring: [[Float]] = []   // the last `longTicks` grids, oldest first
    private(set) var inTransition = false
    private var since = 0.0, stillTicks = 0, quietUntil = 0.0, peak: Float = 0

    mutating func reset() { ring = []; inTransition = false; stillTicks = 0 }

    mutating func step(_ sig: [Float], at now: Double) -> Event {
        defer { ring.append(sig); if ring.count > Self.longTicks { ring.removeFirst() } }
        let short = ring.count >= Self.shortTicks ? ARScene.change(ring[ring.count - Self.shortTicks], sig) : 0
        if inTransition {
            peak = max(peak, short)
            stillTicks = short < min(Self.still, peak * Self.settleShare) ? stillTicks + 1 : 0
            guard stillTicks >= 3 || now - since > Self.maxTransition else { return .none }
            inTransition = false; quietUntil = now + 0.5; ring = []
            return .settled
        }
        guard now >= quietUntil else { return .none }
        if short > ARScene.threshold {
            quietUntil = now + 0.5; ring = []   // one cut, one search: the next frames still differ from the old shot
            return .cut
        }
        if ring.count >= Self.longTicks, ARScene.change(ring[0], sig) > Self.dissolve {
            inTransition = true; since = now; stillTicks = 0; peak = short
            return .transition
        }
        return .none
    }
}

/// Where a camera is in the switcher, for AR follow (pure: the render tick and the tracker gate both use it).
enum ARBus {
    /// The tracker runs (warms up) while the camera is on Preview or Program; on neither it is fully idle.
    static func tracks(camera: UUID, program: UUID?, preview: UUID?) -> Bool { camera == program || camera == preview }

    /// How much of the Program picture the camera is (0…1): 1 on Program, 0 elsewhere; during a mix (`mix` = the
    /// transition's progress) the outgoing camera has 1 − t and the incoming one t. The graphic shows by this much,
    /// so it leaves and arrives with its camera (a cut cuts it, a mix fades it), never over another camera.
    static func weight(camera: UUID, program: UUID?, preview: UUID?, mix: Float?) -> CGFloat {
        let t = CGFloat(min(max(mix ?? 0, 0), 1))
        if camera == program { return mix == nil ? 1 : 1 - t }
        if camera == preview, mix != nil { return t }
        return 0
    }
}

/// Moves the graphic smoothly each rendered frame: a critically damped spring (no overshoot) towards where it
/// should be, carried along at the object's own speed so a steadily moving object gets no lag. Measurement
/// wobble and jumps (a re-lock, flipping to the other side) become a glide instead of a step. A dead zone holds
/// the graphic still while the target only trembles within it (a standing presenter: the title does not shimmer).
struct ARGlide {
    var stiffness = 10.0   // rad/s: settles a jump in about 0.7 s
    /// Target moves smaller than this (a fraction of the picture, ~4 px at 1080p) don't move the graphic.
    var deadZone: CGFloat = 0.002
    private var p: CGPoint?, v = CGVector.zero, held = CGPoint.zero

    mutating func step(to target: CGPoint, speed: CGVector, dt: Double) -> CGPoint {
        guard let cur = p else { p = target; held = target; v = .zero; return target }
        let h = CGFloat(min(max(dt, 0), 0.1)), w = CGFloat(stiffness)   // a hitch longer than 0.1 s is not followed
        guard h > 0 else { return cur }
        // the dead zone: `held` is dragged along only by the part of a move beyond it (no step at its edge)
        let d = CGVector(dx: target.x - held.x, dy: target.y - held.y), n = hypot(d.dx, d.dy)
        var carry = CGVector.zero
        if n > deadZone {
            let k = 1 - deadZone / n
            held.x += d.dx * k; held.y += d.dy * k
            carry = speed   // really moving: ride along at the object's speed
        }
        // spring on where it would be now (`held` is a now-position) and on the speed relative to the object
        let ax = -w * w * (cur.x + v.dx * h - held.x) - 2 * w * (v.dx - carry.dx)
        let ay = -w * w * (cur.y + v.dy * h - held.y) - 2 * w * (v.dy - carry.dy)
        v.dx += ax * h; v.dy += ay * h
        let next = CGPoint(x: cur.x + v.dx * h, y: cur.y + v.dy * h)
        p = next
        return next
    }

    mutating func reset() { p = nil; v = .zero }
}
