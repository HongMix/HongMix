import Foundation

// Standalone test of one mix/effects bank (MEState): transitions, T-bar, stinger, overlays, FTB, audio weights.
//   bash tests/mixeffects/run.sh

extension KeyedDecodingContainer {   // test shim for the app's decoding helper (InputModel.swift)
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T { (try? decodeIfPresent(T.self, forKey: key)) ?? fallback }
}

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failures += 1 }
}
func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.001 }

let camA = UUID(), camB = UUID(), logo = UUID(), sting = UUID()
let frame = 1.0 / 50

func bank() -> MEState {
    var m = MEState()
    m.programID = camA
    m.previewID = camB
    return m
}

// A 1 s fade, halfway
do {
    var m = bank()
    m.transitionActive = true; m.transitionStart = 10; m.transitionDuration = 1
    let r = m.advance(now: 10.5, frameDuration: frame)
    check(near(r.t, 0.5) && !r.completed, "fade halfway: t = 0.5, still running")
    check(m.programID == camA && m.previewID == camB, "fade halfway: Program and Preview unchanged")
    let w = m.airWeights(t: r.t)
    check(near(w[camA] ?? -1, 0.5) && near(w[camB] ?? -1, 0.5), "fade halfway: both inputs at half volume")
}

// The fade ends
do {
    var m = bank()
    m.transitionActive = true; m.transitionStart = 10; m.transitionDuration = 1
    let r = m.advance(now: 11.0, frameDuration: frame)
    check(r.completed && r.t == 0 && !m.transitionActive, "fade end: completed, t back to 0")
    check(m.programID == camB && m.previewID == camA, "fade end: Program and Preview swapped")
    let w = m.airWeights(t: r.t)
    check(w[camB] == 1 && w[camA] == nil, "fade end: only the new Program is heard")
}

// T-bar held at 30 %: never completes on its own
do {
    var m = bank()
    m.transitionActive = true; m.transitionStart = 0; m.transitionDuration = 1; m.manualT = 0.3
    let r = m.advance(now: 100, frameDuration: frame)
    check(near(r.t, 0.3) && !r.completed && m.programID == camA, "T-bar at 0.3: follows the bar, no swap")
}

// Stinger: swaps once at its cut point
do {
    var m = bank()
    m.stinger = StingerState(slot: 1, id: sting, start: 5, cutMs: 400)
    _ = m.advance(now: 5.3, frameDuration: frame)
    check(m.programID == camA, "stinger before cut point: no swap")
    _ = m.advance(now: 5.4, frameDuration: frame)
    check(m.programID == camB && m.stinger?.cutDone == true, "stinger at cut point: swapped")
    _ = m.advance(now: 5.5, frameDuration: frame)
    check(m.programID == camB, "stinger after cut point: swaps only once")
    check(m.airWeights(t: 0)[sting] == 1, "stinger is heard at full volume")
}

// A CUT (or a direct cut) while a stinger plays, before its cut point: the stinger must not swap it back later
do {
    var m = bank()
    m.stinger = StingerState(slot: 1, id: sting, start: 5, cutMs: 400)
    _ = m.advance(now: 5.1, frameDuration: frame)
    m.cut()
    check(m.programID == camB, "cut during stinger: B on air")
    _ = m.advance(now: 5.5, frameDuration: frame)
    check(m.programID == camB, "cut during stinger: the stinger's cut point doesn't swap A back")
    var d = bank()
    d.stinger = StingerState(slot: 1, id: sting, start: 5, cutMs: 400)
    d.cutDirect(sting)
    _ = d.advance(now: 5.5, frameDuration: frame)
    check(d.programID == sting, "direct cut during stinger: stays on the chosen input")
}

