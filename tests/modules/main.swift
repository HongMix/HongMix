// Standalone check of the module layout (bash tests/modules/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
let dv = BottomRowWidths.divider
typealias C = BottomRowWidths.Column
let vc = C(want: 320, min: 250), ptz = C(want: 260, min: 220), mix = C(want: 400, min: 340, last: true)

// wide window: modules and mixer get what they want, inputs the rest
var w = BottomRowWidths.solve(total: 2000, inputsMin: 300, modules: [vc, ptz, mix])
check(near(w.inputs, 2000 - 320 - 260 - 400 - 3 * dv) && w.modules == [320, 260, 400] && w.contentWidth == 2000,
      "wide: inputs take the rest")

// narrower: inputs shrink to their minimum first, then the modules evenly (each down to its minimum)
w = BottomRowWidths.solve(total: 1200, inputsMin: 300, modules: [vc, ptz, mix])
check(near(w.inputs, 300) && near(w.modules[1], 220) && near(w.modules[0], 1200 - 21 - 400 - 300 - 220) && w.modules[2] == 400,
      "modules shrink, mixer keeps its width: \(w)")

// then the mixer shrinks, last
w = BottomRowWidths.solve(total: 1150, inputsMin: 300, modules: [vc, ptz, mix])
check(Array(w.modules.prefix(2)) == [250, 220] && near(w.modules[2], 1150 - 21 - 300 - 470) && w.contentWidth == 1150,
      "mixer shrinks last: \(w)")

// too narrow for all minimums: scrolls
w = BottomRowWidths.solve(total: 900, inputsMin: 300, modules: [vc, ptz, mix])
check(w.inputs == 300 && w.modules == [250, 220, 340] && near(w.contentWidth, 300 + 470 + 340 + 21), "scrolls: \(w)")

// the mixer may sit anywhere in the row: it still shrinks last
w = BottomRowWidths.solve(total: 1150, inputsMin: 300, modules: [mix, vc, ptz])
check(Array(w.modules.suffix(2)) == [250, 220] && near(w.modules[0], 1150 - 21 - 300 - 470), "mixer first, still last to shrink: \(w)")

// only the mixer: as before modules existed (inputs | mixer)
w = BottomRowWidths.solve(total: 1500, inputsMin: 300, modules: [mix])
check(near(w.inputs, 1500 - 400 - dv) && w.modules == [400], "only the mixer")
w = BottomRowWidths.solve(total: 1500, inputsMin: 300, modules: [])
check(w.inputs == 1500 && w.modules.isEmpty, "nothing: inputs full width")

// inputs docked left: fixed width, the rest is empty room
w = BottomRowWidths.solve(total: 1500, inputsMin: 290, modules: [vc, mix], inputsFixed: 290)
check(w.inputs == 290 && w.modules == [320, 400] && w.contentWidth == 1500, "docked inputs keep their width")

// layout model
check(BottomLayout.standard.modules.map(\.kind) == [.audioMixer] && BottomLayout.standard.modules[0].auto, "standard: the mixer, automatic width")
var l = BottomLayout.standard
l.add(.videoCue); l.add(.videoCue); l.add(.ptz); l.add(.ptz); l.add(.audioMixer)
check(l.modules.map(\.kind) == [.audioMixer, .videoCue, .ptz, .ptz], "Video Cue and mixer once, PTZ several")
check(l.modules[1].width == ModuleKind.videoCue.defaultWidth && !l.modules[1].auto, "default width")
let ptz2 = l.modules[3].id
l.move(ptz2, by: 1); check(l.modules[3].id == ptz2, "move out of range does nothing")
l.move(ptz2, by: -1); check(l.modules[2].id == ptz2, "move left")
l.remove(ptz2); check(l.modules.count == 3 && l.canAdd(.ptz) && !l.canAdd(.videoCue), "remove")
l.update(l.mixer!.id) { $0.width = 444; $0.auto = false }
let mixerAt = l.modules.firstIndex { $0.kind == .audioMixer }!
l.toggle(.audioMixer); check(l.mixer == nil, "toggle hides the mixer")
l.toggle(.audioMixer)
check(l.modules.firstIndex { $0.kind == .audioMixer } == mixerAt && l.mixer?.width == 444, "back in its place, at its width")

