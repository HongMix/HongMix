import Foundation
// Bottom-bar tool buttons (BarToolsRules): pins always show, used tools only with the option on.
var fails = 0
func check(_ ok: Bool, _ what: String) { if !ok { fails += 1; print("FAIL:", what) } }
typealias R = BarToolsRules

check(R.shown(pins: "", used: "", usedOn: false).isEmpty, "nothing picked: the bar is as before")
check(R.shown(pins: "", used: "ptz,ccu", usedOn: false).isEmpty, "3.0.2 list with the option off stays hidden")
check(R.shown(pins: "", used: "ptz,ccu", usedOn: true) == ["ptz", "ccu"], "3.0.2 list with the option on still shows")
check(R.shown(pins: "hyperdeck", used: "ptz", usedOn: false) == ["hyperdeck"], "a pin shows with the option off")
check(R.shown(pins: "hyperdeck,ptz", used: "ptz,ccu", usedOn: true) == ["hyperdeck", "ptz", "ccu"], "no tool twice, pins first")
check(R.shown(pins: "replay,ptz", used: "scopes", usedOn: true) == ["ptz"], "built-in buttons are never doubled")
check(R.shown(pins: "", used: "videocall,ptz,rundown", usedOn: true) == ["ptz", "videocall"], "used: only the seven, in their own order")
check(R.adding("ptz", to: "") == "ptz" && R.adding("ccu", to: "ptz") == "ptz,ccu", "a new tool goes to the end")
check(R.adding("ptz", to: "ptz,ccu") == "ptz,ccu", "added once")
check(R.adding("multiview", to: "ptz") == "ptz", "built-in tools are not added")
check(R.removing("ptz", from: "ptz,ccu,ptz") == "ccu" && R.removing("x", from: "ptz") == "ptz", "removed everywhere, others stay")
check(R.ids(" ptz, ,ccu,ptz") == ["ptz", "ccu"], "spaces, empty and repeated ids")
check(R.place("replay", pins: "", used: "", usedOn: false) == .fixed, "place: built in")
check(R.place("ptz", pins: "ptz", used: "ptz", usedOn: true) == .pinned, "place: pinned wins over used")
check(R.place("ptz", pins: "", used: "ptz", usedOn: true) == .used, "place: used")
check(R.place("ptz", pins: "", used: "ptz", usedOn: false) == .none, "place: used, option off")
print(fails == 0 ? "bartools: all checks passed" : "bartools: \(fails) FAILED")
exit(fails == 0 ? 0 : 1)
