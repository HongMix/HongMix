import Foundation

var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") } }

/// The main Mac's player without decks: the same list operations on plain values.
final class FakePlayer: CuePlayerControl {
    let number = 1
    var lists = [VideoCueList()]
    var shown = 0
    var list: VideoCueList { get { lists[shown] } set { lists[shown] = newValue } }
    var selected = 0
    var live: Int? = nil
    var liveCue: VideoCue? = nil
    var liveRunning = false, livePaused = false
    var remaining: Double? = nil
    var deckCue: [UUID?] = [nil, nil]
    var testCard: Set<UUID> = []
    var transport: CueTransportState? = nil
    var log: [String] = []
    var tabCount: Int { lists.count }
    func listName(_ i: Int) -> String { lists[i].name ?? "Cue List \(i + 1)" }
    func listCueCount(_ i: Int) -> Int { lists[i].cues.count }
    func checkText(_ cue: VideoCue) -> (ok: Bool, text: String)? { nil }
    func go() -> String? { guard list.cues.indices.contains(selected) else { return "No cue to start" }; liveCue = list.cues[selected]; live = 0; liveRunning = true; log.append("go"); return nil }
    func stop() { liveCue = nil; live = nil; liveRunning = false; log.append("stop") }
    func panic() { stop(); log.append("panic") }
    func next() { selected = min(list.cues.count, selected + 1) }
    func previous() { selected = max(0, selected - 1) }
    func togglePause() { livePaused.toggle(); log.append("pause") }
    func select(_ i: Int) { selected = i }
    func prepare(_ i: Int) { selected = i; log.append("prepare") }
    func transportPlay() { log.append("tplay") }
    func transportRestart() { log.append("trestart") }
    func transportNext() { log.append("tnext") }
    func transportPrevious() { log.append("tprevious") }
    func transportSeek(_ s: Double) { log.append("seek \(s)") }
    func addGroup(name: String, cues ids: [UUID]) -> UUID {
        let g = CueGroup(name: name); list.groups = (list.groups ?? []) + [g]; list.cues.groupCues(ids, into: g.id); return g.id
    }
    func updateGroup(_ id: UUID, _ change: (inout CueGroup) -> Void) { if let i = list.groups?.firstIndex(where: { $0.id == id }) { change(&list.groups![i]) } }
    func removeGroup(_ id: UUID) { list.groups?.removeAll { $0.id == id } }
    func goGroup(_ id: UUID) -> String? { log.append("goGroup"); return nil }
    func setGroupStart(_ id: UUID, onAir: Bool) {}
    func applySwitchSettings(goOnAir: Bool?, offAction: VideoCue.OffAction?) {
        for i in list.cues.indices { if let g = goOnAir { list.cues[i].goOnAir = g }; if let o = offAction { list.cues[i].offAction = o } }
    }
    func move(_ ids: [UUID], before: UUID?, group: UUID?) { list.cues.moveCues(ids, before: before, group: group) }
    func move(_ ids: [UUID], after a: UUID) { list.cues.moveCues(ids, after: a) }
    func remove(id: UUID) { list.cues.removeAll { $0.id == id } }
    func showList(_ i: Int) { shown = i }
    func addList(name: String) { var l = VideoCueList(); l.name = name; lists.append(l); shown = lists.count - 1 }
    func renameList(_ i: Int, _ n: String) { lists[i].name = n }
    func removeList(_ i: Int) { lists.remove(at: i); shown = min(shown, lists.count - 1) }
    func update(_ c: VideoCue) { if let i = list.cues.firstIndex(where: { $0.id == c.id }) { list.cues[i] = c } }
    func setBackground(_ b: CueBackground?) { list.background = b }
}

// MARK: loop-back

let host = FakePlayer()
var a = VideoCue(path: "/Users/op/Movies/secret folder/Intro.mp4")
a.note = "hold"; a.gainDB = 3
let b = VideoCue(path: "/Users/op/Pictures/Logo.png")
host.lists[0].cues = [a, b]
host.lists[0].background = CueBackground(kind: .image, color: "#000000", path: "/Users/op/Pictures/bg.png")