// coding: round trip, unknown kinds from newer builds, too narrow widths
let data = try! JSONEncoder().encode(l)
check(try! JSONDecoder().decode(BottomLayout.self, from: data) == l, "round trip")

// saving while the mixer is popped out into its window keeps it in the row, at its place
do {
    var p = BottomLayout.standard
    p.add(.videoCue)
    p.move(p.modules[1].id, by: -1)                 // [videoCue, mixer]
    p.toggle(.audioMixer)                           // popped out: [videoCue]
    let saved = try! JSONDecoder().decode(BottomLayout.self, from: JSONEncoder().encode(p.forSaving(mixerPoppedOut: true)))
    check(saved.modules.map(\.kind) == [.videoCue, .audioMixer], "popped-out mixer saved in its place: \(saved.modules.map(\.kind))")
    check(p.forSaving(mixerPoppedOut: false).modules.map(\.kind) == [.videoCue], "closed mixer (not popped out) stays closed")
    check(p.modules.map(\.kind) == [.videoCue], "saving doesn't change the live layout")
}
let future = #"{"v":2,"modules":[{"kind":"hologram","width":300},{"kind":"videoCue","width":10}]}"#
let f = try! JSONDecoder().decode(BottomLayout.self, from: future.data(using: .utf8)!)
check(f.modules.map(\.kind) == [.videoCue] && f.modules[0].width == ModuleKind.videoCue.minWidth,
      "unknown module skipped, width at least the minimum, a closed mixer stays closed")
// first format (mixer not yet a module): the mixer is added after the modules, with its width when it had one
let first = #"{"modules":[{"kind":"videoCue","width":300}],"mixerWidth":420}"#
let m1 = try! JSONDecoder().decode(BottomLayout.self, from: first.data(using: .utf8)!)
check(m1.modules.map(\.kind) == [.videoCue, .audioMixer] && m1.modules[1].width == 420 && !m1.modules[1].auto, "first format: mixer width kept")
let m2 = try! JSONDecoder().decode(BottomLayout.self, from: #"{"modules":[]}"#.data(using: .utf8)!)
check(m2.modules.map(\.kind) == [.audioMixer] && m2.modules[0].auto, "first format without width: automatic mixer")

// default for new projects
let suite = "hongmix-modules-test-\(getpid())"
let ud = UserDefaults(suiteName: suite)!
check(BottomLayout.savedDefault(ud) == BottomLayout.standard || BottomLayout.savedDefault(ud).modules.map(\.kind) == [.audioMixer],
      "no default: just the mixer")
var withTarget = l; withTarget.modules[0].target = UUID()
withTarget.saveAsDefault(ud)
let back = BottomLayout.savedDefault(ud)
check(back.modules.map(\.kind) == l.modules.map(\.kind) && back.modules.allSatisfy { $0.target == nil },
      "default keeps kinds and widths, not the project's inputs")
ud.removePersistentDomain(forName: suite)

// scoreboard arithmetic
check(ScoreMath.add("7", 3) == "10" && ScoreMath.add("0", -1) == "0" && ScoreMath.add("HOME", 2) == "2" && ScoreMath.add(" 4 ", -1) == "3", "score add")
check(ScoreMath.steps("1,2,3") == [1, 2, 3] && ScoreMath.steps(nil) == [1] && ScoreMath.steps("x,0,-2") == [1] && ScoreMath.steps("1,2,3,4,5").count == 4, "steps")
check(ScoreMath.seconds("10:00") == 600 && ScoreMath.seconds("12") == 720 && ScoreMath.seconds("1:30:00") == 5400
      && ScoreMath.seconds("a:00") == nil && ScoreMath.seconds("") == nil, "clock time")
// 2.6.4: huge API values don't overflow
check(ScoreMath.add("5", Int.max) == String(Int.max) && ScoreMath.add(String(Int.max), 1) == String(Int.max)
      && ScoreMath.add("3", Int.min) == "0", "score add without overflow")
check(ScoreMath.seconds("999999999999999999") == nil && ScoreMath.seconds("99999:00") == 5_999_940, "clock time limits")
var opt = ModuleConfig(kind: .scoreboard); opt.options["steps"] = "1,2,3"
check(try! JSONDecoder().decode(ModuleConfig.self, from: JSONEncoder().encode(opt)).options["steps"] == "1,2,3", "module options saved")

if failures == 0 { print("modules test: PASS") } else { print("modules test: \(failures) FAILED"); exit(1) }
