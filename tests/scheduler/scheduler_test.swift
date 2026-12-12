import Foundation

func L(_ s: String) -> String { s }
func Lf(_ f: String, _ a: String...) -> String { String(format: f, arguments: a.map { $0 as CVarArg }) }

var failed = false
func check(_ ok: Bool, _ msg: String) { print((ok ? "ok    " : "FAIL  ") + msg); if !ok { failed = true } }

let cal = Calendar.current
let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 18, minute: 59, second: 59))!
let fireAt = base.addingTimeInterval(1)
func action(_ name: String, _ fn: String, _ value: String = "") -> ScheduledAction {
    var a = ScheduledAction()
    a.name = name; a.function = fn; a.value = value
    let c = cal.dateComponents([.hour, .minute, .second], from: fireAt)
    a.hour = c.hour!; a.minute = c.minute!; a.second = c.second!
    return a
}

// 1) the first of three due actions removes every schedule (ScheduleRemove with no value)
do {
    let s = Scheduler()
    s.load([action("clear", "ScheduleRemove"), action("b", "Cut"), action("c", "Cut")])
    var ran: [String] = []
    s.tick(now: base, perform: { _ in nil }, report: { _ in })            // sets lastCheck
    s.tick(now: fireAt.addingTimeInterval(0.5), perform: { a in
        ran.append(a.name)
        if a.function == "ScheduleRemove" { s.actions.removeAll() }
        return nil
    }, report: { _ in })
    check(ran == ["clear"], "remove-all during tick: no crash, removed actions don't fire (ran \(ran))")
    check(s.actions.isEmpty, "list stays empty")
}

// 2) the middle action removes itself; the others still fire once and get lastFired
do {
    let s = Scheduler()
    s.load([action("a", "Cut"), action("self", "ScheduleRemove", "self"), action("c", "Cut")])
    var ran: [String] = []
    s.tick(now: base, perform: { _ in nil }, report: { _ in })
    s.tick(now: fireAt.addingTimeInterval(0.5), perform: { a in
        ran.append(a.name)
        if a.name == "self" { s.actions.removeAll { $0.name == "self" } }
        return nil
    }, report: { _ in })
    check(ran == ["a", "self", "c"], "self-removal: every due action fired once (ran \(ran))")
    check(s.actions.count == 2 && s.actions.allSatisfy { $0.lastFired != nil }, "the rest are marked fired")
}

// 3) an action that adds a schedule doesn't break the walk
do {
    let s = Scheduler()
    s.load([action("add", "ScheduleAdd"), action("b", "Cut")])
    var ran: [String] = []
    s.tick(now: base, perform: { _ in nil }, report: { _ in })
    s.tick(now: fireAt.addingTimeInterval(0.5), perform: { a in
        ran.append(a.name)
        if a.name == "add" { s.actions.insert(action("new", "Cut"), at: 0) }
        return nil
    }, report: { _ in })
    check(ran == ["add", "b"], "add during tick: existing actions fire once (ran \(ran))")
}

if failed { print("FAILED"); exit(1) }
print("scheduler: all ok")