let mirror = RemoteCuePlayer(number: 1)
var locked = false, errors: [String] = [], laterQueue: [() -> Void] = []
var lastStateData = Data()
func push() {
    var s = CueRemoteState(); s.players = [CueWire.state(host)]
    lastStateData = try! JSONEncoder().encode(s)
    mirror.apply(try! JSONDecoder().decode(CueRemoteState.self, from: lastStateData).players[0])
    let f = try! JSONEncoder().encode(CueRemoteFast(players: [CueWire.fast(host)]))
    mirror.apply(try! JSONDecoder().decode(CueRemoteFast.self, from: f).players[0])
}
var lastName = ""
mirror.later = { laterQueue.append($0) }
mirror.send = { name, c, done in
    lastName = name
    let c2 = try! JSONDecoder().decode(CueCommand.self, from: JSONEncoder().encode(c))
    let e = CueDispatch.run(name, c2, host, locked: locked)
    if let e { if !e.isEmpty { errors.append(e) } } else { errors.append("not handled \(name)") }
    done(); push()
}
push()

check(mirror.list.cues.map(\.id) == [a.id, b.id], "cues arrive")
check(mirror.list.cues[0].path == "Intro.mp4" && mirror.list.background?.path == "bg.png", "no folders of the main Mac in the state")
check(!String(data: lastStateData, encoding: .utf8)!.contains("secret folder"), "no folder names anywhere in the state")
check(mirror.list.cues[0].displayName == "Intro" && mirror.list.cues[0].kind == .video && mirror.list.cues[0].gainDB == 3 && mirror.list.cues[0].note == "hold", "cue settings round trip")
mirror.go(); check(mirror.liveCue?.id == a.id && mirror.liveRunning && mirror.liveIndex == 0, "GO")
mirror.togglePause(); check(mirror.livePaused, "pause")
mirror.next(); check(mirror.selected == 1, "next")
mirror.select(0); check(mirror.selected == 0, "select")
mirror.play(b.id); check(mirror.liveCue?.id == b.id, "row play")
mirror.stop(); check(mirror.liveCue == nil, "stop")
mirror.transportSeek(4); check(host.log.last == "seek 4.0", "seek")

// edits
var e = mirror.list.cues[0]; e.zoom = 2; e.note = ""; e.gainDB = 0; e.endAction = .loop
host.lists[0].cues[0].fadeIn = 1.5       // changed on the main Mac meanwhile
mirror.update(e)
check(host.list.cues[0].zoom == 2 && host.list.cues[0].note == "" && host.list.cues[0].gainDB == 0 && host.list.cues[0].endAction == .loop, "edit arrives, emptied fields too")
check(host.list.cues[0].fadeIn == 1.5, "only the changed fields are sent")
check(host.list.cues[0].path == a.path, "the main Mac keeps its path")
check(mirror.list.cues[0].zoom == 2, "edit shown while unanswered")
laterQueue.forEach { $0() }; laterQueue = []
check(mirror.list.cues[0].zoom == 2 && mirror.list.cues[0].fadeIn == 1.5, "after the answer: the main Mac's cue")
host.lists[0].cues[0].zoom = 3; push()
check(mirror.list.cues[0].zoom == 3, "no stale local edit afterwards")

mirror.addGroup(name: "Ads", cues: [b.id])
let g = mirror.list.groups![0].id
check(mirror.list.cues.contains { $0.group == g }, "group add")
mirror.updateGroup(g) { $0.name = "Sponsors"; $0.playThrough = false; $0.color = "#E5534B"; $0.collapsed = true }
check(mirror.list.groups![0].name == "Sponsors" && !mirror.list.groups![0].playThrough && mirror.list.groups![0].color == "#E5534B" && mirror.list.groups![0].collapsed, "group settings")
mirror.move([b.id], before: a.id, group: nil); check(mirror.list.cues.first?.id == b.id, "move")
mirror.applySwitchSettings(goOnAir: true); check(mirror.list.cues.allSatisfy(\.goOnAir), "switch settings")
mirror.removeGroup(g); check((mirror.list.groups ?? []).isEmpty, "group remove")
mirror.addList(name: "Half time"); check(mirror.tabCount == 2 && mirror.shown == 1 && mirror.listName(1) == "Half time", "list add")
mirror.renameList(1, "HT"); check(mirror.listName(1) == "HT", "rename")
mirror.showList(0); check(mirror.shown == 0, "show list")
errors = []; mirror.removeList(0)
check(mirror.tabCount == 2 && errors.first.flatMap(CueWire.parseQuestion)?.kind == "list", "a list with cues asks")
_ = CueDispatch.run("listRemove", CueCommand(i: 0, value: mirror.listName(0), confirmed: true), host, locked: false); push()
check(mirror.tabCount == 1, "confirmed: removed")

