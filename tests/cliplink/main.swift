import Foundation
import Combine

func L(_ s: String) -> String { s }
var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  \(what)" : "  FAIL \(what)"); if !ok { failed += 1 } }

/// Commands go straight to the host, as bytes.
@MainActor final class Loop: MacLinking {
    var host: MacToolHost?, connected = true
    var hasMain: Bool { true }
    var mainName: String { "Main" }
    func isRemote(_ t: MacTool) -> Bool { t == .clips }
    func setRemote(_ t: MacTool, _ on: Bool) {}
    func send(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable) -> Bool { false }
    func ask(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable, done: @escaping (Data?, String?) -> Void) {
        guard connected, let host else { return done(nil, "lost") }
        host.macCommand(name, try! JSONEncoder().encode(body), reply: done)
    }
    func add(host: MacToolHost, for t: MacTool) {}
    func add(mirror: MacToolMirror, for t: MacTool) {}
}

/// A link that can lose an answer, or the command itself.
@MainActor final class Cut: MacLinking {
    var connected: Bool { up }
    var host: MacToolHost?, up = true, lose = false, waiting: [Int: (Data?, String?) -> Void] = [:], n = 0
    var hasMain: Bool { true }
    var mainName: String { "Main" }
    func isRemote(_ t: MacTool) -> Bool { true }
    func setRemote(_ t: MacTool, _ on: Bool) {}
    func send(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable) -> Bool { false }
    func ask(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable, done: @escaping (Data?, String?) -> Void) {
        guard up else { return done(nil, "lost") }
        n += 1; let k = n; waiting[k] = done
        if !lose { host?.macCommand(name, try! JSONEncoder().encode(body)) { d, e in self.waiting.removeValue(forKey: k)?(d, e) } }
    }
    func drop() { up = false; let w = waiting; waiting = [:]; w.values.forEach { $0(nil, "lost") } }
    func add(host: MacToolHost, for t: MacTool) {}
    func add(mirror: MacToolMirror, for t: MacTool) {}
}

