// Standalone check of the MultiLayout logic (bash tests/multilayout/run.sh).
import Foundation
/// The app's L() (Localization.swift) is not part of this standalone test; starter scene names stay Korean.
func L(_ s: String) -> String { s }

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
func near(_ a: MLRect?, _ b: MLRect, _ msg: String) {
    guard let a else { check(false, "\(msg): no box"); return }
    let ok = abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 && abs(a.w - b.w) < 1e-9 && abs(a.h - b.h) < 1e-9
    check(ok, "\(msg): \(a) ≠ \(b)")
}

let full = MLRect(x: 0, y: 0, w: 1, h: 1), left = MLRect(x: 0, y: 0, w: 0.5, h: 1)
func scene(_ name: String, _ rects: [MLRect], seconds: Double = 0.5, appear: MLAppear = .fly) -> MLScene {
    var s = MLScene(name: name)
    for (k, r) in rects.enumerated() { s.boxes[k] = MLSceneBox(visible: true, rect: r) }
    s.seconds = seconds; s.appear = appear
    return s
}

// A box that is in both scenes moves to its new place, easing in and out
var set = MultiLayoutSettings()
set.scenes = [scene("A", [full]), scene("B", [left])]
var p = MLPlayer(settings: set)
p.take(scene: 0, at: 0)
near(p.frames(at: 0).first { $0.box == 0 }?.rect, full, "first scene shows at once")
p.take(scene: 1, at: 10)
near(p.frames(at: 10.25).first { $0.box == 0 }?.rect, MLRect(x: 0, y: 0, w: 0.75, h: 1), "halfway in time = halfway in place")
near(p.frames(at: 10.125).first { $0.box == 0 }?.rect, MLRect(x: 0, y: 0, w: 1 - 0.5 * 0.0625, h: 1), "ease-in: a quarter of the time = 1/16 of the way")
near(p.frames(at: 11).first { $0.box == 0 }?.rect, left, "arrived")

// A box that comes in flies from the nearest edge; one that goes flies out over the same edge
let pipBR = MLRect(x: 0.6, y: 0.6, w: 0.3, h: 0.3)       // nearest edge: right (and bottom, right wins ties)
let topBox = MLRect(x: 0.3, y: 0.05, w: 0.4, h: 0.2)      // nearest edge: top
set.scenes = [scene("A", [full]), scene("B", [full, pipBR, topBox])]
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0); p.take(scene: 1, at: 10)
near(p.frames(at: 10).first { $0.box == 1 }?.rect, MLRect(x: 1, y: 0.6, w: 0.3, h: 0.3), "fly in: starts just off the right edge")
near(p.frames(at: 10).first { $0.box == 2 }?.rect, MLRect(x: 0.3, y: -0.2, w: 0.4, h: 0.2), "fly in: starts just above the top")
near(p.frames(at: 10.5).first { $0.box == 1 }?.rect, pipBR, "fly in: lands in its place")
p.take(scene: 0, at: 20)
near(p.frames(at: 20.25).first { $0.box == 1 }?.rect, MLRect(x: 0.8, y: 0.6, w: 0.3, h: 0.3), "fly out: halfway to the right edge")
check(p.frames(at: 21).allSatisfy { $0.box == 0 }, "after flying out the box is gone")

// Grow: from nothing at its centre. Fade: in place, opacity. Cut: there at once.
set.scenes = [scene("A", [full]), scene("G", [full, pipBR], appear: .grow), scene("F", [full, pipBR], appear: .fade), scene("C", [full, pipBR], appear: .cut),
              scene("A fade", [full], appear: .fade), scene("A cut", [full], appear: .cut)]
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0); p.take(scene: 1, at: 10)
near(p.frames(at: 10).first { $0.box == 1 }?.rect, MLRect(x: 0.75, y: 0.75, w: 0, h: 0), "grow: starts as a point at its centre")
near(p.frames(at: 10.25).first { $0.box == 1 }?.rect, MLRect(x: 0.675, y: 0.675, w: 0.15, h: 0.15), "grow: half size halfway")
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0); p.take(scene: 2, at: 10)
let fading = p.frames(at: 10.25).first { $0.box == 1 }
near(fading?.rect, pipBR, "fade: in its place from the start")
check(fading?.opacity == 0.5, "fade: half visible halfway")
p.take(scene: 4, at: 20)
check(p.frames(at: 20.25).first { $0.box == 1 }?.opacity == 0.5, "fade out (the new scene's way): half visible halfway")
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0); p.take(scene: 3, at: 10)
near(p.frames(at: 10).first { $0.box == 1 }?.rect, pipBR, "cut: there at once")
p.take(scene: 5, at: 20)
check(p.frames(at: 20).allSatisfy { $0.box == 0 }, "cut: gone at once")