// Overlay 1 fades in over 500 ms (25 frames at 50p)
do {
    var m = bank()
    m.overlays[0].id = logo; m.overlays[0].target = 1
    for _ in 0..<12 { _ = m.advance(now: 0, frameDuration: frame) }
    check(m.overlays[0].alpha > 0.4 && m.overlays[0].alpha < 0.6, "overlay fade: about half after 250 ms")
    check(near(m.airWeights(t: 0)[logo] ?? -1, m.overlays[0].alpha), "overlay volume follows its fade")
    for _ in 0..<20 { _ = m.advance(now: 0, frameDuration: frame) }
    check(m.overlays[0].alpha == 1, "overlay fade: fully in after 500 ms")
    m.overlaySettings[0].effect = .cut
    m.overlays[0].target = 0
    _ = m.advance(now: 0, frameDuration: frame)
    check(m.overlays[0].alpha == 0, "overlay with Cut: gone in one frame")
}

// Fade to black: 1 s
do {
    var m = bank()
    m.ftbTarget = 1
    for _ in 0..<25 { _ = m.advance(now: 0, frameDuration: frame) }
    check(near(m.ftb, 0.5), "FTB: half after 0.5 s")
    for _ in 0..<30 { _ = m.advance(now: 0, frameDuration: frame) }
    check(m.ftb == 1, "FTB: black after 1 s")
}

// On air / visible: what tally and decoding rely on
do {
    var m = bank()
    check(m.isOnAir(camA) && !m.isOnAir(camB), "on air: Program yes, Preview no")
    check(m.visibleIDs() == [camA, camB], "visible: Program and Preview keep decoding")
    m.transitionActive = true
    check(m.isOnAir(camB), "on air: Preview during a transition")
    m.overlays[2].id = logo; m.overlays[2].target = 1
    check(!m.isOnAir(logo) && m.visibleIDs().contains(logo), "overlay switched on: decoding, on air from its first frame")
    _ = m.advance(now: 0, frameDuration: frame)
    check(m.isOnAir(logo), "overlay fading in: on air")
}

// Master Overlays and Master FTB
do {
    var ms = MasterState()
    ms.overlays[1].id = logo; ms.overlays[1].target = 1
    ms.overlaySettings[1].effect = .cut
    ms.ftbTarget = 1
    ms.advance(frameDuration: frame)
    check(ms.overlays[1].alpha == 1 && ms.isOnAir(logo), "Master Overlay 2 with Cut: on in one frame")
    check(ms.airWeights()[logo] == 1, "Master Overlay is heard")
    check(near(ms.ftb, 0.02), "Master FTB moves 1/50 per frame at 50p")
    ms.overlays[1].target = 0
    ms.advance(frameDuration: frame)
    check(!ms.isOnAir(logo) && ms.visibleIDs().isEmpty, "Master Overlay off: not on air, stops decoding")
}

