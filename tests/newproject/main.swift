// Standalone check of the New Project choices (bash tests/newproject/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
func kinds(_ l: BottomLayout) -> [ModuleKind] { l.modules.map(\.kind) }

// layout: ticked tools are added after what is there, unticked tools removed, other modules (mixer, scoreboard) kept
var base = BottomLayout.standard
base.add(.scoreboard)
base.add(.replay)
var c = NewProjectChoices(formatID: "1080p25")
c.modules = [.videoCue, .ptz]
check(kinds(c.layout(from: base)) == [.audioMixer, .scoreboard, .ptz, .videoCue], "layout: \(kinds(c.layout(from: base)))")
c.modules = []
check(kinds(c.layout(from: base)) == [.audioMixer, .scoreboard], "nothing ticked removes only tool modules")

// apply + current round trip; the modules layout is only ever turned on
let d = UserDefaults(suiteName: "hongmix-newproject-test")!
d.removePersistentDomain(forName: "hongmix-newproject-test")
d.set(true, forKey: NewProjectChoices.backstageKey)
c = NewProjectChoices(formatID: "1080p50")
c.toolsMenu = true; c.safetyNet = false; c.prompterNeverOnAir = true; c.hyperdeck = true
c.apply(d)
check(!d.bool(forKey: NewProjectChoices.modulesLayoutKey), "no tools ticked: modules layout stays off")
check(d.bool(forKey: NewProjectChoices.backstageKey), "safety net off leaves Backstage on")
c.modules = [.replay]; c.safetyNet = true
c.apply(d)
check(d.bool(forKey: NewProjectChoices.modulesLayoutKey) && d.bool(forKey: NewProjectChoices.resumeKey), "tool ticked: modules on, resume on")
var l = BottomLayout.standard; l.add(.replay); l.add(.scoreboard)
let back = NewProjectChoices.current(formatID: "1080p50", layout: l, modulesOn: true, me2: true, d)
check(back.modules == [.replay] && back.toolsMenu && back.safetyNet && back.prompterNeverOnAir && !back.remoteGuests
      && back.hyperdeck && !back.videohub && back.me2,
      "current reads back: \(back)")
check(NewProjectChoices.current(formatID: "x", layout: l, modulesOn: false, d).modules.isEmpty, "modules layout off: no tools ticked")

// file name
c.name = "  Dienst 22/12: avond "
check(c.fileName == "Dienst 22-12- avond.bmix", "file name: \(c.fileName ?? "nil")")
c.name = "   "
check(c.fileName == nil, "empty name: default file name")

d.removePersistentDomain(forName: "hongmix-newproject-test")
if failures == 0 { print("newproject: all tests passed") } else { print("newproject: \(failures) failed"); exit(1) }
