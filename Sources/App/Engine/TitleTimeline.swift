import Foundation
import CoreGraphics

// 3.0.1 — per-field timeline maths (pure; used by the renderer, the editor's preview and the tests).
// A title whose fields all leave the timing at "" / 0 never comes here: it draws exactly as before.

/// Where a title is in its life: `t` seconds since the take (In), `outT` seconds since Out began.
/// `rest` = not taken (editor canvas, PVW thumbnail before the take): everything shown in its held state.
struct TitleClock: Equatable {
    var t: Double = 0
    var outT: Double? = nil
    var rest = true
    /// 3.0.1: fields whose text just changed (data / SetText) → seconds since, and the text before.
    var changes: [String: TitleChange] = [:]

    static let resting = TitleClock()
}

struct TitleChange: Equatable {
    var t: Double
    var old: String
}

enum TitleTimeline {
    static let loopEffects = ["pulse", "blink", "float"]

    /// The passes to draw for a field: normally itself once (nil = its normal presence). During a
    /// "data changed" animation: the old text going out then the new one coming in ("cross": both at once).
    static func changePasses(_ f: TitleField, _ doc: TitleDocument, _ c: TitleClock)
        -> [(TitleField, Double?, TitleAnimation?)] {
        guard !f.animChange.isEmpty, let ch = c.changes[f.id], !c.rest, c.outT == nil else { return [(f, nil, nil)] }
        let d = inDuration(f, doc)
        let p = max(0, min(1, ch.t / d))
        if p >= 1 { return [(f, nil, nil)] }
        var old = f
        old.text = ch.old
        if f.animChange == "cross" {
            return [(old, 1 - p, .fade), (f, p, .fade)]
        }
        let eff = TitleAnimation(rawValue: f.animChange) ?? .fade
        return p < 0.5 ? [(old, 1 - p * 2, eff)] : [(f, (p - 0.5) * 2, eff)]
    }

    /// A gentle repeating motion while the field is fully in. Returns an alpha factor.
    static func applyLoop(_ kind: String, t: Double, rect: CGRect, H: CGFloat, in cg: CGContext) -> CGFloat {
        let w = sin(t * 2 * .pi / 1.6)
        switch kind {
        case "pulse":
            let s = CGFloat(1 + 0.025 * w)
            cg.translateBy(x: rect.midX, y: rect.midY)
            cg.scaleBy(x: s, y: s)
            cg.translateBy(x: -rect.midX, y: -rect.midY)
            return 1
        case "blink":
            return CGFloat(0.8 + 0.2 * cos(t * 2 * .pi / 1.6))
        case "float":
            cg.translateBy(x: 0, y: CGFloat(w) * H * 0.004)
            return 1
        default:
            return 1
        }
    }

    /// The document uses per-field timing (some field has its own animation, delay, media …).
    static func isTimed(_ doc: TitleDocument) -> Bool { doc.fields.contains { $0.hasOwnTiming } }

    static func inDuration(_ f: TitleField, _ doc: TitleDocument) -> Double {
        f.inDuration > 0 ? f.inDuration : max(0.05, doc.animateSeconds)
    }
    static func outDuration(_ f: TitleField, _ doc: TitleDocument) -> Double {
        f.outDuration > 0 ? f.outDuration : max(0.05, doc.animateSeconds)
    }
    static func inEffect(_ f: TitleField, _ doc: TitleDocument) -> TitleAnimation? {
        if f.animIn == "none" { return nil }
        return TitleAnimation(rawValue: f.animIn) ?? doc.inOutEffect
    }
    static func outEffect(_ f: TitleField, _ doc: TitleDocument) -> TitleAnimation? {
        if f.animOut == "none" { return nil }
        return TitleAnimation(rawValue: f.animOut) ?? TitleAnimation(rawValue: f.animIn) ?? doc.inOutEffect
    }

    /// 0 = not shown … 1 = fully in, and the effect that moves it (nil = cut).
    static func presence(_ f: TitleField, _ doc: TitleDocument, _ c: TitleClock) -> (amount: Double, effect: TitleAnimation?) {
        if c.rest { return (1, nil) }
        // out wins once it has started
        var outStart: Double?
        if let o = c.outT { outStart = o - f.outDelay }
        else if f.showUntil > 0 { outStart = c.t - f.showUntil }
        if let os = outStart, os >= 0 {
            guard let eff = outEffect(f, doc) else { return (0, nil) }
            let p = min(1, os / outDuration(f, doc))
            return (1 - p, eff)
        }
        let local = c.t - f.inDelay
        if local < 0 { return (0, nil) }
        guard let eff = inEffect(f, doc) else { return (1, nil) }
        return (min(1, local / inDuration(f, doc)), eff)
    }

