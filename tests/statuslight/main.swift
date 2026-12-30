import Foundation
// The status light (StatusRules): which finding it shows.
typealias Row = StatusRules.Row
var fails = 0
func check(_ ok: Bool, _ what: String) { if !ok { fails += 1; print("FAIL:", what) } }
func row(_ id: String, _ l: StatusRules.Level) -> Row { Row(id: id, name: id, level: l, text: id) }

check(StatusRules.worst([]) == nil, "nothing to show: fine")
check(StatusRules.worst([row("a", .ok), row("b", .ok)]) == nil, "all fine")
let w = StatusRules.worst([row("a", .ok), row("b", .watch), row("c", .act), row("d", .act)])
check(w?.row.id == "c", "act now comes before watch, the first of two")
check(w?.more == 2, "the others that are not fine are counted, not the fine one")
check(StatusRules.worst([row("a", .watch)])?.more == 0, "one alone: no more")
check(StatusRules.sorted([row("a", .ok), row("b", .watch), row("c", .ok), row("d", .act)]).map(\.id) == ["d", "b", "a", "c"], "list: worst first, equal ones keep their place")
print(fails == 0 ? "PASS: status light" : "\(fails) failed"); exit(fails == 0 ? 0 : 1)