// Taking another scene during a change starts from where the boxes are now (no jump)
set.scenes = [scene("A", [full]), scene("B", [left]), scene("C", [MLRect(x: 0.5, y: 0, w: 0.5, h: 1)])]
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0); p.take(scene: 1, at: 10); p.take(scene: 2, at: 10.25)
near(p.frames(at: 10.25).first { $0.box == 0 }?.rect, MLRect(x: 0, y: 0, w: 0.75, h: 1), "interrupted: continues from the halfway place")
near(p.frames(at: 10.75).first { $0.box == 0 }?.rect, MLRect(x: 0.5, y: 0, w: 0.5, h: 1), "interrupted: arrives in the new place")

// A box that gets another input crossfades: the old input stays under the new one while it fades in
let cam1 = UUID(), cam2 = UUID(), slides = UUID()
set.boxes[0].inputID = cam1
var s2 = scene("B", [full]); s2.boxes[0].input = slides             // scene B shows the slides in box 1
set.scenes = [scene("A", [full]), s2]
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0)
check(p.frames(at: 0).map(\.input) == [cam1], "the box shows its own input")
p.setInput(cam2, box: 0, at: 5)
let x = p.frames(at: 5.15)
check(x.map(\.input) == [cam1, cam2] && x[0].opacity == 1 && abs(x[1].opacity - 0.5) < 1e-9, "new input fades in over the old (\(x))")
check(p.frames(at: 5.31).map(\.input) == [cam2], "crossfade done: only the new input")
check(p.settings.boxes[0].inputID == cam2, "the box keeps the new input")
p.take(scene: 1, at: 10)
check(p.frames(at: 10.15).map(\.input) == [cam2, slides], "a scene with its own input for a box crossfades to it")
p.take(scene: 0, at: 20)
check(p.frames(at: 21).map(\.input) == [cam2], "back to the box's own input")
set.inputFade = 0
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0); p.setInput(cam2, box: 0, at: 5)
check(p.frames(at: 5).map(\.input) == [cam2], "crossfade 0 = cut")

// Ready-made layouts: a few exact ones, and every one fits on the screen with at most 8 boxes
check(MLPreset.full.rects == [full], "full screen: one box")
let sbs = MLPreset.sideBySide.rects
near(sbs.first, MLRect(x: 0.02, y: 0.265, w: 0.47, h: 0.47), "side by side: left 16:9 box, centred")
near(sbs.last, MLRect(x: 0.51, y: 0.265, w: 0.47, h: 0.47), "side by side: right 16:9 box")
let q = MLPreset.quad.rects
check(q.count == 4, "quad: four boxes")
let gapY: Double = 0.02 * 16 / 9                    // 2 % gap measured in frame heights
let quadH: Double = (1 - 3 * gapY) / 2
near(q[3], MLRect(x: 0.51, y: 1 - gapY - quadH, w: 0.47, h: quadH), "quad: bottom-right box with equal gaps")
for pr in MLPreset.allCases {
    let r = pr.rects
    check(!r.isEmpty && r.count <= MLScene.boxCount, "\(pr): 1…8 boxes")
    check(r.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.x + $0.w <= 1 + 1e-9 && $0.y + $0.h <= 1 + 1e-9 && $0.w > 0 && $0.h > 0 }, "\(pr): on screen")
}
// Applying a layout to a scene places the first boxes and hides the rest; the scene keeps its own choices
var sc = scene("X", [full, full, full, full, full]); sc.boxes[1].input = slides; sc.appear = .grow
sc.apply(MLPreset.sideBySide.rects)
check(sc.boxes.map(\.visible) == [true, true, false, false, false, false, false, false], "two boxes shown, the rest hidden")
check(sc.boxes[1].rect == sbs[1] && sc.boxes[1].input == slides && sc.appear == .grow, "the scene keeps its inputs and animation")

