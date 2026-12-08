import Foundation
import CoreGraphics

// PTZ person tracking, the pure part: which person to follow and how the camera should move to keep them
// framed. No Vision, no network: body points and the background's slide in, pan/tilt speeds (-1…1, + = right /
// up) out. PTZTracker (app only) feeds it from the camera's own picture and hands the speeds to the controller.

/// Body points of one person in the picture: 0…1, origin top-left, y down. Missing points are nil.
struct PTZTrackPerson: Equatable {
    var eyes: CGPoint?
    var shoulders: CGPoint?
    var hips: CGPoint?
    /// `eyes` is the nose (eyes not found): fine for framing, not for measuring the size.
    var eyesGuessed = false
    /// Clothing colours (PTZTracker measures them; nil = unknown, then only the position tells people apart).
    var look: PTZLook?
    /// Around every point found (for picking by click and the outline on the monitor).
    var box: CGRect

    /// Where the person is, for following and for telling frames apart: the torso, else the head, else the box.
    var anchor: CGPoint {
        if let s = shoulders, let h = hips { return CGPoint(x: (s.x + h.x) / 2, y: (s.y + h.y) / 2) }
        return shoulders ?? eyes ?? hips ?? CGPoint(x: box.midX, y: box.midY)
    }
}

/// What someone looks like, for telling people apart: the colours of the torso and of what's below the hips
/// (shirt, trousers / skirt). Only in memory while tracking: no face, nothing stored.
struct PTZLook: Equatable {
    /// Colour shares per region: 8 hues + dark / mid / light for greys (blacks, whites, greys and dim colours).
    var torso: [Double]
    var legs: [Double]?
    static let bins = 11

    init(torso: [Double], legs: [Double]?) { self.torso = torso; self.legs = legs }

    /// Measures from an RGBA picture (8 bits per channel, row-major) at the person's body points.
    init?(rgba p: UnsafePointer<UInt8>, width w: Int, height h: Int, rowBytes: Int, of person: PTZTrackPerson) {
        guard let sh = person.shoulders else { return nil }
        let half = max(person.box.width * 0.25, 0.01)
        let x = person.hips.map { ($0.x + sh.x) / 2 } ?? sh.x
        let torsoEnd = person.hips?.y ?? sh.y + person.box.height * 0.3
        func histogram(_ y0: Double, _ y1: Double) -> [Double]? {
            let xa = max(0, Int((x - half) * Double(w))), xb = min(w, Int((x + half) * Double(w)))
            let ya = max(0, Int(y0 * Double(h))), yb = min(h, Int(y1 * Double(h)))
            guard xb - xa >= 2, yb - ya >= 2 else { return nil }
            var bins = [Double](repeating: 0, count: Self.bins)
            let step = max(1, min(xb - xa, yb - ya) / 24)                 // ~24×24 samples is plenty
            for y in stride(from: ya, to: yb, by: step) {
                for x in stride(from: xa, to: xb, by: step) {
                    let i = y * rowBytes + x * 4
                    for (b, w) in Self.votes(Double(p[i]), Double(p[i + 1]), Double(p[i + 2])) { bins[b] += w }
                }
            }
            let n = bins.reduce(0, +)
            return n > 0 ? bins.map { $0 / n } : nil
        }
        guard let t = histogram(sh.y, torsoEnd) else { return nil }
        torso = t
        legs = person.hips.flatMap { histogram($0.y, $0.y + max(0.02, ($0.y - sh.y) * 0.8)) }
    }

    /// Bins 0…7 hue, 8…10 dark / mid / light grey. A colour votes for its two nearest hues (soft: video noise
    /// on a colour that sits between two bins doesn't flip it from one to the other).
    static func votes(_ r: Double, _ g: Double, _ b: Double) -> [(Int, Double)] {
        let mx = max(r, g, b), mn = min(r, g, b), v = mx / 255
        if v < 0.2 || (mx - mn) / mx < 0.3 { return [(v < 0.3 ? 8 : v < 0.65 ? 9 : 10, 1)] }
        var hue: Double
        if mx == r { hue = (g - b) / (mx - mn) } else if mx == g { hue = 2 + (b - r) / (mx - mn) } else { hue = 4 + (r - g) / (mx - mn) }
        let h = (hue / 6 * 8 + 8.5).truncatingRemainder(dividingBy: 8)   // bin centres at whole numbers
        let lo = Int(h) % 8, w = h - Double(Int(h))
        return [(lo, 1 - w), ((lo + 1) % 8, w)]
    }