// Switching: CUT, direct cut, AUTO start rules, overlays, FTB, removed inputs
do {
    var m = bank()
    m.cut()
    check(m.programID == camB && m.previewID == camA, "cut: Preview and Program swap")
    m.cutDirect(logo)
    check(m.programID == logo && m.previewID == camA, "cut direct: Program replaced, Preview stays")
    check(m.startAuto(.wipe, seconds: 0.8, now: 3), "auto: starts")
    check(m.transition == .wipe && m.transitionDuration == 0.8 && m.transitionStart == 3, "auto: effect, duration, start time")
    check(!m.startAuto(.fade, seconds: 1, now: 4) && m.transition == .wipe, "auto: refused while one runs")
    var n = bank(); n.stinger = StingerState(slot: 1, id: sting, start: 0, cutMs: 500)
    check(!n.startAuto(.fade, seconds: 1, now: 0), "auto: refused while a stinger plays")
    var e = bank(); e.previewID = nil
    check(!e.startAuto(.fade, seconds: 1, now: 0), "auto: refused without Preview")
    var o = bank()
    o.overlayIn(1, logo); o.overlays[1].alpha = 1
    o.overlayIn(1, logo)
    check(o.overlays[1].alpha == 1, "overlay in again with the same input: no flash")
    o.overlayIn(1, camA)
    check(o.overlays[1].alpha == 0 && o.overlays[1].id == camA, "overlay in with another input: starts transparent")
    o.overlayOut(1)
    check(o.overlays[1].target == 0, "overlay out: fades to 0")
    check(o.toggleFTB() && o.ftbTarget == 1 && !o.toggleFTB() && o.ftbTarget == 0, "FTB toggles on and off")
    var l = bank(); l.cutDirect(logo, over: .infinity)
    check(l.under?.id == camA && l.under?.alpha(1e9) == 1 && l.isOnAir(camA), "a lower third cut to Program: the picture before stays below it")
    check(l.airWeights(t: 0)[camA] == 1, "with its sound")
    _ = l.advance(now: 1e9, frameDuration: 0.02); check(l.under?.id == camA, "for as long as the title is there")
    l.cutDirect(logo, over: nil); check(l.under?.id == camA, "the same title again: still there")
    let second = UUID(); l.cutDirect(second, over: .infinity); check(l.under?.id == camA, "the next lower third: the same picture below")
    var k = l; k.cutDirect(UUID(), over: 5); check(k.under?.id == camA && k.under?.stays == false && k.airWeights(t: 0)[camA] == nil, "a full-screen title after it: until it is covered, without its sound")
    var c = l; c.cutDirect(camA); check(c.under == nil && c.programID == camA, "back to the picture: only it")
    c = l; c.forget(camA); check(c.under == nil && c.programID == second, "its input is removed")
    c = l; c.previewID = camB; _ = c.startAuto(.fade, seconds: 1, now: 10); let (ht, _) = c.advance(now: 10.5, frameDuration: 0.02)
    check(near(c.airWeights(t: ht)[camA] ?? -1, 0.5), "its sound leaves with a mix"); _ = c.advance(now: 11.1, frameDuration: 0.02); check(c.under == nil && c.programID == camB, "after the mix it is gone")
    c = l; c.previewID = camA; _ = c.startAuto(.fade, seconds: 1, now: 10); let (bt, _) = c.advance(now: 10.5, frameDuration: 0.02)
    check(c.airWeights(t: bt)[camA] == 1, "a mix back to the picture below: its sound does not dip")
    c = l; check(c.staying.contains(camA), "the picture below stays (its titles are not leaving)")
    c.previewID = camB; _ = c.startAuto(.fade, seconds: 1, now: 10); check(!c.staying.contains(camA), "it leaves with a mix to another camera")
    var f = bank(); f.overlayIn(0, camB); f.stinger = StingerState(slot: 1, id: camB, start: 0, cutMs: 1)
    f.forget(camB)
    check(f.previewID == nil && f.overlays[0].id == nil && f.stinger == nil && f.programID == camA, "removed input: gone from Preview, overlay, stinger")
    var p = MEPanel(); p.programID = camA; p.overlayIDs[2] = camA; p.overlayOn[2] = true
    p.forget(camA)
    check(p.programID == nil && p.overlayIDs[2] == nil && !p.overlayOn[2], "removed input: gone from the ME 2 panel")
    var mp = MasterPanel(); mp.overlayIDs[0] = logo; mp.overlayOn[0] = true
    mp.forget(logo)
    check(mp.overlayIDs[0] == nil && !mp.overlayOn[0], "removed input: gone from the Master Overlays")
}

