// Stored actions with the app's own code: triggers, rundown, schedules and scripts run here with a stand-in for `perform`;
// shortcuts and MIDI need the app, run.sh checks their line. Lists come from the sources (run.sh writes them).
import Foundation
import Combine

func L(_ s: String) -> String { s }
func Lf(_ s: String, _ a: CVarArg...) -> String { String(format: s, arguments: a) }
enum AppLog { static var lines: [String] = []; static func info(_ s: String) { lines.append(s) }; static func warn(_ s: String) { lines.append(s) } }
extension KeyedDecodingContainer { func value<T: Decodable>(_ k: Key, _ d: T) -> T { (try? decodeIfPresent(T.self, forKey: k)) ?? d } }
final class InputSource { let id = UUID(); var name = "In"; var triggers: [InputTrigger] = [] }
final class SwitcherEngine { var lastMessage = "", triggerDepth = 0, programID: UUID?, overlayIDs: [UUID?] = [], overlayOn: [Bool] = [] }
enum APIProcessor {
    static let localOnly = Set(list("localonly"))
    static var ran: [String] = [], values: [String] = []
    static func perform(_ f: String, _ q: [String: String], _ e: SwitcherEngine) -> String? { ran.append(f); values.append(q["value"] ?? ""); return nil }
    static func parseQuery(_ s: String) -> [String: String] {
        var q: [String: String] = [:]
        for p in s.split(separator: "&") { let kv = p.split(separator: "=", maxSplits: 1).map(String.init); q[kv[0].lowercased()] = kv.count > 1 ? kv[1] : "" }
        return q
    }
    static func asLocal<T>(_ body: () -> T) -> T { body() }
}
func list(_ n: String) -> [String] { try! String(contentsOfFile: CommandLine.arguments[1] + "/" + n, encoding: .utf8).split(separator: "\n").map(String.init) }

var bad = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "PASS  " : "FAIL  ") + what); if !ok { bad += 1 } }
let e = SwitcherEngine()
func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

/// The names that reached `perform` when each was stored that way.
let ways: [(String, ([String]) -> [String])] = [
    ("trigger", { l in run { let i = InputSource(); i.triggers = l.map { InputTrigger(event: .completion, action: RundownAction(function: $0)) }; e.fireTriggers(i, .completion) } }),
    ("rundown item", { l in run { let r = Rundown(); r.items = [RundownItem(actions: l.map { RundownAction(function: $0) })]; r.next(e) } }),
    ("schedule", { l in run {
        let s = Scheduler(), c = Calendar.current.dateComponents([.hour, .minute, .second], from: Date().addingTimeInterval(2))
        s.load(l.map { ScheduledAction(hour: c.hour!, minute: c.minute!, second: c.second!, function: $0) }); s.tick(e, now: Date().addingTimeInterval(4))
    } }),
    ("schedule, run now", { l in run { let s = Scheduler(); s.actions = l.map { ScheduledAction(function: $0) }; for a in s.actions { s.runNow(a.id, e) } } }),
    ("script", { l in run {
        let s = UserScript(name: "t", text: l.map { "Function=\($0)" }.joined(separator: "\n"))
        if let x = ScriptManager.shared.start(s, engine: e) { print("      script: " + x) }; wait(0.5)
    } }),
]
func run(_ f: () -> Void) -> [String] { APIProcessor.ran = []; f(); return APIProcessor.ran }

let local = list("localonly"), offered = list("offered"), kept = list("kept"), refused = local.filter { !kept.contains($0) }
check(local.count > 60 && offered.count > 500 && refused.contains("testdump") && refused.contains("browserevaljs") && refused.contains("projectsaveto") && refused.contains("projectopenfrom"),
      "lists read: \(local.count) for this Mac only, \(offered.count) offered")
check(local.filter { $0.hasPrefix("test") }.allSatisfy(refused.contains), "every test hook is on the list")
for (n, way) in ways {
    let a = way(refused + refused.map { $0.uppercased() })
    check(a.isEmpty, "\(n): \(refused.count) test hooks not run" + (a.isEmpty ? "" : " — ran \(a.count)"))
    let b = way(offered + kept), missing = Set(offered + kept).subtracting(b)
    check(missing.isEmpty, "\(n): all \(offered.count + kept.count) offered functions run" + (missing.isEmpty ? "" : " — missing \(missing.sorted().prefix(5))"))
}
// a picture of a stored action: only into HongMix's own folder
let own = ("~/Pictures/HongMix" as NSString).expandingTildeInPath + "/"
for f in ["SnapshotWindow", " snapshotwindow ", "SnapshotMultiView"] {
    APIProcessor.values = []
    for v in ["/Users/Shared/a.png", "~/Desktop/a.png", "../../a", "a\\..\\..\\b.png", "/", "..", ".hidden", "show/a"] { _ = APIProcessor.performStored(f, ["value": v], e) }
    let l = APIProcessor.values
    check(l.count == 5 && l.allSatisfy { $0.hasPrefix(own) && !$0.dropFirst(own.count).contains("/") && $0.hasSuffix(".png") }, "\(f): only into its own folder" + (l.allSatisfy { $0.hasPrefix(own) } ? "" : " — \(l.first { !$0.hasPrefix(own) }!)"))
}
APIProcessor.values = []; for v in ["on", "off", ""] { _ = APIProcessor.performStored("SnapshotMultiView", ["value": v], e) }
check(APIProcessor.values == ["on", "off", ""], "SnapshotMultiView on, off and nothing stay as they are")
print(bad == 0 ? "PASS: stored actions" : "FAILED: \(bad)")
exit(bad == 0 ? 0 : 1)