// on-air question
locked = true; errors = []; let n = host.log.count
mirror.transportPlay()
check(host.log.count == n && errors.first.flatMap(CueWire.parseQuestion)?.kind == "lock", "locked and on air: asks first")
_ = CueDispatch.run("tplay", CueCommand(confirmed: true), host, locked: true)
check(host.log.last == "tplay", "confirmed: runs")
mirror.stop(); mirror.panic(); check(host.log.last == "panic", "STOP and PANIC never ask")
locked = false

// MARK: hostile values

host.lists = [VideoCueList()]; host.shown = 0; host.lists[0].cues = [a, b]; host.selected = 0; push()
func run(_ name: String, _ c: CueCommand) -> String? { CueDispatch.run(name, c, host, locked: false) }
let before = host.lists
check(run("select", CueCommand(id: UUID())) == CueDispatch.gone, "gone id: select")
check(run("play", CueCommand()) == CueDispatch.gone, "no id")
check(run("remove", CueCommand(id: UUID())) == CueDispatch.gone, "gone id: remove")
check(run("move", CueCommand(ids: [UUID()])) == CueDispatch.gone, "gone ids: move")
check(run("move", CueCommand(ids: [a.id], after: UUID())) == CueDispatch.gone, "gone anchor")
check(run("groupSet", CueCommand(group: UUID(), name: "x")) == CueDispatch.gone, "gone group")
check(run("listShow", CueCommand(i: 99)) == CueDispatch.listChanged && run("listShow", CueCommand(i: -1)) == CueDispatch.listChanged, "list index")
check(run("listRename", CueCommand(i: 0, name: "x", value: "other list")) == CueDispatch.listChanged, "list moved meanwhile")
check(run("listRemove", CueCommand(i: 0)) == CueDispatch.listChanged, "the last list stays")
check(run("tseek", CueCommand(seconds: -1)) == CueDispatch.invalid && run("tseek", CueCommand(seconds: 1e300)) == CueDispatch.invalid && run("tseek", CueCommand()) == CueDispatch.invalid, "seek values")
check((try? JSONDecoder().decode(CueCommand.self, from: Data(#"{"p":1,"seconds":1e999}"#.utf8))) == nil, "infinite number refused by JSON")
check(run("update", CueCommand(id: a.id, patch: "not json")) == CueDispatch.invalid, "bad patch")
check(run("update", CueCommand(id: a.id, patch: String(repeating: " ", count: 30_000))) == CueDispatch.invalid, "huge patch")
check(host.lists == before, "nothing changed by bad commands")
_ = run("update", CueCommand(id: a.id, patch: #"{"path":"/etc/passwd","id":"00000000-0000-0000-0000-000000000000","kind":"still","zoom":1e30,"panX":-50,"cropL":9,"fadeIn":-3,"gainDB":500,"stillSeconds":1e9,"me":"bogus"}"#))
let h = host.list.cues[0]
check(h.path == a.path && h.id == a.id && h.kind == .video, "path, id and kind never change")
check(h.zoom == 5 && h.panX == -2 && h.cropL == 0.9 && h.fadeIn == 0 && h.gainDB == 18 && h.stillSeconds == 3600 && h.me == "", "numbers clamped")
_ = run("update", CueCommand(id: a.id, patch: "{\"name\":\"\(String(repeating: "x", count: 5000))\"}"))
check(host.list.cues[0].name.count == 200, "long name cut")
_ = run("groupAdd", CueCommand(ids: Array(repeating: UUID(), count: 9000), name: String(repeating: "g", count: 9000)))
check(host.list.groups?.first?.name.count == 200, "long group name, unknown ids ignored")
check(run("groupAdd", CueCommand(name: "   ")) == CueDispatch.invalid, "empty name")
check(run("groupSet", CueCommand(group: host.list.groups![0].id, value: "javascript")) == "" && host.list.groups![0].color == "#5B8DEF", "bad colour ignored")
check(run("nonsense", CueCommand()) == nil, "unknown names are left to the host")

// a full-size fast value (NaN must not break the encoder)
host.remaining = .nan
check((try? JSONEncoder().encode(CueWire.fast(host))) != nil, "NaN remaining left out")

// MARK: path rules

let out = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("home")
let fm = FileManager.default
try? fm.removeItem(at: out)
for d in ["Movies/sub", "Movies/.hidden", "Documents", "Pictures"] { try! fm.createDirectory(at: out.appendingPathComponent(d), withIntermediateDirectories: true) }
for f in ["Movies/a.mp4", "Movies/b.txt", "Movies/.dot.mp4", "Documents/private.mp4", "Pictures/c.png"] { fm.createFile(atPath: out.appendingPathComponent(f).path, contents: Data()) }
try! fm.createSymbolicLink(at: out.appendingPathComponent("Movies/escape"), withDestinationURL: out.appendingPathComponent("Documents"))
try! fm.createSymbolicLink(at: out.appendingPathComponent("Movies/link.mp4"), withDestinationURL: out.appendingPathComponent("Documents/private.mp4"))
let home = RemotePaths.resolved(out.path)
let movies = CueFiles.listing(home + "/Movies", .media, home: home)
check(movies.entries.map(\.name) == ["sub", "a.mp4"], "only media and folders, no hidden, no links out: \(movies.entries.map(\.name))")
for bad in [home, home + "/Documents", home + "/Movies/../Documents", "/etc", "/", "", "file://" + home + "/Movies", home + "/Movies/escape"] {
    let l = CueFiles.listing(bad, .media, home: home)
    check(l.path == "" && l.entries.allSatisfy { $0.folder && ($0.path.hasPrefix("/Volumes/") || ["Movies", "Pictures", "Music", "Desktop", "Downloads"].contains($0.name)) },
          "outside the places shows the places: \(bad)")
}
check(CueFiles.file(home + "/Movies/a.mp4", .media, home: home) != nil, "media file allowed")
check(CueFiles.file(home + "/Movies/a.mp4", .image, home: home) == nil, "wrong kind")
check(CueFiles.file(home + "/Movies/b.txt", .media, home: home) == nil, "not media")
check(CueFiles.file(home + "/Documents/private.mp4", .media, home: home) == nil, "Documents refused")
check(CueFiles.file(home + "/Movies/link.mp4", .media, home: home) == nil, "symlink out refused")
check(CueFiles.file(home + "/Movies/" + String(repeating: "a", count: 9000) + ".mp4", .media, home: home) == nil, "huge path")
check(CueFiles.file(nil, .media, home: home) == nil, "no path")

check(CueFiles.fits("x.MOV", .media) && !CueFiles.fits("x.sh", .media) && !CueFiles.fits(nil, .media), "ending alone")

// MARK: what is replaced is asked about

let pack = home + "/Movies/sub"
check(CueWire.replaces(pack, package: true, confirmed: false).flatMap(CueWire.parseQuestion).map { $0.kind + $0.detail } == "packagesub", "package that is there: asked")
check(CueWire.replaces(home + "/Movies/a.mp4", package: false, confirmed: false).flatMap(CueWire.parseQuestion)?.kind == "overwrite", "file that is there: asked")
check(CueWire.replaces(pack, package: true, confirmed: true) == nil && CueWire.replaces(home + "/Movies/new", package: true, confirmed: false) == nil, "confirmed or new: not asked")

// MARK: the disk's line

func turn(_ s: Double = 3, _ f: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(s)
    while Date() < end { if f() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    return f()
}
let lane = CueDiskLine()
var told: [String] = [], tab = 1, offMain = true
let hold = DispatchSemaphore(value: 0)
func job(_ n: String, wait: Bool = false, for t: Int) {
    _ = lane.add(still: { tab == t }, start: { told.count }, work: { (k: Int) -> Int in
        if Thread.isMainThread { offMain = false }
        if wait { hold.wait() }
        return k
    }, apply: { told.append("\(n)\($0)") }, changed: { told.append("\(n)-changed") })
}
let began = Date()
job("a", wait: true, for: 1); job("b", for: 1); job("c", for: 1)
check(Date().timeIntervalSince(began) < 0.2 && told.isEmpty, "a disk that hangs does not hold the main thread")
check(!turn(0.2) { !told.isEmpty }, "nothing overtakes it")
hold.signal()
check(turn { told.count == 3 } && told == ["a0", "b1", "c2"] && offMain, "in order, each begins with what the last one left: \(told)")
told = []; job("a", wait: true, for: 1); job("b", for: 1)
_ = turn(0.05) { false }
tab = 2; hold.signal(); job("c", for: 2)
check(turn { told.count == 3 } && told == ["a-changed", "b-changed", "c2"], "the list changed meanwhile: not applied, the next one is: \(told)")
told = []; job("a", wait: true, for: 2)
for _ in 0..<CueDiskLine.most { job("n", for: 2) }
check(!lane.add(still: { true }, start: {}, work: { 0 }, apply: { _ in }, changed: {}), "a full line refuses")
hold.signal()
check(turn { told.count == CueDiskLine.most + 1 }, "and empties again")

print("videocuelink: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