// Saving and opening: a partial (older / hand-edited) MultiLayout still opens, with defaults for the rest
let partialML = #"{"scenes":[{"name":"Talk","boxes":[{"visible":true,"rect":{"x":0,"y":0,"w":0.5,"h":1}}],"appear":"grow"}]}"#.data(using: .utf8)!
let ml = try! JSONDecoder().decode(MultiLayoutSettings.self, from: partialML)
check(ml.scenes.count == 1 && ml.scenes[0].boxes.count == 8, "a scene always has 8 boxes")
check(ml.scenes[0].boxes[0].visible && ml.scenes[0].boxes[0].rect == left && !ml.scenes[0].boxes[1].visible, "given boxes kept, the rest hidden")
check(ml.scenes[0].appear == .grow && ml.scenes[0].seconds == 0.5, "animation kept, default length")
check(ml.boxes.count == 8 && ml.boxes[0].zoom == 1 && ml.boxes[0].fill && ml.inputFade == 0.3 && ml.scene == 0, "box looks and crossfade default")
check(ml.background.kind == .color && ml.foregroundPath.isEmpty, "no background picture or foreground by default")
let unknown = #"{"scenes":[{"name":"X","appear":"spin"}],"inputFade":"fast"}"#.data(using: .utf8)!
let mlu = try! JSONDecoder().decode(MultiLayoutSettings.self, from: unknown)
check(mlu.scenes[0].appear == .fly && mlu.inputFade == 0.3, "unknown values fall back instead of losing the layout")
var full8 = MultiLayoutSettings()
full8.boxes[2].inputID = cam1; full8.boxes[2].radius = 24; full8.boxes[2].zoom = 1.5; full8.boxes[2].borderColor = "#FF0000"
var t1 = scene("T", [left, pipBR], seconds: 0.8, appear: .fade); t1.boxes[1].input = slides
full8.scenes = [t1]; full8.scene = 0; full8.inputFade = 0
full8.background = MLBackground(kind: .input, color: "#000000", path: "", inputID: cam2); full8.foregroundPath = "/x/frame.png"
check(try! JSONDecoder().decode(MultiLayoutSettings.self, from: JSONEncoder().encode(full8)) == full8, "everything survives saving")
// The shared library of own layouts
let mine = MLLayout(name: "Interview", rects: [left, pipBR])
check(try! JSONDecoder().decode([MLLayout].self, from: JSONEncoder().encode([mine])) == [mine], "own layouts survive saving")

// Editing while on air: a moved box in the live scene is there at once; another box input crossfades;
// edits to a scene that is not on air change nothing on screen
set = MultiLayoutSettings(); set.boxes[0].inputID = cam1
set.scenes = [scene("A", [full]), scene("B", [left])]
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0)
var edited = p.settings; edited.scenes[0].boxes[0].rect = pipBR
p.edit(edited, at: 5)
near(p.frames(at: 5).first?.rect, pipBR, "moved in the live scene: there at once")
edited.scenes[1].boxes[0].rect = full
p.edit(edited, at: 6)
near(p.frames(at: 6).first?.rect, pipBR, "edit of a scene not on air: nothing changes")
edited.boxes[0].inputID = cam2
p.edit(edited, at: 7)
check(p.frames(at: 7.15).map(\.input) == [cam1, cam2], "box input changed in the settings: crossfade")
edited.boxes[0].radius = 12
p.edit(edited, at: 8)
check(p.settings.boxes[0].radius == 12 && p.frames(at: 8).count == 1, "look changes apply without a transition")