// An overlay whose title plays its own Out stays until that is over
do {
    for fps in [60000.0 / 1001, 50, 25] {
        let f = 1 / fps
        func frames(_ out: (seconds: Double, clears: Bool), _ e: OverlayEffect, then: (Int, inout OverlayState) -> Void = { _, _ in }) -> (stay: Int, gone: Int) {
            var o = [OverlayState(id: logo, target: 1, alpha: 1)]
            var os = OverlaySettings(); os.effect = e; os.durationMs = 400
            o[0].leave(out: out, frameDuration: f)
            var stay = 0, n = 0
            while o[0].alpha > 0, n < 2000 { n += 1; then(n, &o[0]); OverlayState.fade(&o, [os], frameDuration: f); if o[0].alpha == 1 { stay = n } }
            return (stay, n)
        }
        let out = frames((0.5, true), .fade)
        check(Double(out.stay) * f >= 0.5 && Double(out.gone) * f <= 0.5 + 5 * f, "Out 0.5 s: full until it is over, then gone at once (\(out))")
        let none = frames((0, false), .cut)
        check(none.gone == 1, "no Out, Cut: gone in one frame, as before")
        let rest = frames((0.5, false), .fade)
        check(Double(rest.gone) * f >= 0.9 - f && Double(rest.gone) * f <= 0.9 + 5 * f, "something is left: the channel's fade follows")
        let broken = frames((60, true), .cut)
        check(Double(broken.gone) * f <= OverlayState.longestHold + 5 * f, "an Out of 60 s: 10 s at most")
        var m = bank(); m.overlayIn(0, logo); m.overlays[0].alpha = 1
        m.overlays[0].leave(out: (0.5, true), frameDuration: f)
        for _ in 0..<3 { _ = m.advance(now: 0, frameDuration: f) }
        m.overlayIn(0, logo)
        for _ in 0..<Int(2 * fps) { _ = m.advance(now: 0, frameDuration: f) }
        check(m.overlays[0].alpha == 1 && m.overlays[0].hold == 0, "IN again during the Out: it stays on")
    }
}

// Who stays in the picture: a title that is seen but does not stay is leaving, and its new text waits
do {
    var m = bank()
    func stays(_ id: UUID) -> Bool { m.staying.contains(id) }
    check(stays(camA) && !stays(camB), "at rest: Program stays")
    _ = m.startAuto(.fade, seconds: 1, now: 0)
    check(!stays(camA) && stays(camB), "AUTO: Program is leaving from the first moment")
    _ = m.advance(now: 0.5, frameDuration: frame)
    check(!stays(camA), "… halfway too")
    _ = m.advance(now: 1.1, frameDuration: frame)
    check(m.programID == camB && stays(camB) && !stays(camA), "… and after it the new Program stays")
    m = bank(); m.manualT = 0.4; m.transitionActive = true
    check(!stays(camA), "T-bar halfway: leaving")
    m.manualT = nil; m.transitionActive = false
    check(stays(camA), "T-bar back at 0: it stays, the text goes live")
    m = bank(); m.stinger = StingerState(slot: 1, id: sting, start: 0, cutMs: 500)
    check(!stays(camA) && stays(camB), "stinger before its cut: leaving")
    _ = m.advance(now: 0.6, frameDuration: frame)
    check(stays(camB) && !stays(camA), "stinger after its cut: the new Program stays")
    m = bank(); _ = m.startAuto(.fade, seconds: 1, now: 0); m.overlayIn(0, camA)
    check(stays(camA), "leaving on Program but on as an overlay: it stays live")
    m.overlayOut(0)
    check(!stays(camA), "… until that goes out too")
    m = bank(); m.previewID = camA; _ = m.startAuto(.fade, seconds: 1, now: 0)
    check(stays(camA), "in both pictures: it stays live")
    m = bank(); m.stinger = StingerState(slot: 1, id: sting, start: 0, cutMs: 500); m.previewID = nil
    check(stays(camA), "nothing comes in: Program stays")
}