    /// Mostly the old look, a little of the new (slow light changes follow, one odd frame doesn't).
    func blended(with n: PTZLook) -> PTZLook {
        func mix(_ a: [Double], _ b: [Double]) -> [Double] { zip(a, b).map { $0 * 0.8 + $1 * 0.2 } }
        return PTZLook(torso: mix(torso, n.torso), legs: legs.flatMap { l in n.legs.map { mix(l, $0) } } ?? n.legs ?? legs)
    }

    /// 0 (nothing in common) … 1 (the same colours), over the regions both have; the torso counts most (dark
    /// trousers are common, shirts tell people apart).
    func similarity(_ o: PTZLook) -> Double {
        func overlap(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + min($1.0, $1.1) } }
        let t = overlap(torso, o.torso)
        guard let l = legs, let ol = o.legs else { return t }
        return t * 0.6 + overlap(l, ol) * 0.4
    }
}

/// How much of the person the shot shows.
enum PTZShot: String, CaseIterable {
    case close, waist, full

    /// Eyes to shoulders, share of the picture height (about 25 cm of a person): what the zoom aims for.
    var size: Double {
        switch self {
        case .close: return 0.36      // head and shoulders, cut at the chest
        case .waist: return 0.20      // down to the hips
        case .full: return 0.12       // head to feet
        }
    }

    /// Eyes this far from the top.
    var eyeLine: Double {
        switch self {
        case .close: return 0.35
        case .waist: return 0.30
        case .full: return 0.15
        }
    }
}

/// How the operator frames: the shot (eye line, and the size the zoom aims for), whether it zooms along when the
/// person walks closer or further away (off: the zoom stays the operator's), and how tight (× the shot's size).
/// `panLock` / `tiltLock`: that axis is held still (its loop commands 0, and zooming along doesn't wait for it).
struct PTZFraming: Equatable {
    var shot: PTZShot = .waist
    var zoom = false
    var tightness = 1.0
    var panLock = false
    var tiltLock = false
    var size: Double { shot.size * max(0.3, min(3, tightness)) }
}

/// One axis (pan, tilt or zoom) of the operator, for a camera it knows nothing about. Like a camera operator it reads
/// the camera's own motion from the background sliding by, so it can tell the person's movement from the
/// camera's. From that it learns how fast this camera moves the picture per command at this zoom (`k`) and how
/// far the picture runs behind (`delay`), and acts on the gap as it is *now*: what the picture shows, plus what
/// the person did since, minus the move already sent but not visible yet. So it neither overshoots when zoomed
/// in nor lags when wide.
/// `e`: how far the framing is off, share of the picture (+ = right of / below where they belong). The command
/// (+ = pan right / tilt down) reduces it.
struct PTZAxisLoop {
    /// The camera reaches an asked speed about this long later (PTZEaser ramp).
    static let camLag = 0.3
    /// Calm: close the gap over about this long.
    static let closeTime = 1.2
    /// Below this (share per second) the person counts as standing.
    static let still = 0.04
    static let delays = stride(from: 0.1, through: 1.2, by: 0.05).map { $0 }

    /// Picture shares per second at command 1, learned. Starts cautious (as if zoomed in on a fast camera).
    private(set) var k: Double
    private let k0: Double
    /// `k`: the first guess, on the fast side (gentle commands); learning stays within k/20 … 6.7·k.
    init(k: Double = 6) { self.k = k; k0 = k }
    /// Picture delay in seconds, learned (starts at a typical network delay).
    private(set) var delay = 0.4
    private(set) var following = false
    private var u = 0.0, actual = 0.0, lastT: Double?
    /// Modelled camera speed (command units) and the camera's picture speed read from the background (nil when
    /// the background couldn't be read).
    private var hist: [(t: Double, a: Double, cam: Double?)] = []
    private var seen: (t: Double, e: Double)?
    private var vWorld = 0.0
    private var lastFit = -1.0

    /// The modelled camera speed at time `t` (command units).
    private func actualAt(_ t: Double) -> Double {
        guard let i = hist.lastIndex(where: { $0.t <= t }) else { return 0 }
        return hist[i].a
    }

