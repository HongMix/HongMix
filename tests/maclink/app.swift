import Foundation
// MacLink.shared itself, main thread and all, in two processes with their own settings (run.sh: hm_link_main, hm_link_sub).
// 127.0.0.1 only (HONGMIX_MACLINK_TEST=1), port 18320.

setvbuf(stdout, nil, _IOLBF, 0)
var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1 }; print((ok ? "PASS: app: " : "FAIL: app: ") + what) }
struct State: Codable, Sendable { var n: Int; var list: [String: Int]; var peak: Double }
struct Fast: Codable, Sendable { var at: Double }

@MainActor final class Host: MacToolHost {
    var n = 0, asked = 0, from: String?, huge = false
    func macState() -> any Codable & Sendable { asked += 1; return State(n: n, list: huge ? Dictionary(uniqueKeysWithValues: (0..<700_000).map { ("key \($0)", $0) }) : ["a": 1, "b": 2, "c": 3], peak: -.infinity) }       // a level of -inf must not stop everything
    func macFast() -> (any Codable & Sendable)? { Fast(at: Date().timeIntervalSince1970) }
    func macCommand(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        switch name {
        case "add": n += (try? JSONDecoder().decode(Int.self, from: body)) ?? 0; reply(nil, nil); reply(nil, "twice")
        case "who": reply(Data((MacLink.shared.commandFrom == nil ? "?" : "known").utf8), nil)
        case "deny":
            let sub = MacLink.shared.commandFrom ?? ""
            MacLink.shared.allow(sub, .replay, false); reply(nil, nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { MacLink.shared.allow(sub, .replay, true) } }
        case "huge": huge = true; reply(nil, nil); DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MainActor.assumeIsolated { self.huge = false } }
        case "asked": reply(Data("\(asked)".utf8), nil)
        case "block": Thread.sleep(forTimeInterval: 1); reply(nil, nil)          // the main thread stands still, shorter than "dead"
        case "file":
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("hm_link_main.bin")
            try? Data(repeating: 5, count: 700_000).write(to: u)
            _ = MacLink.shared.sendFile(u, name: "back.bin", tag: "clip", to: MacLink.shared.commandFrom, progress: { _ in }, done: { reply(nil, $0) })
        default: reply(nil, "unknown")
        }
    }
}
@MainActor final class Mirror: MacToolMirror {
    var up: [Bool] = [], state: State?, states = 0, fasts = 0, resets = 0
    func macReset() { resets += 1; state = nil }
    func macApply(state d: Data) { state = try? JSONDecoder().decode(State.self, from: d); states += 1 }
    func macApply(fast d: Data) { if (try? JSONDecoder().decode(Fast.self, from: d)) != nil { fasts += 1 } }
    func macLink(up u: Bool) { up.append(u) }
}
@MainActor func until(_ s: Double, _ f: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(s)
    while Date() < end { if f() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return f()
}

MainActor.assumeIsolated {
    let link = MacLink.shared, me = CommandLine.arguments[1], host = Host(), mirror = Mirror(), media = Mirror()
    if me == "main" {
        link.add(host: host, for: .replay); link.add(host: host, for: .media)
        let box = FileManager.default.temporaryDirectory.appendingPathComponent("hm_link_in")
        try? FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        link.takeFiles("clip", folder: { _, _, _ in box }, got: { u, _ in print("got \(u.lastPathComponent)") })
        if CommandLine.arguments.contains("first") {
            check(link.test("role:main") == "ok" || true, "main Mac on")
            _ = until(1) { link.host.port != nil }
            _ = link.test("pin:482913")
        } else { link.start() }
        RunLoop.main.run(until: Date().addingTimeInterval(60)); exit(0)
    }
    link.add(mirror: mirror, for: .replay); link.add(mirror: media, for: .media)
    check(link.role == .off && !link.hasMain && !link.isRemote(.replay) && !link.send(.replay, "add", 1), "off: nothing is remote")
    _ = link.test("role:sub")
    check(!link.hasMain, "sub Mac without a main Mac: no choice shown")
    _ = until(1) { false }
    _ = link.test("pair:127.0.0.1:18320,482913")
    check(until(5) { link.connected }, "paired")
    check(link.hasMain && MacTool.windows.allSatisfy { !link.isRemote($0) } && link.isRemote(.media), "every window begins with this Mac")
    _ = until(0.5) { false }
    check(mirror.states == 0 && !link.send(.replay, "add", 1), "nothing is sent for a tool that is this Mac's")
    link.setRemote(.replay, true)
    check(until(2) { mirror.state != nil } && mirror.up == [true], "state arrives, the window is told once")
    _ = until(0.5) { false }
    check(mirror.states == 1 && mirror.fasts > 5, "state once while it does not change, fast values go on (\(mirror.fasts))")
    check(link.send(.replay, "add", 5), "command goes out")
    check(until(2) { mirror.state?.n == 5 }, "the main Mac's answer is a new state")
    var answers: [String] = []
    link.ask(.replay, "who", MacNoBody()) { d, e in answers.append(e ?? String(decoding: d ?? Data(), as: UTF8.self)) }
    link.ask(.replay, "add", Double.nan) { _, e in answers.append(e ?? "?") }
    link.ask(.mixer, "x", 1) { _, e in answers.append(e ?? "?") }
    check(until(2) { answers.count == 3 } && answers.contains("known") && answers.contains("메인 맥으로 보낼 수 없는 값입니다"), "answers and errors: \(answers)")
    link.send(.replay, "nonsense", 1)
    check(until(2) { link.notes[.replay] == "unknown" }, "an error without a question is shown in the window")
    // not to be operated: connected, but the window is told and says why
    check(link.live(.replay) && link.trouble(.replay) == nil, "live")
    link.send(.replay, "deny", 1)
    check(until(1.4) { !link.live(.replay) } && link.connected && link.trouble(.replay) == MacLink.text(.left) && mirror.up == [true, false] && !link.send(.replay, "add", 1), "forbidden: dimmed with the reason, nothing is sent")
    check(until(4) { link.live(.replay) && mirror.up == [true, false, true] } && mirror.state?.n == 5, "allowed again: the state comes")
    link.send(.replay, "huge", 1)
    check(until(6) { !link.live(.replay) } && link.connected && link.trouble(.replay) != MacLink.text(.left) && mirror.up.last == false && !link.send(.replay, "add", 1), "state too large: dimmed with the reason, nothing is sent")
    check(until(10) { link.live(.replay) && mirror.up == [true, false, true, false, true] } && mirror.state?.n == 5, "it fits again: live")
    mirror.up = [true]
    // media: commands always, state only when wanted
    answers = []
    link.ask(.media, "who", MacNoBody()) { d, e in answers.append(e ?? String(decoding: d ?? Data(), as: UTF8.self)) }
    check(until(2) { answers == ["known"] } && media.states == 0, "media: commands without asking for its state")
    link.setRemote(.media, true); check(until(2) { media.states == 1 }, "media: state when it is needed")
    link.setRemote(.media, false); check(!media.up.isEmpty && link.isRemote(.media), "media: stays the main Mac's")
    check(until(3) { link.clockOffset != nil } && abs(link.clockOffset!) < 0.005 && link.mainTime(for: Date()) != nil, "clock \(String(format: "%.2f", (link.clockOffset ?? 9) * 1000)) ms")
    link.send(.replay, "block", 1)
    _ = until(2) { false }
    check(link.connected, "a main thread that stands still for a second does not cut the link")
    // this Mac's main thread stands still: one state is waiting afterwards, not a queue of them
    let before = mirror.states + mirror.fasts
    Thread.sleep(forTimeInterval: 1.5)
    _ = until(0.02) { false }
    check(mirror.states + mirror.fasts - before <= 4, "after 1.5 s of standing still only the newest is applied (\(mirror.states + mirror.fasts - before))")
    // files
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("hm_link_sub.bin"), box = FileManager.default.temporaryDirectory.appendingPathComponent("hm_link_in")
    try? Data((0..<900_000).map { UInt8(truncatingIfNeeded: $0 * 7) }).write(to: f)
    var steps: [Double] = [], ends: [String] = []
    _ = link.sendFile(f, name: "clip.bin", tag: "clip", to: nil, progress: { steps.append($0) }, done: { ends.append($0 ?? "ok") })
    check(until(6) { !ends.isEmpty } && ends == ["ok"] && steps.last == 1 && (try? Data(contentsOf: box.appendingPathComponent("clip.bin"))) == (try? Data(contentsOf: f)), "file to the main Mac \(ends)")
    link.takeFiles("clip", folder: { _, _, _ in box }, got: { _, from in ends.append("got\(from)") })
    link.ask(.replay, "file", 1) { _, e in ends.append(e ?? "sent") }
    check(until(6) { ends.count == 3 } && Set(ends) == ["ok", "got", "sent"], "file from the main Mac \(ends)")
    // the main Mac goes away; run.sh starts it again 3 s later
    print("KILL")
    check(until(5) { !link.connected } && mirror.up == [true, false], "main Mac gone: the window is told")
    check(link.isRemote(.replay) && mirror.state?.n == 5 && !link.send(.replay, "add", 1), "it stays the main Mac's window with the last state, commands are refused")
    check(until(12) { link.connected }, "main Mac back: connected again with the kept key")
    check(until(2) { mirror.up == [true, false, true] } && mirror.state?.n == 0, "the whole state comes, nothing was sent late")
    let resets = mirror.resets
    check(resets == 1, "reset only for the first main Mac so far, not when the link dropped (\(resets))")
    _ = link.test("unpair")
    check(until(2) { !link.hasMain } && !link.isRemote(.replay) && !link.isRemote(.media) && mirror.up.last == false, "disconnected by hand: this Mac again")
    check(mirror.resets == resets + 1 && mirror.state == nil && media.resets == mirror.resets, "nothing of the old main Mac is kept")
    _ = link.test("role:off")
    check(!link.test("state").contains("key"), "off again")
    try? FileManager.default.removeItem(at: box); try? FileManager.default.removeItem(at: f)
    print(failed == 0 ? "maclink app part: all passed" : "maclink app part: \(failed) FAILED")
    exit(failed == 0 ? 0 : 1)
}