// Routing: where a switch lands (the table in the 2 M/E plan)
do {
    func r(_ d: InputDestination, _ from: MESide, follow: Bool) -> SwitchRoute { SwitchRoute.decide(d, from: from, me2Follows: follow) }
    var x = r(.normal, .me1, follow: true)
    check(x.me1 && x.me2 && x.me2FollowsAfter, "Normal on ME 1, ME 2 following: both, ME 2 keeps following")
    x = r(.normal, .me1, follow: false)
    check(x.me1 && !x.me2 && !x.me2FollowsAfter, "Normal on ME 1, ME 2 on its own: only ME 1")
    x = r(.normal, .me2, follow: true)
    check(!x.me1 && x.me2 && !x.me2FollowsAfter, "Normal on ME 2: only ME 2, which stops following")
    x = r(.both, .me1, follow: false)
    check(x.me1 && x.me2 && x.me2FollowsAfter, "Always both on ME 1: both, ME 2 follows again")
    x = r(.both, .me2, follow: false)
    check(x.me1 && x.me2 && x.me2FollowsAfter, "Always both on ME 2: both")
    x = r(.me1Only, .me1, follow: true)
    check(x.me1 && !x.me2 && x.me2FollowsAfter, "Only ME 1 on ME 1: ME 2 stays where it is, still following")
    x = r(.me1Only, .me2, follow: true)
    check(!x.me1 && !x.me2 && x.refused, "Only ME 1 on ME 2: refused")
    x = r(.me2Only, .me1, follow: true)
    check(!x.me1 && x.me2 && !x.me2FollowsAfter, "Only ME 2 on ME 1: only ME 2, which goes on its own")
    x = r(.me2Only, .me2, follow: true)
    check(!x.me1 && x.me2 && !x.me2FollowsAfter, "Only ME 2 on ME 2: ME 2")
    x = SwitchRoute.both(.me1Only)
    check(x.me1 && !x.me2, "CUT both with an Only ME 1 input: ME 1 only")
    x = SwitchRoute.both(.me2Only)
    check(!x.me1 && x.me2, "CUT both with an Only ME 2 input: ME 2 only")
    x = SwitchRoute.both(.normal)
    check(x.me1 && x.me2 && x.me2FollowsAfter, "CUT both with a Normal input: both, ME 2 follows")
}

// MEPanel from a project saved before the ME 2 stinger existed: still opens, stinger = ME 1's
do {
    let old = #"{"name":"Stream","programID":"6B1C4A5E-2D7F-4E61-9C3A-48F1D2B7A901","overlayIDs":[null,null,null,null],"overlayOn":[false,true,false,false],"overlaySettings":[],"ftbOn":false,"transition":{"type":"merge","durationMs":800},"follow":false,"transitioning":true,"audioBus":2}"#
    let p = try? JSONDecoder().decode(MEPanel.self, from: old.data(using: .utf8)!)
    check(p != nil, "old ME 2 panel (no stinger) decodes")
    check(p?.name == "Stream" && p?.follow == false && p?.audioBus == 2 && p?.transition.type == .merge, "old ME 2 panel keeps its fields")
    check(p?.overlayOn == [false, true, false, false] && p?.overlaySettings.count == MEPanel.overlayCount, "old ME 2 panel: overlays, settings filled up to 4")
    check(p?.stinger.inputID == nil && p?.transitioning == false, "old ME 2 panel: no own stinger, not transitioning after opening")
    var n = MEPanel()
    n.stinger = StingerConfig(inputID: UUID(), cutPointMs: 1200)
    let back = try? JSONDecoder().decode(MEPanel.self, from: JSONEncoder().encode(n))
    check(back?.stinger == n.stinger, "ME 2 stinger survives save / open")
}

// ME 2's audio bus changing while sound plays: the old bus fades out and the new one fades in, in one block
do {
    var r = ME2BusRamp.plan(lastBus: 1, lastGain: 0.8, bus: 2, target: 0.8)
    check(r.fadeOut?.bus == 1 && r.fadeOut?.from == 0.8, "bus change: old bus fades out from its level")
    check(r.fadeIn?.bus == 2 && r.fadeIn?.from == 0 && r.fadeIn?.to == 0.8, "bus change: new bus fades in from 0")
    r = ME2BusRamp.plan(lastBus: 1, lastGain: 0.8, bus: -1, target: 0)
    check(r.fadeOut?.bus == 1 && r.fadeIn == nil, "bus set to none: old bus fades out")
    r = ME2BusRamp.plan(lastBus: 1, lastGain: 0.5, bus: 1, target: 0.8)
    check(r.fadeOut == nil && r.fadeIn?.from == 0.5 && r.fadeIn?.to == 0.8, "same bus: plain ramp")
    r = ME2BusRamp.plan(lastBus: -1, lastGain: 0, bus: 2, target: 0)
    check(r.fadeOut == nil && r.fadeIn == nil, "silent: nothing to mix")
}