// Going on air from another input: that input's box starts full screen and shrinks to its place;
// the other boxes come in the scene's way (fly from the nearest edge)
set = MultiLayoutSettings(); set.boxes[0].inputID = cam1; set.boxes[1].inputID = cam2
set.scenes = [scene("Talk", [left, pipBR])]
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0)
p.enter(from: cam2, at: 10)
near(p.frames(at: 10).first { $0.box == 1 }?.rect, full, "the input that was on air starts full screen")
near(p.frames(at: 10).first { $0.box == 0 }?.rect, MLRect(x: -0.5, y: 0, w: 0.5, h: 1), "the other box flies in from the left")
near(p.frames(at: 10.5).first { $0.box == 1 }?.rect, pipBR, "and shrinks into its place")
check(p.frames(at: 10.5).map(\.box).sorted() == [0, 1], "all boxes in place")
// With AUTO the animation takes the transition's time instead of the scene's (here 2 s instead of 0.5 s)
p.enter(from: cam2, at: 40, seconds: 2)
check(p.frames(at: 40.5).first { $0.box == 1 }.map { abs($0.rect.w - pipBR.w) > 0.05 } == true, "AUTO: still moving after the scene's 0.5 s")
near(p.frames(at: 42).first { $0.box == 1 }?.rect, pipBR, "AUTO: in place after the transition's 2 s")
p.take(scene: 0, at: 50)
p.enter(from: slides, at: 20)                       // an input that is in no box: every box comes in
near(p.frames(at: 20).first { $0.box == 1 }?.rect, MLRect(x: 1, y: 0.6, w: 0.3, h: 0.3), "no box had it: all come in")
check(!set.animateOnAir && !(try! JSONDecoder().decode(MultiLayoutSettings.self, from: Data("{}".utf8))).animateOnAir, "off by default (CUT stays instant)")

// Leaving air to an input that is in a box: that box grows to full screen (on top), the others go;
// then the switcher cuts. Coming back later starts from the real scene again.
set = MultiLayoutSettings(); set.boxes[0].inputID = cam1; set.boxes[1].inputID = cam2
set.scenes = [scene("Talk", [left, pipBR])]
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0)
check(p.exit(to: cam2, at: 10) == 0.5, "exit takes the scene's time")
near(p.frames(at: 10.5).first { $0.box == 1 }?.rect, full, "the chosen input's box ends full screen")
check(p.frames(at: 10.5).map(\.box) == [1], "the other boxes are gone")
check(p.frames(at: 10.25).last?.box == 1, "the growing box is drawn on top")
check(p.exit(to: slides, at: 20) == nil, "an input in no box: no exit animation")
p.enter(from: cam2, at: 30)
near(p.frames(at: 30.5).first { $0.box == 1 }?.rect, pipBR, "back on air: the real scene again")
check(p.settings.scene == 0, "the live scene stays the same")
p.restoreLive(at: 31)
check(p.exit(to: cam2, at: 32, seconds: 3) == 3, "exit with AUTO takes the transition's time")
check(p.frames(at: 33).first { $0.box == 1 }.map { abs($0.rect.w - 1) > 0.05 } == true, "AUTO exit: still growing after 1 s")
near(p.frames(at: 35).first { $0.box == 1 }?.rect, full, "AUTO exit: full screen after the transition's 3 s")

// A switch that does not happen after all (or the MultiLayout leaving Program): back to the live scene at once
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0)
_ = p.exit(to: cam2, at: 10)
p.restoreLive(at: 10.2)
check(p.frames(at: 10.2).map(\.box).sorted() == [0, 1], "restored: every box of the live scene")
near(p.frames(at: 10.2).first { $0.box == 1 }?.rect, pipBR, "restored: in its place at once")

// While growing to full screen (and coming back from it) a box drops its look, so the cut to the plain input doesn't jump
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0)
check(p.frames(at: 1).allSatisfy { $0.plain == 0 }, "normally a box has its full look")
_ = p.exit(to: cam2, at: 10)
check(p.frames(at: 10.25).last?.plain == 0.5 && p.frames(at: 10.5).last?.plain == 1, "exit: the look fades out as the box grows")
p.enter(from: cam2, at: 20)
check(p.frames(at: 20).first { $0.box == 1 }?.plain == 1 && p.frames(at: 20.5).first { $0.box == 1 }?.plain == 0, "enter: the look comes back as it shrinks")