    /// One frame. `scene`: how far the picture content slid along this axis since the last frame (share of the
    /// picture; nil = unknown). Returns the command.
    mutating func step(e: Double?, scene: Double?, zone: Double, settle: Double, now: Double) -> Double {
        let dt = lastT.map { now - $0 } ?? 0
        if dt > 0 { actual += (u - actual) * (1 - exp(-dt / Self.camLag)) }
        lastT = now
        // the content slides the other way; only between consecutive frames (a slide over a skipped frame divided
        // by one frame's time would under-read it). The camera standing still (nothing asked for long enough to
        // show): a moving background (LED wall, crowd) is not camera motion.
        let idle = abs(actual) < 0.02 && abs(actualAt(now - delay - Self.camLag)) < 0.02
        var cam = dt > 0 && dt < 0.15 ? scene.map { idle ? 0 : -$0 / dt } : nil
        // the camera surely moves but the background hardly slides: the reading follows something else (a person
        // filling the frame, an end stop): unknown, the model stands in
        // (moving since before the longest delay, so it can't just be a longer delay than learned)
        let a1 = actualAt(now - delay), a2 = actualAt(now - Self.delays.last!)
        let expected = (a1 > 0) == (a2 > 0) ? k * min(abs(a1), abs(a2)) : 0
        if let c = cam, !idle, expected > 0.05, abs(c) < 0.25 * expected { cam = nil }
        hist.append((now, actual, cam))
        hist.removeAll { $0.t < now - 4 }
        if now - lastFit >= 0.5 { lastFit = now; fit() }
        guard let e else { reset(); return 0 }
        // the person's own speed: how they slide in the picture plus how the camera slid it
        if let p = seen, now - p.t > 0, now - p.t < 0.35 {
            let camSeen = cam ?? k * actualAt(now - delay)
            vWorld = vWorld * 0.5 + ((e - p.e) / (now - p.t) + camSeen) * 0.5
        } else { vWorld = 0 }
        seen = (now, e)
        var flight = 0.0                                                // move sent, not in the picture yet
        for (a, b) in zip(hist, hist.dropFirst()) where b.t > now - delay { flight += a.a * (b.t - max(a.t, now - delay)) }
        let gap = e + vWorld * delay - k * flight
        if following { following = abs(gap) > zone * settle || abs(vWorld) > Self.still }
        else { following = abs(e) > zone && abs(gap) > zone }
        u = following ? max(-1, min(1, (vWorld + gap / Self.closeTime) / k)) : 0
        return u
    }

    /// Learns `k` and `delay`: the delay at which the camera speed asked best explains the background's slide,
    /// and the picture speed per command at that delay (least squares over the last few seconds).
    private mutating func fit() {
        let pts = hist.compactMap { h in h.cam.map { (h.t, $0) } }
        guard pts.count >= 10 else { return }
        var best: (err: Double, k: Double, d: Double)?
        for d in Self.delays {
            var sxy = 0.0, sxx = 0.0, syy = 0.0
            for (t, c) in pts { let a = actualAt(t - d); sxy += a * c; sxx += a * a; syy += c * c }
            guard sxx > 0.02 else { continue }                           // not enough camera motion to learn from
            let kk = sxy / sxx, err = syy - kk * sxy
            if kk > 0, best == nil || err < best!.err { best = (err, kk, d) }
        }
        // only a fit the background clearly follows: a person filling the frame, an end stop or a busy
        // background make the slide disagree with the commands, and learning from that would run away
        guard let b = best, b.err < 0.4 * pts.reduce(0, { $0 + $1.1 * $1.1 }) else { return }
        // step by step either way (one odd fit can't swing it); slower than thought more cautiously, since
        // stronger commands overshoot
        k = min(k0 * 6.7, max(k0 / 20, min(k * 2, max(b.k, k * 0.8))))
        delay = b.d
    }

    /// Person lost / turned away: stop and forget their motion (what was learned about the camera stays).
    mutating func reset() { u = 0; following = false; seen = nil; vWorld = 0 }
}

/// The operator: keeps one person framed (waist shot: eyes on the upper eye line, torso centred), lets them
/// move freely inside the shot, follows calmly when they really leave it, and stops as soon as the framing is
/// good again (not when they are exactly centred).
struct PTZFramer {
    /// Free zone: how far (share of the picture, either side) the framing may drift before the camera moves.
    static let freeX = 0.12, freeY = 0.08
    /// Once following, stop when the framing is back within this share of the free zone.
    static let settle = 0.35
    /// Unseen this long: lost (the camera holds still and waits for them).
    static let lostAfter = 0.6
    /// Looks: below this they're someone else; at least this to recognise them again once lost.
    static let sameLook = 0.5, recognise = 0.7
    /// Zoom free zone: the size may be this far off (ln, ±22 %) before the camera zooms.
    static let freeZoom = 0.2
    /// Too small this long before zooming in (looking down at notes makes them look smaller for a while).
    static let zoomInAfter = 4.0