// The incoming input is removed: Program stays (it ended black), for AUTO, T-bar and stinger
do {
    var m = bank()
    _ = m.startAuto(.fade, seconds: 1, now: 10)
    _ = m.advance(now: 10.5, frameDuration: frame)
    m.forget(camB)
    let r = m.advance(now: 12, frameDuration: frame)
    check(m.programID == camA && m.previewID == nil && !m.transitionActive && r.t == 0, "input removed during AUTO: Program stays")
    m = bank(); m.transitionActive = true; m.manualT = 0.6
    m.forget(camB)
    check(m.manualT == nil && !m.transitionActive && m.programID == camA, "input removed during the T-bar: the mix ends, Program stays")
    m = bank(); m.stinger = StingerState(slot: 1, id: sting, start: 10, cutMs: 500)
    m.forget(camB)
    var cut = false
    _ = m.advance(now: 11, frameDuration: frame, stingerCut: &cut)
    check(cut && m.stinger?.cutDone == true && m.programID == camA, "input removed before the stinger's cut: Program stays, the stinger plays on")
    m = bank(); _ = m.startAuto(.fade, seconds: 1, now: 10); m.previewID = nil          // Preview emptied by "never on air"
    let e = m.advance(now: 12, frameDuration: frame)
    check(m.programID == camA && e.completed, "Preview emptied during AUTO: Program stays, the transition is over")
}

// A T-bar that jitters at an end never touches a running AUTO or stinger; a real move takes over
do {
    var m = bank()
    check(!m.ignoresTBar(0.005) && !m.ignoresTBar(0.5), "nothing runs: the T-bar works from its first step")
    _ = m.startAuto(.fade, seconds: 1, now: 10)
    check(m.ignoresTBar(0) && m.ignoresTBar(0.008) && m.ignoresTBar(0.996) && m.ignoresTBar(1), "AUTO runs: jitter at both ends is ignored")
    check(!m.ignoresTBar(0.1) && !m.ignoresTBar(0.5), "AUTO runs: a T-bar that is moved takes over")
    m = bank(); m.transitionActive = true; m.manualT = 0.9
    check(!m.ignoresTBar(1) && !m.ignoresTBar(0), "a mix by hand can always be finished or taken back")
    m = bank(); m.stinger = StingerState(slot: 1, id: sting, start: 10, cutMs: 500)
    check(m.ignoresTBar(0.01) && m.mixing, "stinger runs: jitter is ignored, Preview is coming in")
    m.stinger?.cutDone = true
    check(!m.mixing, "after the stinger's cut Preview is free")
}