MainActor.assumeIsolated {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath().path
    try? fm.removeItem(atPath: root)
    func put(_ p: String) { let u = URL(fileURLWithPath: root + "/" + p); try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! Data([1]).write(to: u) }
    func until(_ s: Double, _ f: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(s)
        while !f(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return f()
    }
    UserDefaults.standard.removeObject(forKey: ClipMirror.folderKey)

    // where the recording is
    put("vol/Share/a.mov"); put("vol/Home/Movies/HongMix/b.mov"); put("vol/Home/1/2/3/deep.mov"); put("outside/c.mov")
    try! fm.createSymbolicLink(atPath: root + "/vol/Start Disk", withDestinationPath: root + "/outside")
    let vol = root + "/vol"
    check(ClipShare.find(["a.mov"], known: [], root: vol)["a.mov"].flatMap(ClipMath.realFile) == ClipMath.realFile(URL(fileURLWithPath: vol + "/Share/a.mov")), "in a shared folder")
    check(ClipShare.find(["b.mov", "a.mov"], known: [], root: vol).count == 2, "two folders below a shared home folder, and another one")
    check(ClipShare.find(["deep.mov"], known: [], root: vol).isEmpty, "not deeper")
    check(ClipShare.find(["c.mov"], known: [], root: vol).isEmpty, "the link to the start disk is not followed")
    check(ClipShare.find(["c.mov"], known: [root + "/outside"], root: vol).count == 1, "the folder that was chosen")
    check(ClipShare.find(["../outside/c.mov", ".c.mov", ""], known: [vol], root: vol).isEmpty, "only plain names")

    // where the clips are
    func item(_ files: [String], _ name: String = "Goals") -> ClipItemFile { ClipItemFile(item: name, startOnAir: true, clips: files.map { .init(file: $0, name: "n", note: "x") }) }
    put("rec/Clips/1.mov"); put("rec/Clips/2.mov"); put("rec2/Clips/1.mov"); put("secret.mov")
    try! fm.createSymbolicLink(atPath: root + "/rec/Clips/link.mov", withDestinationPath: root + "/secret.mov")
    let dirs = [root + "/rec2/Clips", root + "/rec/Clips"]
    check(ClipShare.folder(of: item(["1.mov", "2.mov"]), in: dirs) == dirs[1], "the folder that has all of them")
    check(ClipShare.folder(of: item(["3.mov"]), in: dirs) == nil, "a clip that is not there")
    check(ClipShare.folder(of: item(["link.mov"]), in: dirs) == nil, "a link to another file is refused")

    // main and sub Mac
    var state = ClipLinkState(recordings: [.init(name: "Record", file: "a.mov")], items: ["Goals"]), taken: [ClipItemFile] = []
    let link = Loop()
    let host = ClipHost(state: { state }, take: { i, done in taken.append(i); done(i.item == "Full" ? "full" : nil) })
    link.host = host
    let sub = ClipMirror(link: link, root: vol)
    @MainActor func tell() { sub.macApply(state: try! JSONEncoder().encode(host.macState())) }
    sub.macLink(up: true); tell()
    check(until(3) { sub.found["a.mov"] != nil } && sub.first?.lastPathComponent == "a.mov" && !sub.missing, "the running recording is found")
    check(sub.records(sub.first!) && !sub.records(URL(fileURLWithPath: "/x/a.mov")), "this file is being recorded, not one with the same name")
    check(sub.state.items == ["Goals"], "the main Mac's items")
    state.recordings.append(.init(name: "B", file: "late.mov")); tell()
    _ = until(0.3) { false }
    check(sub.missing && sub.first != nil, "a recording in a folder that is not connected")
    put("vol/Late/late.mov"); sub.use(folder: URL(fileURLWithPath: vol + "/Late"))
    check(until(3) { !sub.missing }, "found after the folder was chosen")
    state.recordings = []; tell()
    check(!sub.records(URL(fileURLWithPath: vol + "/Share/a.mov")) && !sub.missing, "stopped: not recorded any more")

    var answer: String?? = nil
    sub.send(item(["1.mov"])) { answer = .some($0) }
    check(answer == .some(nil) && taken.map(\.clips) == [item(["1.mov"]).clips] && taken[0].startOnAir, "an item arrives as it was sent")
    sub.send(item(["1.mov"], "Full")) { answer = .some($0) }
    check(answer == .some("full"), "the main Mac's reason comes back")
    for bad in [item(["../secret.mov"]), item([".1.mov"]), item(["1.sh"]), item([]), item(["1.mov"], "")] {
        sub.send(bad) { answer = .some($0) }
        check(answer != .some(nil) && taken.count == 2, "refused: \(bad.clips.first?.file ?? "no clips") \"\(bad.item)\"")
    }
    var other: String?
    host.macCommand("delete", Data("{}".utf8)) { _, e in other = e }
    check(other != nil, "no other commands")
    link.connected = false
    answer = nil; sub.send(item(["1.mov"])) { answer = .some($0) }
    check(until(4) { answer != nil } && answer == .some("lost") && taken.count == 2, "link down: said, not kept for later")
    sub.macReset()
    check(sub.found.isEmpty && sub.state == ClipLinkState(), "another main Mac: nothing of the old one")
    // the link drops before the answer
    final class Hold { var reply: ((String?) -> Void)?; var n = 0 }
    let hold = Hold(), link2 = Cut()
    link2.host = ClipHost(state: { state }, take: { _, done in hold.n += 1; hold.reply = done })
    let sub2 = ClipMirror(link: link2, root: vol); sub2.macLink(up: true); sub2.macApply(state: try! JSONEncoder().encode(link2.host!.macState()))
    var got: [String?] = []
    sub2.send(item(["1.mov"])) { got.append($0) }
    link2.drop(); sub2.macLink(up: false)
    _ = until(1) { false }; check(got.isEmpty && hold.n == 1, "answer lost: nothing said yet")
    link2.up = true; sub2.macLink(up: true)
    check(got.isEmpty, "asked while the main Mac still works on it: waits")
    hold.reply?(nil)
    check(got == [nil] && hold.n == 1, "it had arrived: ready, and not sent twice")
    link2.lose = true; sub2.send(item(["1.mov"])) { got.append($0) }
    link2.drop(); sub2.macLink(up: false); _ = until(1) { false }; link2.lose = false; link2.up = true; sub2.macLink(up: true)
    check(got.count == 2 && got[1] == "lost" && hold.n == 1, "it had not arrived: said, not sent later")
    // … and when it arrives after all (read late by a main Mac that had stood still), it stays not taken
    var late = item(["1.mov"]); late.id = "late"; var said: [String?] = []
    link2.host!.macCommand("took", try! JSONEncoder().encode("late")) { d, _ in check((try? JSONDecoder().decode(ClipHost.Taken.self, from: d ?? Data()))?.ok == false, "not here yet: no") }
    link2.host!.macCommand("item", try! JSONEncoder().encode(late)) { _, e in said.append(e) }
    check(hold.n == 1 && said.count == 1 && said[0] != nil, "it arrives after that answer: not taken")
    sub2.patience = 1; sub2.send(item(["1.mov"])) { got.append($0) }; link2.drop(); sub2.macLink(up: false)
    check(until(3) { got.count == 3 } && got[2] == ClipMirror.noAnswer, "link stays down: says to look on the main Mac")
    link2.up = true; sub2.macLink(up: true); check(got.count == 3, "answered only once")
    sub2.macLink(up: false); link2.up = false; sub2.patience = 60; sub2.send(item(["1.mov"])) { got.append($0) }
    check(got.count == 4 && got[3] == "lost", "no link at all: said at once")
    link2.up = true; sub2.macLink(up: true); hold.reply = nil
    sub2.macApply(state: try! JSONEncoder().encode(link2.host!.macState())); let nowTaken = hold.n
    sub2.send(item(["1.mov"])) { got.append($0) }; link2.drop(); sub2.macLink(up: false)
    link2.host = ClipHost(state: { state }, take: { _, done in done(nil) }); link2.up = true; _ = until(1) { false }; sub2.macLink(up: true)
    check(hold.n == nowTaken + 1 && got.count == 5 && got[4] == ClipMirror.noAnswer, "the main Mac started again meanwhile: says to look there")

    // the share comes back at another place
    state.recordings = [.init(name: "Record", file: "a.mov")]; link2.host = nil
    sub2.macApply(state: try! JSONEncoder().encode(state)); check(until(3) { sub2.found["a.mov"] != nil }, "found again")
    try! fm.moveItem(atPath: vol + "/Share", toPath: vol + "/Share-1"); sub2.look(now: true)
    check(until(3) { sub2.found["a.mov"]?.path.contains("Share-1") == true }, "the share moved: the new place")
    try! fm.moveItem(atPath: vol + "/Share-1", toPath: root + "/off"); sub2.look(now: true)
    check(until(3) { sub2.missing && sub2.first == nil }, "the share is gone: says so")
    UserDefaults.standard.removeObject(forKey: ClipMirror.folderKey)
}
for d in (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? [] {        // an external drive is not a share, a plain folder is nothing
    var t = statfs(); if statfs("/Volumes/" + d, &t) == 0, t.f_flags & UInt32(MNT_LOCAL) != 0, ClipShare.shared("/Volumes/" + d) == true { check(false, "a disk of this Mac is not taken for a share") }
}
check(ClipShare.shared(NSTemporaryDirectory()) == nil, "a folder is no volume")
print(failed == 0 ? "cliplink: all ok" : "cliplink: \(failed) FAILED")
exit(failed == 0 ? 0 : 1)
