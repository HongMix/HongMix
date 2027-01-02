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
    /// Seconds since the take for media layers without an Out part: runs on when an Out is turned round (nil = `t`).
    var mediaT: Double? = nil
    /// 3.0.1: fields whose text just changed (data / SetText) → seconds since, and the text before.
    var changes: [String: TitleChange] = [:]
    /// Seconds of the In that were left out (a title cut in complete): a movie without an In part still starts at its beginning.
    var skipped = 0.0

    static let resting = TitleClock()
}

struct TitleChange: Equatable {
    var t: Double
    var old: String
}

extension TitleAnimation {
    /// The part of `box` a wipe shows at `e` (0…1, eased), top-left origin. nil = no clip.
    /// `.wipe` is the original left → right rectangle, unchanged; the others start at their own edge and stop clipping when fully in.
    func wipeClip(_ box: CGRect, shown e: CGFloat, H: CGFloat) -> CGRect? {
        switch self {
        case .wipe:
            return CGRect(x: box.minX, y: box.minY - H, width: box.width * e, height: box.height + 2 * H)
        case .wipeFromRight where e < 1:
            return CGRect(x: box.maxX - box.width * e, y: box.minY - H, width: box.width * e, height: box.height + 2 * H)
        case .wipeFromBottom where e < 1:
            return CGRect(x: box.minX - 2 * H, y: box.maxY - box.height * e, width: box.width + 4 * H, height: box.height * e)
        case .wipeFromTop where e < 1:
            return CGRect(x: box.minX - 2 * H, y: box.minY, width: box.width + 4 * H, height: box.height * e)
        default:
            return nil
        }
    }
}

/// Titles whose In a stinger's cut started without the main thread.
final class TitlesAlone: @unchecked Sendable {
    private let lock = NSLock()
    private var set: Set<UUID> = []
    func add(_ id: UUID) { lock.withLock { _ = set.insert(id) } }
    var ids: Set<UUID> { lock.withLock { set } }
}