// A related input (a virtual copy, or a set that has the box's camera as a layer): no box shows it, but the box
// with its relative grows / shrinks and crossfades to it, so the cut at the end doesn't jump
let studioSet = UUID()
p = MLPlayer(settings: set)
p.take(scene: 0, at: 0)
check(p.exit(to: studioSet, at: 10) == nil, "unrelated and in no box: no exit animation")
check(p.exit(to: studioSet, at: 10, related: [cam2]) == 0.5, "related: the box of its relative grows")
near(p.frames(at: 10.5).first { $0.box == 1 }?.rect, full, "related exit: full screen at the end")
check(p.frames(at: 10.5).map(\.input) == [studioSet], "related exit: ends showing the input switched to")
check(p.frames(at: 10.25).filter { $0.box == 1 }.map(\.input) == [cam2, studioSet], "related exit: crossfades from the box's input")
p.enter(from: studioSet, at: 20, related: [cam2])
near(p.frames(at: 20).first { $0.box == 1 }?.rect, full, "related enter: its relative's box starts full screen")
check(p.frames(at: 20).contains { $0.box == 1 && $0.input == studioSet }, "related enter: starts showing the input that was on air")
check(p.frames(at: 20.5).filter { $0.box == 1 }.map(\.input) == [cam2], "related enter: ends on the box's own input")
p.enter(from: cam2, at: 30, related: [cam1])
check(p.frames(at: 30).filter { $0.box == 0 }.allSatisfy { $0.rect.x < 0 }, "an exact box wins over a related one")
p.take(scene: 0, at: 40)
check(p.frames(at: 40.1).filter { $0.box == 1 }.map(\.input) == [cam2], "a scene take ends the crossfade")

// A project whose scene list was empty: the first scene added goes on air
var none = MultiLayoutSettings(); none.boxes[0].inputID = cam1
p = MLPlayer(settings: none)
p.take(scene: 0, at: 0)
none.scenes = [scene("New", [full])]
p.edit(none, at: 1)
check(p.frames(at: 1).map(\.input) == [cam1], "first scene shows")


// Drop target: the visible box under the point, the top one when boxes overlap (2.4.3)
var dz = MLScene(name: "drop")
dz.apply(MLPreset.quad.rects)
check(dz.box(atX: 0.75, y: 0.75) == 3 && dz.box(atX: 0.25, y: 0.25) == 0 && dz.box(atX: 0.75, y: 0.2) == 1, "quad: the box under the point")
dz.boxes[5].visible = true; dz.boxes[5].rect = MLRect(x: 0.6, y: 0.6, w: 0.2, h: 0.2)
check(dz.box(atX: 0.7, y: 0.7) == 5, "overlap: the top box")
dz.boxes[3].visible = false
check(dz.box(atX: 0.9, y: 0.95) == nil, "hidden box takes no drop")
// LayerFit (engine compose + editor preview): where the box's edge lands in the source, as the shader samples it
// (fitMode 0: p = (uv - 0.5 - pan / 2) / zoom + 0.5, then letterboxed by fx / fy)
func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
func srcX(_ uv: Double, _ f: (zoom: Double, panX: Double, panY: Double), fx: Double) -> Double { ((uv - 0.5 - f.panX / 2) / f.zoom) / fx + 0.5 }
func srcY(_ uv: Double, _ f: (zoom: Double, panX: Double, panY: Double), fy: Double) -> Double { ((uv - 0.5 + f.panY / 2) / f.zoom) / fy + 0.5 }
let cam = 16.0 / 9, tall = 9.0 / 16
var g = LayerFit.place(sourceAspect: cam, boxAspect: tall, cropL: 0, cropT: 0, cropR: 0, cropB: 0, fill: true)
check(close(srcX(0.5, g, fx: 1), 0.5) && close(srcX(1, g, fx: 1) - srcX(0, g, fx: 1), tall / cam), "fill: portrait box shows the centre 9/16 × 9/16")
g = LayerFit.place(sourceAspect: cam, boxAspect: tall, cropL: 0, cropT: 0, cropR: 0, cropB: 0, fill: true, fillPanX: 1)
check(close(srcX(1, g, fx: 1), 1), "fill pan +1: box's right edge = picture's right edge (\(srcX(1, g, fx: 1)))")
g = LayerFit.place(sourceAspect: cam, boxAspect: tall, cropL: 0, cropT: 0, cropR: 0, cropB: 0, fill: true, fillPanX: -1)
check(close(srcX(0, g, fx: 1), 0), "fill pan -1: box's left edge = picture's left edge")
g = LayerFit.place(sourceAspect: cam, boxAspect: 32.0 / 9, cropL: 0, cropT: 0, cropR: 0, cropB: 0, fill: true, fillPanY: 1)
check(close(srcY(1, g, fy: 1), 1) && close(srcY(0, g, fy: 1), 0.5), "fill pan Y +1 in a wide box: the bottom half")
let a0 = LayerFit.place(sourceAspect: cam, boxAspect: tall, cropL: 0.1, cropT: 0, cropR: 0, cropB: 0, fill: false)
let a1 = LayerFit.place(sourceAspect: cam, boxAspect: tall, cropL: 0.1, cropT: 0, cropR: 0, cropB: 0, fill: false, fillPanX: 1)
check(a0 == a1, "fit: pan changes nothing (nothing sticks out)")