    private(set) var target: PTZTrackPerson?
    private(set) var lost = false
    private var pick: CGPoint?
    private var clicked: (at: CGPoint, since: Double?)?
    /// How the person followed looks (kept up to date while they're clearly alone).
    private var look: PTZLook?
    private var last: CGPoint?
    private var lastSeen = 0.0
    /// How fast they move in the picture (share per second), smoothed: where to look for them after a blink.
    private var vel = (x: 0.0, y: 0.0)
    var framing: PTZFraming { didSet { if framing != oldValue { zoomLoop.reset(); smallSince = nil; lastSize = nil } } }
    private var panLoop = PTZAxisLoop(), tiltLoop = PTZAxisLoop()
    /// ln of the size per second at zoom command 1 (about 20× over 5 s)
    private var zoomLoop = PTZAxisLoop(k: 1)
    private var smallSince: Double?
    private var lastSize: Double?
    private var command = (pan: 0.0, tilt: 0.0, zoom: 0.0)

    /// Learned picture speed per pan command and picture delay (tests / diagnostics).
    var panRate: Double { panLoop.k }
    var panDelay: Double { panLoop.delay }

    /// `pick`: a point clicked on the picture (that person is followed); nil = the person nearest the middle.
    init(pick: CGPoint? = nil, framing: PTZFraming = PTZFraming()) { self.pick = pick; self.framing = framing }

    /// A click on the picture: follow whoever stands there (their outline contains the point) once a frame shows
    /// them, within a second; a click next to everyone changes nothing. The camera's learned speed stays.
    mutating func repick(_ at: CGPoint) { clicked = (at, nil) }

    /// One analysed frame: the people found and how far the background slid since the last frame (share of the
    /// picture, + = right / down; nil when it couldn't be read). Returns pan / tilt (+ = right / up) and zoom (+ = in).
    mutating func step(_ people: [PTZTrackPerson], scene: CGVector? = nil, now: Double)
        -> (pan: Double, tilt: Double, zoom: Double) {
        let sx = scene.map { Double($0.dx) }, sy = scene.map { Double($0.dy) }
        if let c = clicked {
            if let p = people.first(where: { $0.box.contains(c.at) }) {
                clicked = nil
                last = p.anchor; look = p.look; lastSeen = now; lost = false; vel = (0, 0)
            } else if now - (c.since ?? now) > 1 { clicked = nil } else { clicked?.since = c.since ?? now }
        }
        guard let p = choose(people, now: now) else {
            if last != nil && now - lastSeen >= Self.lostAfter { lost = true }
            if lost || last == nil {
                command = (0, 0, 0)
                _ = panLoop.step(e: nil, scene: sx, zone: Self.freeX, settle: Self.settle, now: now)
                _ = tiltLoop.step(e: nil, scene: sy, zone: Self.freeY, settle: Self.settle, now: now)
                _ = zoomLoop.step(e: nil, scene: nil, zone: Self.freeZoom, settle: Self.settle, now: now)
                smallSince = nil; lastSize = nil
            }
            return command                                  // a missed frame or two: keep going as before
        }
        if let prev = last, now - lastSeen > 0, now - lastSeen < 0.35 {
            let dt = now - lastSeen
            vel = (vel.x * 0.6 + (p.anchor.x - prev.x) / dt * 0.4, vel.y * 0.6 + (p.anchor.y - prev.y) / dt * 0.4)
        } else { vel = (0, 0) }
        target = p; last = p.anchor; lastSeen = now; lost = false
        // a locked axis: no framing error, so its loop stands still (and keeps learning the camera from the scene)
        let pan = panLoop.step(e: framing.panLock ? nil : p.anchor.x - 0.5, scene: sx, zone: Self.freeX, settle: Self.settle, now: now)
        let down = tiltLoop.step(e: framing.tiltLock ? nil : p.eyes.map { $0.y - framing.shot.eyeLine }, scene: sy,
                                 zone: Self.freeY, settle: Self.settle, now: now)
        command = (pan, -down, zoom(p, now: now))                    // eyes too low → tilt down; no eyes → holds
        return command
    }