enum TitleTimeline {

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
    static func applyLoop(_ kind: String, t: Double, amount: Double = 1, rect: CGRect, H: CGFloat, in cg: CGContext) -> CGFloat {
        // `amount`: how far the field is in, so the motion starts and ends without a jump
        let w = sin(t * 2 * .pi / 1.6) * amount
        switch kind {
        case "pulse":
            let s = CGFloat(1 + 0.025 * w)
            cg.translateBy(x: rect.midX, y: rect.midY)
            cg.scaleBy(x: s, y: s)
            cg.translateBy(x: -rect.midX, y: -rect.midY)
            return 1
        case "blink":
            return CGFloat(1 - (0.2 - 0.2 * cos(t * 2 * .pi / 1.6)) * amount)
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
        let shown = held(f, doc, c.t, c.skipped)
        guard let o = c.outT else { return shown }
        if c.t - o < f.inDelay - 1e-9 { return (0, nil) }           // not in yet when Out began: it stays out
        let os = o - outWait(f, doc, press: c.t - o, c.skipped)
        if os < 0 { return shown }
        guard let eff = outEffect(f, doc) else { return (0, nil) }
        // from what it showed when its own Out began (half in, half gone already): never back to full
        let at = held(f, doc, c.t - os, c.skipped)
        let a = at.amount * (1 - min(1, os / outDuration(f, doc)))
        if shown.amount <= a { return shown }                       // its own auto-out is ahead
        return (a, at.amount < 1 ? (at.effect ?? eff) : eff)
    }

    /// Seconds from Out (pressed `press` seconds after the take) until this field starts to leave: its Out delay, but one that
    /// is still coming in turns back at once. It must not go on growing after OUT.
    private static func outWait(_ f: TitleField, _ doc: TitleDocument, press: Double, _ skipped: Double) -> Double {
        held(f, doc, press, skipped).amount < 1 - 1e-6 ? 0 : f.outDelay
    }

    /// The same without an Out pressed: the field's In, and its auto-out (`showUntil`).
    /// `skipped`: a complete start began that far into the In; the auto-out still counts from the take.
    static func held(_ f: TitleField, _ doc: TitleDocument, _ t: Double, _ skipped: Double = 0) -> (amount: Double, effect: TitleAnimation?) {
        let until = f.showUntil + skipped
        func rising(_ t: Double) -> (amount: Double, effect: TitleAnimation?) {
            let local = t - f.inDelay
            if local < 0 { return (0, nil) }
            guard let eff = inEffect(f, doc) else { return (1, nil) }
            return (min(1, local / inDuration(f, doc)), eff)
        }
        guard f.showUntil > 0, t >= until else { return rising(t) }
        guard let eff = outEffect(f, doc) else { return (0, nil) }
        let before = rising(until)
        return (before.amount * (1 - min(1, (t - until) / outDuration(f, doc))), before.amount < 1 ? before.effect : eff)
    }

    /// A media layer moves itself; only an explicit field effect moves (and hides) its box.
    static func hasBoxEffect(_ f: TitleField) -> Bool {
        (f.kind != .video && f.kind != .lottie) || !f.animIn.isEmpty || !f.animOut.isEmpty || f.showUntil > 0
    }

    /// Nothing of the title is visible in the first frame of its In (an empty picture can stand in for it).
    static func startsEmpty(_ doc: TitleDocument) -> Bool {
        guard isTimed(doc) else { return true }
        return doc.fields.allSatisfy { f in
            guard f.visible, !f.isLottieText else { return true }
            return hasBoxEffect(f) ? held(f, doc, 0).amount <= 0.001 : f.inDelay > 0
        }
    }

    /// Seconds after the take until every field is in and every media layer has reached its In point.
    static func settled(_ doc: TitleDocument) -> Double {
        doc.fields.filter(\.visible).reduce(0) { max($0, $1.inDelay + max(inDuration($1, doc), $1.mediaInEnd)) }
    }

    /// Seconds after the take until the title hides what is below it: a full-frame shape without any transparency is in. Without one
    /// (a movie, a Lottie or an image may be transparent): until all is in.
    static func covers(_ doc: TitleDocument) -> Double {
        let all = settled(doc)
        guard isTimed(doc) else { return all }
        return doc.fields.filter(opaque).reduce(all) { min($0, $1.inDelay + (inEffect($1, doc) == nil ? 0 : inDuration($1, doc))) }
    }
    private static func opaque(_ f: TitleField) -> Bool {
        func solid(_ c: String) -> Bool { let h = c.hasPrefix("#") ? c.dropFirst() : c[...]; return h.count == 6 || (h.count == 8 && h.suffix(2).uppercased() == "FF") }
        return f.visible && f.kind == .shape && !f.ellipse && f.cornerRadius <= 0 && f.opacity >= 1 && f.rotation == 0 && f.showUntil <= 0
            && f.x <= 0.0005 && f.y <= 0.0005 && f.x + f.w >= 0.9995 && f.y + f.h >= 0.9995
            && (f.gradient.count >= 2 ? f.gradient.allSatisfy { solid($0.color) } : solid(f.color) && (f.color2.isEmpty || solid(f.color2)))
    }

    /// When the Out part of a media layer starts, in seconds after Out: its In part plays to its end first.
    private static func mediaOutDelay(_ f: TitleField, press: Double) -> Double {
        f.mediaInEnd > 0 ? max(f.outDelay, f.inDelay + f.mediaInEnd - press) : f.outDelay
    }

    /// One field after Out (pressed `press` seconds after the take): seconds until it stands still, and whether it is gone
    /// then. nil = it was not showing. `d`: length of its media.
    private static func outEnd(_ f: TitleField, _ doc: TitleDocument, press: Double, duration d: Double, _ skipped: Double) -> (end: Double, gone: Bool)? {
        guard f.visible, !f.isLottieText, press >= f.inDelay - 1e-9 else { return nil }
        if f.showUntil > 0, press >= f.showUntil + skipped, held(f, doc, press, skipped).amount <= 0 { return nil }
        let media = f.kind == .video || f.kind == .lottie
        if media && d <= 0 { return nil }
        let box: Double? = hasBoxEffect(f) ? outWait(f, doc, press: press, skipped) + (outEffect(f, doc) == nil ? 0 : outDuration(f, doc)) : nil
        let part: Double? = media && f.mediaOutStart > 0 ? mediaOutDelay(f, press: press) + max(0, d - f.mediaOutStart) : nil
        guard let end = [box, part].compactMap({ $0 }).min() else { return (0, false) }
        return (end, true)
    }

    /// Out pressed (clock `c`) before any field came in, or after all left by themselves: there is nothing to move out.
    static func showsNothing(_ doc: TitleDocument, _ c: TitleClock, durations: (TitleField) -> Double) -> Bool {
        guard let o = c.outT else { return false }
        return doc.fields.allSatisfy {
            outEnd($0, doc, press: c.t - o, duration: $0.kind == .video || $0.kind == .lottie ? durations($0) : 0, c.skipped) == nil
        }
    }

    /// From clock `c` (Out running): seconds until the title has moved out, and whether nothing of it is left then.
    /// (0, _) = there is no Out to wait for.
    static func outLeft(_ doc: TitleDocument, _ c: TitleClock, durations: (TitleField) -> Double) -> (seconds: Double, clears: Bool) {
        guard let o = c.outT else { return (0, false) }
        var end = 0.0, clears = true
        for f in doc.fields {
            guard let e = outEnd(f, doc, press: c.t - o, duration: f.kind == .video || f.kind == .lottie ? durations(f) : 0, c.skipped) else { continue }
            end = max(end, e.end)
            if !e.gone { clears = false }
        }
        return (max(0, end - o), clears)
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
        if let o = c.outT, c.t - o < f.inDelay - 1e-9 { return nil }        // not in yet when Out began
        if let o = c.outT, f.mediaOutStart > 0 {
            let ot = o - mediaOutDelay(f, press: c.t - o)
            if ot < 0 { return hold(f, c.t - f.inDelay - unplayed(f, c), last: last, d: d) }
            let m = f.mediaOutStart + ot
            return m >= d ? nil : m
        }
        let lt = (c.mediaT ?? c.t) - f.inDelay - unplayed(f, c)
        if lt < 0 { return nil }
        return hold(f, lt, last: last, d: d)
    }

    /// The part of a movie that a complete start must not jump over (an In part is jumped over: that is its animation).
    private static func unplayed(_ f: TitleField, _ c: TitleClock) -> Double {
        c.skipped > 0 && f.mediaInEnd <= 0 ? max(0, c.skipped - f.inDelay) : 0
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
            let media = f.kind == .video || f.kind == .lottie
            let d = media ? durations(f) : 0
            func playing() -> Bool {
                f.mediaLoop || (c.mediaT ?? c.t) - f.inDelay - unplayed(f, c) < (f.mediaInEnd > 0 ? holdEnd(f, d: d) : d) + 0.1
            }
            if let o = c.outT {
                guard let e = outEnd(f, doc, press: c.t - o, duration: d, c.skipped) else { continue }
                if e.gone ? o < e.end + 0.05 : playing() { return true }
                continue
            }
            if !f.animLoop.isEmpty { return true }
            if !f.animChange.isEmpty, let ch = c.changes[f.id], ch.t < inDuration(f, doc) + 0.05 { return true }
            if media {
                if d <= 0 { continue }
                if playing() { return true }
            }
            if c.t < f.inDelay + (inEffect(f, doc) == nil ? 0 : inDuration(f, doc)) + 0.05 { return true }
            if f.showUntil > 0 && c.t < f.showUntil + c.skipped + outDuration(f, doc) + 0.05 { return true }
        }
        return false
    }