// PR #81 follow-up: a box from an older project keeps its pan out of Fill (panFill off); new boxes have it on
do {
    let old = try! JSONDecoder().decode(MLBox.self, from: Data(#"{"fill":true,"zoom":1.5,"panX":0.4,"panY":0}"#.utf8))
    check(!old.panFill && old.panX == 0.4, "older box: panFill off, pan kept")
    check(MLBox().panFill, "new box: panFill on")
    var b = MLBox(); b.panFill = false
    let back = try! JSONDecoder().decode(MLBox.self, from: try! JSONEncoder().encode(b))
    check(!back.panFill, "panFill is saved")
}

// On take: a box change of a MultiLayout on air waits for the next take
do {
    let cam = UUID(), gfx = UUID()
    var h = MLHeldBoxes()
    check(h.isEmpty, "nothing waiting at first")
    h.set(cam, box: 1, current: nil)
    check(!h.isEmpty && h.wanted(box: 1, current: nil) == cam, "box 2 waits for the camera")
    check(h.wanted(box: 0, current: gfx) == gfx, "other boxes keep what they show")
    h.set(gfx, box: 1, current: nil)
    check(h.count == 1 && h.wanted(box: 1, current: nil) == gfx, "a second change to the same box replaces the first")
    h.set(nil, box: 1, current: nil)
    check(h.isEmpty, "choosing what the box already shows on air: nothing waits")
    h.set(nil, box: 3, current: cam)
    check(h.wanted(box: 3, current: cam) == nil && h.count == 1, "emptying a box can wait too")
    var applied: [(Int, UUID?)] = []
    h.apply { applied.append(($0, $1)) }
    check(h.isEmpty && applied.count == 1 && applied[0].0 == 3 && applied[0].1 == nil, "apply hands every waiting box over, then nothing waits")
}

// A scene can pick its own input for a box: the menus must show and change that one
do {
    let shared = UUID(), own = UUID(), other = UUID()
    var m = MultiLayoutSettings()
    m.scenes = [MLScene(name: "A"), MLScene(name: "B")]
    m.scene = 1
    m.boxes[0].inputID = shared
    m.scenes[1].boxes[0].input = own
    check(m.shownInput(box: 0) == own, "live scene's own input is what box 1 shows")
    m.put(other, box: 0)
    check(m.scenes[1].boxes[0].input == other && m.boxes[0].inputID == shared, "changing it changes the scene's own input, not the shared one")
    m.put(other, box: 1)
    check(m.boxes[1].inputID == other && m.scenes[1].boxes[1].input == nil, "a box without its own scene input: the shared input changes")
    m.scene = 5
    check(m.shownInput(box: 1) == other, "scene index out of range: the shared input")
}

// "Empty" on a box whose live scene has its own input: clearing it would show the shared input instead (another
// source on air), so it is refused; with no shared input it empties
do {
    let shared = UUID(), own = UUID()
    var m = MultiLayoutSettings()
    m.scenes = [MLScene(name: "A")]
    m.scene = 0
    m.boxes[2].inputID = shared
    m.scenes[0].boxes[2].input = own
    check(!m.canEmpty(box: 2), "own scene input over a shared input: cannot empty")
    let before = m
    check(!m.put(nil, box: 2) && m == before, "a refused empty changes nothing")
    check(m.put(shared, box: 2) && m.scenes[0].boxes[2].input == shared, "another input is fine")
    m.boxes[3].inputID = nil
    m.scenes[0].boxes[3].input = own
    check(m.canEmpty(box: 3) && m.put(nil, box: 3) && m.shownInput(box: 3) == nil, "own input, no shared input: empties")
    m.boxes[4].inputID = shared
    check(m.canEmpty(box: 4) && m.put(nil, box: 4) && m.boxes[4].inputID == nil, "shared input only: empties")
    check(!m.put(own, box: 8) && !m.canEmpty(box: -1) && m.shownInput(box: 9) == nil, "box out of range: nothing")
}

// Right-click on the Preview picture: the box under the pointer, letterboxing undone
do {
    var sc = MLScene(name: "quad")
    sc.boxes[0] = MLSceneBox(visible: true, rect: MLRect(x: 0, y: 0, w: 0.5, h: 0.5))
    sc.boxes[1] = MLSceneBox(visible: true, rect: MLRect(x: 0.5, y: 0, w: 0.5, h: 0.5))
    sc.boxes[2] = MLSceneBox(visible: true, rect: MLRect(x: 0, y: 0.5, w: 0.5, h: 0.5))
    sc.boxes[3] = MLSceneBox(visible: true, rect: MLRect(x: 0.5, y: 0.5, w: 0.5, h: 0.5))
    sc.boxes[4] = MLSceneBox(visible: true, rect: MLRect(x: 0.4, y: 0.4, w: 0.2, h: 0.2))   // on top in the middle
    // 16:9 canvas in a 16:9 monitor (320×180 points)
    check(MLPick.box(sc, x: 40, y: 40, viewW: 320, viewH: 180, frameW: 1920, frameH: 1080) == 0, "16:9: top-left box")
    check(MLPick.box(sc, x: 300, y: 170, viewW: 320, viewH: 180, frameW: 1920, frameH: 1080) == 3, "16:9: bottom-right box")
    check(MLPick.box(sc, x: 160, y: 90, viewW: 320, viewH: 180, frameW: 1920, frameH: 1080) == 4, "overlapping boxes: the top one")
    // 9:16 canvas pillarboxed in the 16:9 monitor: the picture is 101.25 points wide in the middle
    check(MLPick.box(sc, x: 40, y: 40, viewW: 320, viewH: 180, frameW: 1080, frameH: 1920) == nil, "9:16: the black bar is no box")
    check(MLPick.box(sc, x: 200, y: 20, viewW: 320, viewH: 180, frameW: 1080, frameH: 1920) == 1, "9:16: right half of the picture = box 2")
    check(MLPick.box(sc, x: 120, y: 170, viewW: 320, viewH: 180, frameW: 1080, frameH: 1920) == 2, "9:16: bottom-left of the picture = box 3")
    // x=175 is 0.55 of the view (inside the middle box 5) but 0.65 of the picture (box 4): the bars must be undone
    check(MLPick.box(sc, x: 175, y: 90, viewW: 320, viewH: 180, frameW: 1080, frameH: 1920) == 3, "9:16: pointer maps into the picture, not the view")
    // 4:3 canvas pillarboxed
    check(MLPick.box(sc, x: 290, y: 90, viewW: 320, viewH: 180, frameW: 640, frameH: 480) == nil, "4:3: right bar")
    check(MLPick.box(sc, x: 279, y: 170, viewW: 320, viewH: 180, frameW: 640, frameH: 480) == 3, "4:3: inside the picture's right edge")
    // a wider-than-monitor view (letterbox top / bottom)
    check(MLPick.box(sc, x: 200, y: 10, viewW: 320, viewH: 240, frameW: 1920, frameH: 1080) == nil && MLPick.box(sc, x: 40, y: 40, viewW: 320, viewH: 240, frameW: 1920, frameH: 1080) == 0, "letterbox: top bar, then the picture")
    check(MLPick.box(nil, x: 1, y: 1, viewW: 320, viewH: 180, frameW: 1920, frameH: 1080) == nil, "no scene: no box")
    check(MLPick.box(sc, x: 1, y: 1, viewW: 0, viewH: 0, frameW: 1920, frameH: 1080) == nil, "zero-size view: no box")
    var hidden = sc; hidden.boxes[0].visible = false
    check(MLPick.box(hidden, x: 40, y: 40, viewW: 320, viewH: 180, frameW: 1920, frameH: 1080) == nil, "hidden box: not picked")
}

if failures == 0 { print("multilayout: all checks passed") } else { print("multilayout: \(failures) failed"); exit(1) }