    /// Zoom towards the shot's size (ln scale: the same calm zoom at any focal length). The size's own change is
    /// the zoom's "background slide" (walking closer is slow next to a zoom, and the fit's quality check drops
    /// the rest). Holds without real eyes and shoulders; zooms in only when they've looked too small for a while
    /// and the framing is right (zooming in on someone off centre pushes them out of the picture).
    private mutating func zoom(_ p: PTZTrackPerson, now: Double) -> Double {
        func hold() -> Double { -zoomLoop.step(e: nil, scene: nil, zone: Self.freeZoom, settle: Self.settle, now: now) }
        guard framing.zoom, let eyes = p.eyes, !p.eyesGuessed, let sh = p.shoulders, sh.y - eyes.y > 0.01 else { smallSince = nil; lastSize = nil; return hold() }
        let e = log((sh.y - eyes.y) / framing.size)              // + = too big
        let slide = lastSize.map { e - $0 }
        lastSize = e
        if e < -Self.freeZoom { smallSince = smallSince ?? now } else { smallSince = nil }
        // tilting along while zooming in is fine (zooming moves the eyes off their line), as long as they stay near it
        // a locked axis can't fix its framing: zooming in must not wait for it
        let offX = !framing.panLock && (panLoop.following || abs(p.anchor.x - 0.5) > Self.freeX)
        let offY = !framing.tiltLock && abs(eyes.y - framing.shot.eyeLine) > 2 * Self.freeY
        let off = offX || offY
        let waiting = !zoomLoop.following && now - (smallSince ?? now) < Self.zoomInAfter
        if e < 0 && (off || waiting) { return hold() }
        return -zoomLoop.step(e: e, scene: slide, zone: Self.freeZoom, settle: Self.settle, now: now)
    }

    /// First frame: the clicked person or the one nearest the middle. Then: the person who looks like them (their
    /// clothes), near where they'd be now. Someone who looks different is never "them", also not in their spot:
    /// then they're unseen, and after a while lost. Once lost, whoever looks like them is picked up anywhere.
    /// Without looks (not measured): the nearest within a reach that starts small and grows while unseen.
    private mutating func choose(_ people: [PTZTrackPerson], now: Double) -> PTZTrackPerson? {
        func dist(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }
        guard let last else {
            let at = pick ?? CGPoint(x: 0.5, y: 0.5)
            pick = nil
            let p = people.first { $0.box.contains(at) } ?? people.min { dist($0.anchor, at) < dist($1.anchor, at) }
            look = p?.look
            return p
        }
        let gone = now - lastSeen
        let ahead = gone < Self.lostAfter ? gone : 0                     // after a blink: where they were heading
        let at = CGPoint(x: last.x + vel.x * ahead, y: last.y + vel.y * ahead)
        let reach = min(0.35, 0.08 + 0.3 * gone)
        func alike(_ p: PTZTrackPerson) -> Double? { look.flatMap { l in p.look.map { l.similarity($0) } } }
        let chosen: PTZTrackPerson?
        if lost && look != nil {
            // only someone who clearly looks like them: two lookalikes (a panel in dark suits) is a guess
            let ranked = people.compactMap { p in alike(p).map { (p, $0) } }.sorted { $0.1 > $1.1 }
            if let best = ranked.first, best.1 >= Self.recognise, ranked.count < 2 || best.1 - ranked[1].1 >= 0.15 {
                chosen = best.0
            } else { chosen = nil }
        } else {
            // no look measured (shoulders hidden): only right where they were
            chosen = people.filter { p in
                let d = dist(p.anchor, at)
                return d <= reach && (alike(p).map { $0 >= Self.sameLook } ?? (d <= 0.08))
            }
            .min { dist($0.anchor, at) - (alike($0) ?? 0) < dist($1.anchor, at) - (alike($1) ?? 0) }
        }
        // learn how they look now (light changes): only a sure match with nobody close enough to mix in
        if let c = chosen, let l = c.look, (alike(c) ?? 1) >= Self.recognise,
           !people.contains(where: { $0 != c && dist($0.anchor, c.anchor) < 0.15 }) {
            look = look.map { $0.blended(with: l) } ?? l
        }
        return chosen
    }

}
