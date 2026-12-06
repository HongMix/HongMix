import Foundation
import CoreGraphics

// PTZ person tracking, the pure part: which person to follow and how the camera should move to keep them
// framed. No Vision, no network: body points in, pan/tilt speeds (-1…1, + = right / up) out. PTZTracker
// (app only) feeds it from the camera's own picture and hands the speeds to the PTZ controller.

/// Body points of one person in the picture: 0…1, origin top-left, y down. Missing points are nil.
struct PTZTrackPerson: Equatable {
    var eyes: CGPoint?
    var shoulders: CGPoint?
    var hips: CGPoint?
    /// Around every point found (for picking by click and the outline on the monitor).
    var box: CGRect

    /// Where the person is, for following and for telling frames apart: the torso, else the head, else the box.
    var anchor: CGPoint {
        if let s = shoulders, let h = hips { return CGPoint(x: (s.x + h.x) / 2, y: (s.y + h.y) / 2) }
        return shoulders ?? eyes ?? hips ?? CGPoint(x: box.midX, y: box.midY)
    }
}

/// The operator: keeps one person framed (waist shot: eyes on the upper eye line, torso centred), lets them
/// move freely inside the shot, follows calmly when they really leave it, and stops as soon as the framing is
/// good again (not when they are exactly centred).
struct PTZFramer {
    /// Waist shot: eyes this far from the top.
    static let eyeLine = 0.30
    /// Free zone: how far (share of the picture, either side) the framing may drift before the camera moves.
    static let freeX = 0.12, freeY = 0.08
    /// Once following, stop when the framing is back within this share of the free zone.
    static let settle = 0.35
    /// Speed per share of the picture off: 0.4 off = full speed.
    static let gain = 2.5
    /// Unseen this long: lost (the camera holds still and waits for them).
    static let lostAfter = 0.6

    private(set) var target: PTZTrackPerson?
    private(set) var lost = false
    private var pick: CGPoint?
    private var last: CGPoint?
    private var lastSeen = 0.0
    private var followX = false, followY = false
    private var command = (pan: 0.0, tilt: 0.0)

    /// `pick`: a point clicked on the picture (that person is followed); nil = the person nearest the middle.
    init(pick: CGPoint? = nil) { self.pick = pick }

    mutating func step(_ people: [PTZTrackPerson], now: Double) -> (pan: Double, tilt: Double) {
        guard let p = choose(people, now: now) else {
            if last != nil && now - lastSeen >= Self.lostAfter { lost = true }
            if lost || last == nil { command = (0, 0); followX = false; followY = false }
            return command                                  // a missed frame or two: keep going as before
        }
        target = p; last = p.anchor; lastSeen = now; lost = false
        let ex = p.anchor.x - 0.5
        let eye = p.eyes?.y ?? p.shoulders.map { $0.y - 0.14 }      // no eyes (turned away): from the shoulders
        let ey = eye.map { $0 - Self.eyeLine } ?? 0
        followX = Self.follow(followX, ex, Self.freeX)
        followY = eye != nil && Self.follow(followY, ey, Self.freeY)
        command = (followX ? Self.speed(ex) : 0, followY ? -Self.speed(ey) : 0)   // eyes too low → tilt down
        return command
    }

    /// Start following past the free zone; keep following until back within `settle` of it.
    private static func follow(_ on: Bool, _ e: Double, _ zone: Double) -> Bool {
        on ? abs(e) > zone * settle : abs(e) > zone
    }

    private static func speed(_ e: Double) -> Double { max(-1, min(1, e * gain)) }

    /// First frame: the clicked person or the one nearest the middle. Then: whoever is nearest to where they
    /// were, within a distance that grows slowly while they are unseen (someone far away is not picked up).
    private mutating func choose(_ people: [PTZTrackPerson], now: Double) -> PTZTrackPerson? {
        func dist(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }
        guard let last else {
            let at = pick ?? CGPoint(x: 0.5, y: 0.5)
            pick = nil
            return people.first { $0.box.contains(at) } ?? people.min { dist($0.anchor, at) < dist($1.anchor, at) }
        }
        let reach = min(0.35, 0.25 + 0.1 * (now - lastSeen))
        return people.filter { dist($0.anchor, last) <= reach }.min { dist($0.anchor, last) < dist($1.anchor, last) }
    }
}