// Backup inputs: back to the original by itself, only while nobody switched in between
do {
    let b = UUID(), c = UUID()
    var f = FailoverTrail()
    func lose(_ id: UUID, _ to: UUID) { f.signal(id, good: false); f.failed(id, to: to); f.programChanged(to: to) }
    func back() -> UUID? { guard let t = f.target else { return nil }; f.returned(to: t); f.programChanged(to: t); return t }
    lose(camA, b)
    check(f.target == nil && f.now == b, "backup on air, no signal yet: stays")
    f.signal(camA, good: true)
    check(back() == camA && f.target == nil, "signal back: returns to the original")
    f = FailoverTrail(); lose(camA, b)
    f.programChanged(to: c); f.programChanged(to: b); f.signal(camA, good: true)
    check(f.target == nil, "the operator left the backup and came back to it: it stays")
    f = FailoverTrail(); lose(camA, b); lose(b, c)
    f.signal(b, good: true)
    check(back() == b, "both failed, the backup returns first: back to the backup")
    f.signal(camA, good: true)
    check(back() == camA, "… then to the original")
    f = FailoverTrail(); lose(camA, b); lose(b, c)
    f.signal(camA, good: true)
    check(back() == camA, "both failed, the original returns first: straight to it")
    f.signal(b, good: true)
    check(f.target == nil, "… and the backup's return changes nothing")
    f = FailoverTrail(); lose(camA, b); f.signal(camA, good: true); f.signal(camA, good: false)
    check(f.target == nil, "signal back and lost again before the return: stays on the backup")
    f = FailoverTrail(); lose(camA, b); f.forget(camA); f.signal(camA, good: true)
    check(f.target == nil, "original removed: stays")
    f = FailoverTrail(); lose(camA, b); f.staysAway(camA); f.signal(camA, good: true)
    check(f.target == nil, "original without automatic return: stays")
    f = FailoverTrail(); lose(camA, b); f.signal(b, good: false); f.staysAway(b); f.signal(camA, good: true)
    check(back() == camA, "the backup (no automatic return) blips: the original still returns")
    f = FailoverTrail(); lose(camA, b); f.forget(b); f.signal(camA, good: true)
    check(f.target == nil, "the backup on Program is removed: nothing goes back")
    f = FailoverTrail(); lose(camA, b); lose(b, camA)
    check(f.left.isEmpty, "each is the other's backup: no going back and forth")
}

do {   // a title cut in over the picture before it
    var m = bank(); m.cut(over: 10.5)
    check(m.programID == camB && m.previewID == camA && m.under?.id == camA, "CUT over: Program and Preview as always, the old picture below")
    check(m.isOnAir(camA) && m.isOnAir(camB) && m.visibleIDs().contains(camA), "... it counts as on air and keeps decoding")
    check(m.airWeights(t: 0)[camA] == nil && near(m.airWeights(t: 0)[camB] ?? 0, 1), "... its sound is cut at once")
    check(near(m.under!.alpha(10.5), 1) && near(m.under!.alpha(10.625), 0.5) && near(m.under!.alpha(11), 0), "... full until the title covers it, then it fades")
    _ = m.advance(now: 10.7, frameDuration: frame); check(m.under != nil, "... still there while it fades")
    _ = m.advance(now: 10.75, frameDuration: frame); check(m.under == nil && !m.isOnAir(camA), "... then gone")
    m = bank(); m.cut(over: 10.5); m.cut(); check(m.under == nil && m.programID == camA, "a plain CUT back: nothing below")
    m = bank(); m.cutDirect(camB, over: 10.5); check(m.under?.id == camA && m.previewID == camB, "direct cut: the same")
    m.cutDirect(logo); check(m.under == nil, "... and the next cut ends it")
    m = bank(); m.programID = nil; m.cut(over: 10.5); check(m.under == nil, "nothing on Program: nothing below")
    m = bank(); m.cutDirect(camA, over: 10.5); check(m.under == nil, "the same input again: nothing below")
    m = bank(); m.cut(over: 10.5); m.forget(camA); check(m.under == nil && m.programID == camB, "the picture below is removed: the title stays")
    m = bank(); m.cut(over: 12); check(m.startAuto(.fade, seconds: 1, now: 10), "AUTO while it comes in starts")
    _ = m.advance(now: 10.5, frameDuration: frame); check(m.under != nil, "... and the picture stays below (no dip to black)")
    _ = m.advance(now: 11.1, frameDuration: frame); check(m.programID == camA && m.under == nil, "... until the AUTO ends")
    m = bank(); m.cut(over: 12); m.previewID = logo; m.stinger = StingerState(slot: 1, id: sting, start: 10, cutMs: 500)
    _ = m.advance(now: 10.6, frameDuration: frame); check(m.programID == logo && m.under == nil, "a stinger's cut ends it")
}

if failures > 0 { print("mixeffects: \(failures) failed"); exit(1) }
print("mixeffects: all checks passed")