    /// Media time (seconds into the movie / animation) for a video or lottie field, nil = draw nothing.
    static func mediaTime(_ f: TitleField, _ c: TitleClock, duration d: Double) -> Double? {
        guard d > 0 else { return nil }
        let last = max(0, d - 1.0 / 120)
        if c.rest {
            if f.mediaInEnd > 0 { return min(last, f.mediaInEnd) }
            if f.mediaOutStart > 0 { return min(last, max(0, f.mediaOutStart - 1.0 / 60)) }
            return f.mediaLoop ? 0 : last * 0.5
        }
        if let o = c.outT, f.mediaOutStart > 0 {
            let ot = o - f.outDelay
            if ot < 0 { return hold(f, c.t - f.inDelay, last: last, d: d) }
            let m = f.mediaOutStart + ot
            return m >= d ? nil : m
        }
        let lt = c.t - f.inDelay
        if lt < 0 { return nil }
        return hold(f, lt, last: last, d: d)
    }

    private static func hold(_ f: TitleField, _ lt: Double, last: Double, d: Double) -> Double {
        if f.mediaInEnd > 0 { return min(max(0, lt), min(last, holdEnd(f, d: d))) }
        if f.mediaLoop { return lt.truncatingRemainder(dividingBy: d) }
        return min(max(0, lt), last)
    }

    /// 3.0.1: where an on-air media field stops. Hold-play runs past the In point up to one frame before Out
    /// (or the end without an Out point); otherwise it stays on the In point's frame.
    static func holdEnd(_ f: TitleField, d: Double) -> Double {
        // no OUT point: playing to the end could land on a faded-out last frame, so keep the IN freeze
        guard f.mediaHoldPlay, f.mediaInEnd > 0, f.mediaOutStart > f.mediaInEnd else { return f.mediaInEnd }
        let last = max(0, d - 1.0 / 120)
        return min(last, max(f.mediaInEnd, f.mediaOutStart - 1.0 / 60))
    }

    /// Something on screen is still moving at this clock (the input must keep redrawing).
    static func isMoving(_ doc: TitleDocument, _ c: TitleClock, durations: (TitleField) -> Double) -> Bool {
        if c.rest { return false }
        for f in doc.fields where f.visible {
            if !f.animLoop.isEmpty && c.outT == nil { return true }
            if !f.animChange.isEmpty, let ch = c.changes[f.id], ch.t < inDuration(f, doc) + 0.05 { return true }
            if f.kind == .video || f.kind == .lottie {
                let d = durations(f)
                if d <= 0 { continue }
                if let o = c.outT {
                    if f.mediaOutStart > 0 && o - f.outDelay < d - f.mediaOutStart + 0.1 { return true }
                } else {
                    if f.mediaLoop { return true }
                    let lt = c.t - f.inDelay
                    let end = f.mediaInEnd > 0 ? holdEnd(f, d: d) : d
                    if lt < end + 0.1 { return true }
                }
            }
            let p = presence(f, doc, c).amount
            if let o = c.outT {
                if o - f.outDelay < outDuration(f, doc) + 0.05 { return true }
            } else {
                if p < 1 || c.t < f.inDelay + 0.05 { return true }
                if f.showUntil > 0 && c.t < f.showUntil + outDuration(f, doc) + 0.05 { return true }
            }
        }
        return false
    }

    /// Seconds from Out until every field is gone (for the input's "out finished").
    static func outLength(_ doc: TitleDocument, durations: (TitleField) -> Double) -> Double {
        var m = 0.0
        for f in doc.fields where f.visible {
            if (f.kind == .video || f.kind == .lottie), f.mediaOutStart > 0 {
                m = max(m, f.outDelay + max(0, durations(f) - f.mediaOutStart))
            } else {
                m = max(m, f.outDelay + outDuration(f, doc))
            }
        }
        return m
    }

    /// Applies one field's In/Out effect to the context (already saved by the caller). Returns the alpha
    /// to multiply into the field, 0 = skip drawing.
    static func apply(_ effect: TitleAnimation?, amount a: Double, rect: CGRect, W: CGFloat, H: CGFloat, in cg: CGContext) -> CGFloat {
        guard let effect else { return a > 0 ? 1 : 0 }
        if a <= 0.001 { return 0 }
        let e = CGFloat(a * a * (3 - 2 * a))
        switch effect {
        case .fade:
            cg.translateBy(x: 0, y: (1 - e) * H * 0.03)
            return e
        case .slideLeft:
            cg.translateBy(x: -(1 - e) * (rect.maxX + W * 0.02), y: 0)
            return min(1, e * 2.5)
        case .slideUp:
            cg.translateBy(x: 0, y: (1 - e) * (H - rect.minY + H * 0.02))
            return min(1, e * 2.5)
        case .wipe:
            cg.clip(to: CGRect(x: rect.minX, y: rect.minY - H, width: rect.width * e, height: rect.height + 2 * H))
            return 1
        case .pop:
            let s = 0.6 + 0.4 * e + 0.06 * sin(e * .pi)
            cg.translateBy(x: rect.midX, y: rect.midY)
            cg.scaleBy(x: s, y: s)
            cg.translateBy(x: -rect.midX, y: -rect.midY)
            return min(1, e * 1.8)
        }
    }
}