    /// Seconds from Out until every field is gone, for a title that is fully in (the editor's preview).
    static func outLength(_ doc: TitleDocument, durations: (TitleField) -> Double) -> Double {
        outLeft(doc, TitleClock(t: settled(doc), outT: 0, rest: false), durations: durations).seconds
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
        case .slideRight:
            cg.translateBy(x: (1 - e) * (W - rect.minX + W * 0.02), y: 0)
            return min(1, e * 2.5)
        case .slideDown:
            cg.translateBy(x: 0, y: -(1 - e) * (rect.maxY + H * 0.02))
            return min(1, e * 2.5)
        case .wipe, .wipeFromRight, .wipeFromBottom, .wipeFromTop:
            if let c = effect.wipeClip(rect, shown: e, H: H) { cg.clip(to: c) }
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

/// Where a title input is between its In and its Out: the whole-title animation and the per-field clock in one place.
/// Times are the caller's (one clock, on the program frame grid).
struct TitleLife {
    private(set) var takeAt = 0.0               // last In (0 = never taken: at rest)
    private(set) var outAt = 0.0                // last Out (0 = none since)
    private var mediaAt = 0.0                   // last In, never moved: media layers without an Out part keep playing
    private var backAt = 0.0, backFrom = 0.0    // IN during Out: when, and how far the Out had come
    private var from = 1.0, to = 1.0            // whole-title animation, 0 = out … 1 = in
    private(set) var start = 0.0                // 0 = standing still
    private var skipped = 0.0

    var taken: Bool { takeAt > 0 }
    /// Going out or gone (an Out that was turned round is not).
    var leaving: Bool { outAt > 0 && backAt == 0 }

    func clock(_ now: Double) -> TitleClock {
        var c = running(now)
        c.skipped = skipped
        return c
    }
    private func running(_ now: Double) -> TitleClock {
        guard takeAt > 0 else { return .resting }
        let m = max(0, now - mediaAt)
        guard outAt > 0 else { return TitleClock(t: max(0, now - takeAt), outT: nil, rest: false, mediaT: m) }
        let press = outAt - takeAt
        guard backAt > 0 else { return TitleClock(t: press + max(0, now - outAt), outT: max(0, now - outAt), rest: false, mediaT: m) }
        // turned round: the Out runs backwards, then the title goes on from where Out was pressed
        let o = backFrom - max(0, now - backAt)
        return TitleClock(t: o > 0 ? press + o : press - o, outT: o > 0 ? o : nil, rest: false, mediaT: m)
    }

    /// The whole-title animation (`seconds` for the full way; turned round halfway it needs half of it).
    func amount(_ now: Double, seconds: Double) -> Double {
        let d = max(0.05, seconds) * abs(to - from)
        guard start > 0, d > 0 else { return to }
        return from + (to - from) * min(1, max(0, now - start) / d)
    }
    func arrived(_ now: Double, seconds: Double) -> Bool {
        start == 0 || now - start >= max(0.05, seconds) * abs(to - from) - 1e-9
    }
    /// The last frame of the animation is drawn.
    mutating func stand() { start = 0 }

    /// In from the beginning.
    mutating func take(_ now: Double) {
        self = TitleLife()
        takeAt = now; mediaAt = now
        from = 0; start = now
    }

    /// In, as if it had come in `settled` seconds ago.
    mutating func takeComplete(_ now: Double, settled: Double) {
        self = TitleLife()
        takeAt = now - settled; mediaAt = takeAt
        skipped = settled
    }

    /// Out, from whatever it shows now. Nothing when it is going or gone already.
    mutating func out(_ now: Double, seconds: Double, settled: Double) {
        guard !leaving else { return }
        let a = amount(now, seconds: seconds), c = clock(now)
        if c.rest { takeAt = now - settled; mediaAt = takeAt; outAt = now }
        else { takeAt = now - c.t; outAt = now - (c.outT ?? 0) }
        backAt = 0
        from = a; to = 0; start = now
    }

    /// IN while it is going out: it turns round where it is.
    mutating func turnRound(_ now: Double, seconds: Double) {
        guard leaving else { return }
        let a = amount(now, seconds: seconds)
        backFrom = max(0, now - outAt); backAt = now
        from = a; to = 1; start = now
    }
}

/// What a title draws, and what was written while it was leaving: the next name must not show on its way out.
struct TitlePicture {
    private(set) var shown: TitleDocument
    private(set) var waiting: TitleDocument?

    init(_ doc: TitleDocument) { shown = doc }

    /// `hold`: it is on its way out on air.
    mutating func write(_ doc: TitleDocument, hold: Bool) {
        if hold, doc != shown { waiting = doc } else { shown = doc; waiting = nil }
    }
    /// The text of a running clock: also on its way out (the caller writes the document with it right after).
    mutating func run(_ id: String, _ text: String) {
        if let i = shown.fields.firstIndex(where: { $0.id == id }) { shown.fields[i].text = text }
    }
    /// It is gone, or comes in from the beginning. True = something was waiting.
    @discardableResult mutating func release() -> Bool {
        guard let w = waiting else { return false }
        shown = w; waiting = nil
        return true
    }
}

/// The program's frames as titles count them: a step begins shortly after the mixer took the pictures of a frame, so each
/// step has most of a frame to be drawn and every frame gets its own.
struct TitleFrames {
    private(set) var origin = 0.0
    private(set) var fps = 0.0
    static let phase = 0.3          // of a frame after the render tick

    /// `tickAt`: when a render tick was due (0 = not running). Its phase only moves after a stall.
    mutating func follow(tickAt: Double, fps f: Double) {
        guard f > 0 else { return }
        let o = tickAt + TitleFrames.phase / f
        if fps != f { origin = o; fps = f; return }
        guard tickAt > 0 else { return }
        let e = (o - origin).remainder(dividingBy: 1 / f)
        if abs(e) > 1e-5 { origin += e }
    }
    func step(_ now: Double) -> Int { Int(((now - origin) * fps + 1e-6).rounded(.down)) }
    func time(_ now: Double) -> Double { origin + Double(step(now)) / fps }
    func next(after now: Double) -> Double { origin + Double(step(now) + 1) / fps }
}

/// A title's countdown. Times are the caller's clock, `set` = the time it starts from.
struct TitleCountdown {
    var remaining = 300.0
    var end = 0.0
    var running = false
    var paused = false
    private(set) var fired = false              // "completed" was sent

    func left(_ now: Double) -> Double { running && !paused ? max(0, end - now) : remaining }
    func finished(_ now: Double) -> Bool { running && !paused && end <= now }

    /// True once when it reaches zero.
    mutating func completes(_ now: Double) -> Bool {
        guard finished(now), !fired else { return false }
        fired = true
        return true
    }
    mutating func reset(to s: Double) {
        remaining = max(0, s); running = false; paused = false; fired = false
    }
    /// Start; at zero (finished, or stopped there) from the set time again.
    mutating func start(_ now: Double, set: Double) {
        guard !running || paused || finished(now) else { return }
        if left(now) <= 0 { remaining = max(0, set) }
        end = now + remaining
        running = true; paused = false
        fired = remaining <= 0
    }
    mutating func pause(_ now: Double) {
        guard running, !paused else { return }
        remaining = left(now); paused = true
    }
    mutating func resume(_ now: Double) {
        guard running, paused else { return }
        end = now + remaining; paused = false
    }
    /// + / − seconds; time added to a finished one counts from now.
    mutating func adjust(_ s: Double, _ now: Double) {
        guard running, !paused else { remaining = max(0, remaining + s); return }
        if end <= now { if s > 0 { end = now + s; fired = false } } else { end += s }
    }
    /// New remaining time without stopping.
    mutating func change(to s: Double, _ now: Double) {
        guard running, !paused else { remaining = max(0, s); return }
        end = now + s
        if s > 0 { fired = false }
    }
}
