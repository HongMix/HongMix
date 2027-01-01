// Standalone check of the Video Cue logic (bash tests/videocue/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

// A cue knows what kind of file it plays and what to call it
check(VideoCue(path: "/a/Clip.MOV").kind == .video, "mov = video")
check(VideoCue(path: "/a/logo.png").kind == .still, "png = still")
check(VideoCue(path: "/a/walk-in.mp3").kind == .audio, "mp3 = audio")
check(VideoCue(path: "/a/x.mov").displayName == "x", "name falls back to the file name")

// A saved list from an older or hand-edited project still opens, with defaults for what is missing
let partial = #"{"cues":[{"path":"/x/a.mov"},{"path":"/x/b.png","endAction":"black","fadeIn":1.5}]}"#.data(using: .utf8)!
let list = try! JSONDecoder().decode(VideoCueList.self, from: partial)
check(list.cues.count == 2, "both cues read")
check(list.cues[0].kind == .video && list.cues[0].endAction == .hold && list.cues[0].fadeIn == 0, "missing fields get defaults")
check(list.cues[1].kind == .still && list.cues[1].endAction == .black && list.cues[1].fadeIn == 1.5, "given fields kept")
let again = try! JSONDecoder().decode(VideoCueList.self, from: JSONEncoder().encode(list))
check(again == list, "round trip")

// Picture settings, outputs and the list's background: an older list gets "fit, whole picture, everywhere, black"
check(list.cues[0].fit == .fit && list.cues[0].zoom == 1 && list.cues[0].cropL == 0, "old cue: fit, no zoom, no crop")
let vc1 = UUID(), vc2 = UUID()
check(list.cues[0].shows(on: vc1) && list.cues[0].shows(on: vc2), "old cue shows on every Video Cue input")
check(list.background == nil, "old list: no background (black)")
var framed = VideoCue(path: "/x/a.mov")
framed.fit = .fill; framed.zoom = 1.2; framed.panX = 0.1; framed.cropT = 0.05; framed.hiddenOn = [vc2]
var withBG = VideoCueList(cues: [framed]); withBG.background = CueBackground(kind: .video, color: "#000000", path: "/x/loop.mov")
let back = try! JSONDecoder().decode(VideoCueList.self, from: JSONEncoder().encode(withBG))
check(back == withBG, "picture settings, outputs and background survive saving")
check(back.cues[0].shows(on: vc1) && !back.cues[0].shows(on: vc2), "a cue can be left off one Video Cue input")

// Fades: how visible/loud a deck is at a moment (picture and sound together)
let f = Fade(from: 0, to: 1, start: 10, seconds: 2)
check(f.level(at: 9) == 0 && f.level(at: 11) == 0.5 && f.level(at: 13) == 1, "linear fade, clamped")
check(!f.done(at: 11.9) && f.done(at: 12), "fade done at its end")
check(Fade(from: 1, to: 0, start: 0, seconds: 0).level(at: 0) == 0, "0-second fade is a cut")
check(Fade(from: 0.5, to: 0, start: 0, seconds: 1).level(at: 0.5) == 0.25, "fade-out from where an interrupted fade-in was")

/// Which cue (position in the machine's list) each deck holds.
func ix(_ m: CueMachine) -> [Int?] { m.deckCue.map { c in c.flatMap { c in m.cues.firstIndex { $0.id == c.id } } } }

func cue(_ name: String, fadeIn: Double = 0, fadeOut: Double = 0, end: VideoCue.EndAction = .hold) -> VideoCue {
    var c = VideoCue(path: "/show/\(name).mov")
    c.fadeIn = fadeIn; c.fadeOut = fadeOut; c.endAction = end
    return c
}

// GO with nothing playing: the selected cue goes into deck 0 and fades in; the next cue is selected
var m = CueMachine(cues: [cue("A", fadeIn: 1), cue("B", fadeIn: 2), cue("C")])
var cmds = m.go()
check(cmds == [.load(deck: 0, cue: m.cues[0]), .play(deck: 0), .fade(deck: 0, to: 1, seconds: 1)], "GO idle: load, play, fade in (\(cmds))")
check(m.live == 0 && m.selected == 1 && ix(m) == [0, nil], "deck 0 live with A, B selected next")

// GO while a cue plays: crossfade into the other deck, over the NEW cue's fade-in
cmds = m.go()
check(cmds == [.load(deck: 1, cue: m.cues[1]), .play(deck: 1), .fade(deck: 1, to: 1, seconds: 2), .fade(deck: 0, to: 0, seconds: 2)],
      "GO playing: crossfade with B's fade-in (\(cmds))")
check(m.live == 1 && m.selected == 2 && ix(m) == [0, 1], "deck 1 live, deck 0 still fading out")

// GO during that crossfade: the deck still fading out is cut and reused, so two decks are always enough
cmds = m.go()
check(cmds == [.stop(deck: 0), .load(deck: 0, cue: m.cues[2]), .play(deck: 0), .fade(deck: 0, to: 1, seconds: 0), .fade(deck: 1, to: 0, seconds: 0)],
      "GO mid-crossfade reuses the outgoing deck (\(cmds))")
check(m.selected == 3, "past the end")
check(m.go() == [], "GO past the end does nothing")

// A deck whose fade-out finished is closed; a finished fade-in changes nothing
m = CueMachine(cues: [cue("A"), cue("B", fadeIn: 1)])
_ = m.go(); _ = m.go()
check(m.fadeFinished(deck: 0) == [.stop(deck: 0)], "fade-out done: deck closed")
check(m.fadeFinished(deck: 1) == [], "fade-in done: nothing")
check(ix(m) == [nil, 1] && m.live == 1, "only deck 1 holds a cue")

// STOP fades the live cue out with its fade-out, then it closes
m = CueMachine(cues: [cue("A", fadeOut: 3), cue("B")])
_ = m.go()
check(m.stop() == [.fade(deck: 0, to: 0, seconds: 3)], "STOP fades out")
check(m.live == nil && m.selected == 1, "nothing live after STOP, selection kept")
check(m.fadeFinished(deck: 0) == [.stop(deck: 0)], "closed after the fade")
check(m.stop() == [], "STOP when idle does nothing")
check(m.go().first == .load(deck: 0, cue: m.cues[1]), "GO after STOP starts the next cue on a free deck")

m = CueMachine(cues: [cue("A", fadeOut: 3), cue("B")])
_ = m.go(); _ = m.stop()
check(m.go().first == .load(deck: 1, cue: m.cues[1]), "GO right after STOP lets the fade-out finish on the other deck")

// PANIC: everything off at once, selection stays
m = CueMachine(cues: [cue("A"), cue("B", fadeIn: 2)])
_ = m.go(); _ = m.go()
check(m.panic() == [.stop(deck: 0), .stop(deck: 1)], "PANIC stops both decks")
check(m.live == nil && ix(m) == [nil, nil] && m.selected == 2, "PANIC keeps the selection")
check(m.panic() == [], "PANIC with nothing loaded does nothing")

// End of a cue
m = CueMachine(cues: [cue("A", end: .hold), cue("B", fadeOut: 1, end: .black), cue("C", end: .next), cue("D")])
_ = m.go()
check(m.deckEnded(deck: 0) == [] && m.live == 0, "hold: last frame stays, still live")
check(m.fadeOutLead(deck: 0) == nil, "hold: no early fade-out")
_ = m.go(); _ = m.fadeFinished(deck: 0)             // B on deck 1
check(m.fadeOutLead(deck: 1) == 1, "black: fade-out starts 1 s before the end")
check(m.nearEnd(deck: 1) == [.fade(deck: 1, to: 0, seconds: 1)], "black: fade-out")
check(m.nearEnd(deck: 1) == [] && m.deckEnded(deck: 1) == [], "black: no second fade; the end is ignored while fading")
check(m.fadeFinished(deck: 1) == [.stop(deck: 1)], "black: closed after the fade")
_ = m.go()                                          // C on deck 0
let auto = m.deckEnded(deck: 0)
check(auto.first == .load(deck: 1, cue: m.cues[3]), "next: the end starts the following cue (\(auto))")
check(m.deckEnded(deck: 0) == [], "end of a deck that is no longer live is ignored")
m = CueMachine(cues: [cue("Z", end: .black)])
_ = m.go()
check(m.deckEnded(deck: 0) == [.stop(deck: 0)] && m.live == nil, "black without fade-out: cut at the end")
check(m.fadeOutLead(deck: 0) == nil, "no lead for an empty deck")
m = CueMachine(cues: [cue("L", fadeOut: 2, end: .loop)])
_ = m.go()
check(m.fadeOutLead(deck: 0) == nil && m.deckEnded(deck: 0) == [], "loop: never ends by itself")

// Choosing what the next GO starts
m = CueMachine(cues: [cue("A"), cue("B")])
m.previous(); check(m.selected == 0, "previous stops at the first cue")
m.next(); m.next(); m.next(); check(m.selected == 2, "next stops just past the last cue")
m.select(1); check(m.selected == 1, "select a cue")
m.select(9); check(m.selected == 1, "select out of range is ignored")
m.cues.removeLast(); m.next(); check(m.selected == 1, "removing cues keeps the selection in range")

// Another project's list: nothing playing, its first cue is next
var p = CueMachine(cues: [cue("A"), cue("B"), cue("C")])
_ = p.go(); _ = p.go()
cmds = p.replaceList([cue("X"), cue("Y")])
check(cmds == [.stop(deck: 0), .stop(deck: 1)], "new list: both decks off (\(cmds))")
check(p.selected == 0 && p.live == nil && ix(p) == [nil, nil], "new list starts at its first cue")

// Deleting a cue above the next one keeps the same cue next
var r = CueMachine(cues: [cue("A"), cue("B"), cue("C")])
r.select(2)
r.remove(at: 0); check(r.selected == 1 && r.cues.map(\.displayName) == ["B", "C"], "delete above: C stays next")
r.remove(at: 1); check(r.selected == 1, "delete the next cue: the one after it (past the end) is next")


// Reordering the list while a cue plays: the deck keeps its cue, the same cue stays next
var mv = CueMachine(cues: [cue("A", fadeOut: 2, end: .black), cue("B"), cue("C")])
_ = mv.go()                                           // A live, B next
let held = mv.deckCue[0]
mv.retarget([mv.cues[2], mv.cues[0], mv.cues[1]])   // C, A, B
check(mv.deckCue[0] == held && mv.live == 0, "reorder: deck 0 still holds A")
check(mv.selected == 2 && mv.cues[mv.selected].displayName == "B", "reorder: B is still next (\(mv.selected))")
check(mv.fadeOutLead(deck: 0) == 2, "reorder: the live cue's own end action still counts")
mv.retarget([mv.cues[0], mv.cues[1]])               // B (next) removed: C, A
check(mv.selected == 2, "the next cue removed: the selection keeps its place, here past the end (\(mv.selected))")

// Deleting the cue that plays: it plays on (the deck has its own copy)
var del = CueMachine(cues: [cue("A"), cue("B")])
_ = del.go()
del.remove(at: 0)
check(del.live == 0 && del.deckCue[0]?.displayName == "A" && del.cues.map(\.displayName) == ["B"] && del.selected == 0,
      "deleting the live cue: it plays on, B next")

// Another playlist while a cue plays: it plays on; GO crossfades into the new list's cue
var sw = CueMachine(cues: [cue("A"), cue("B")])
_ = sw.go()
sw.switchList([cue("X", fadeIn: 1), cue("Y")], selected: 0)
check(sw.live == 0 && sw.deckCue[0]?.displayName == "A", "switching lists: A plays on")
let swGo = sw.go()
check(swGo.count == 4 && swGo[0] == .load(deck: 1, cue: sw.cues[0]) && swGo.last == .fade(deck: 0, to: 0, seconds: 1),
      "GO in the new list crossfades from A into X (\(swGo))")
check(sw.deckEnded(deck: 0) == [], "the old list's cue ending later changes nothing")

// A group that plays through: one GO plays its cues one after another, then the last cue's own end action
let g = UUID()
func gcue(_ n: String, end: VideoCue.EndAction = .hold, fadeOut: Double = 0) -> VideoCue { var c = cue(n, fadeOut: fadeOut, end: end); c.group = g; return c }
var pt = CueMachine(cues: [gcue("G1", end: .black, fadeOut: 1), gcue("G2"), gcue("G3", end: .black), cue("H")])
pt.playThrough = [g]
_ = pt.go()
check(pt.fadeOutLead(deck: 0) == nil, "play-through: no fade to black between cues of the group")
let pt1 = pt.deckEnded(deck: 0)
check(pt1.first == .load(deck: 1, cue: pt.cues[1]), "play-through: the end of G1 starts G2 (\(pt1))")
pt.select(3)                                          // someone selected H meanwhile
let pt2 = pt.deckEnded(deck: 1)
check(pt2.contains(.load(deck: 0, cue: pt.cues[2])), "play-through goes to the next cue of the group, not the selection (\(pt2))")
check(pt.selected == 3, "after G3 started, H is next")
check(pt.deckEnded(deck: 0) == [.stop(deck: 0)], "the group's last cue: its own end action (black)")
// the operator picked another cue while the group played: play-through doesn't take that pick away
var pick = CueMachine(cues: [cue("X"), gcue("G1"), gcue("G2"), gcue("G3")])
pick.playThrough = [g]
pick.select(1); _ = pick.go()                 // G1 live, G2 next
pick.select(0)                                // operator: X next
_ = pick.deckEnded(deck: 0)                   // G2 starts by itself
check(pick.selected == 0, "play-through keeps the operator's pick (X stays next) (\(pick.selected))")
// switching playlists while a group plays: the group plays on from its own list
var swg = CueMachine(cues: [gcue("G1"), gcue("G2"), cue("H")])
swg.playThrough = [g]
_ = swg.go()
swg.switchList([cue("P"), cue("Q")], selected: 1)
swg.playThrough = []                          // the shown list has no groups
let swgEnd = swg.deckEnded(deck: 0)
check(swgEnd.contains(where: { if case .load(_, let c) = $0 { return c.displayName == "G2" }; return false }),
      "after switching tabs the group still plays its next cue (\(swgEnd))")
check(swg.selected == 1, "and the new list's next cue stays next")
var noPT = CueMachine(cues: [gcue("G1"), gcue("G2")])
_ = noPT.go()
check(noPT.deckEnded(deck: 0) == [], "a group without play-through: each cue needs its own GO")

// Placing cues: a group's cues stay together
let gA = UUID()
func pc(_ n: String, _ g: UUID? = nil) -> VideoCue { var c = cue(n); c.group = g; return c }
var pl = [pc("A"), pc("G1", gA), pc("G2", gA), pc("B")]
func names(_ l: [VideoCue]) -> String { l.map { $0.displayName + ($0.group == nil ? "" : "*") }.joined(separator: " ") }
var x = pl; x.insertCues([pc("N")], before: pl[2].id, group: nil)
check(names(x) == "A G1* N* G2* B", "drop before a group's cue: joins the group (\(names(x)))")
x = pl; x.insertCues([pc("N")], before: nil, group: gA)
check(names(x) == "A G1* G2* N* B", "drop on a group header: at the end of the group (\(names(x)))")
x = pl; x.insertCues([pc("N", gA)], before: nil, group: nil)
check(names(x) == "A G1* G2* B N", "drop at the end of the list: last, outside any group (\(names(x)))")
x = pl; x.moveCues([pl[3].id], before: pl[1].id, group: nil)
check(names(x) == "A B* G1* G2*", "drag B before G1: into the group (\(names(x)))")
x = pl; x.moveCues([pl[1].id], before: nil, group: nil)
check(names(x) == "A G2* B G1", "drag G1 to the end: out of the group (\(names(x)))")
x = pl; x.moveCues([pl[0].id], before: nil, group: gA)
check(names(x) == "G1* G2* A* B", "drag A onto the group header: last in the group (\(names(x)))")
x = pl; x.moveCues([pl[1].id], before: pl[1].id, group: nil)
check(names(x) == names(pl), "drop a cue on itself: nothing changes")
x = pl; x.moveCues([pl[3].id], before: pl[0].id, group: nil)
check(names(x) == "B A G1* G2*", "drag B to the top (\(names(x)))")

// A cue list saved as a file and loaded in another production: same content, new ids, no project things
do {
    var l = VideoCueList(cues: [cue("A"), cue("B")]); l.name = "Kerk"
    var grp = CueGroup(name: "Ads"); grp.playThrough = false
    l.groups = [grp]; l.cues[1].group = grp.id; l.cues[0].hiddenOn = [UUID()]
    l.background = CueBackground(kind: .color, color: "#FF0000", path: ""); l.offActionDefault = .stop
    let data = try! JSONEncoder().encode(l.forFile)
    let loaded = (try! JSONDecoder().decode(VideoCueList.self, from: data)).freshCopy
    check(loaded.name == "Kerk" && loaded.cues.map(\.displayName) == ["A", "B"] && loaded.offActionDefault == .stop, "loaded list: name, cues, settings")
    check(loaded.background == nil, "the file leaves the project's background out")
    check(loaded.groups?.first?.name == "Ads" && loaded.groups?.first?.playThrough == false, "loaded list: its group and settings")
    check(loaded.cues[1].group == loaded.groups?.first?.id && loaded.cues[0].group == nil, "the cue is still in its group (new group id)")
    check(loaded.cues[0].id != l.cues[0].id && loaded.groups?.first?.id != grp.id, "new ids (can be loaded next to the original)")
    check(loaded.cues[0].hiddenOn.isEmpty, "output choices of the other production are dropped")
    check(loaded.missingFiles.count == 2, "missing media files are found")
}

// Relinking: missing media found by file name in a folder the operator points at
do {
    var l = VideoCueList(cues: [cue("A"), cue("B"), cue("C")])
    l.cues[0].path = "/Old/Ads/spot.mp4"
    l.cues[1].path = "/Old/Intro/open.MOV"
    l.cues[2].path = "/Old/Ads/gone.mp4"
    let found = ["/New/x/spot.mp4", "/New/Ads/spot.mp4", "/New/open.mov"]
    let n = l.relink(using: found, exists: { _ in false })
    check(n == 2, "two of three relinked (\(n))")
    check(l.cues[0].path == "/New/Ads/spot.mp4", "same name twice: the one in a folder named like the old one")
    check(l.cues[1].path == "/New/open.mov", "file names match whatever the case")
    check(l.cues[2].path == "/Old/Ads/gone.mp4", "not found: the old path stays")
    var here = VideoCueList(cues: [cue("A")]); here.cues[0].path = "/Here/spot.mp4"
    check(here.relink(using: found, exists: { _ in true }) == 0 && here.cues[0].path == "/Here/spot.mp4", "a file that exists is never relinked")
    // the app looks for the missing files first, off the main thread, and passes them on
    var some = l; let gone = Set(some.cues.map(\.path).prefix(1))
    check(some.relink(using: [], exists: { !gone.contains($0) }) == 0, "nothing to relink with: nothing changes")
}

// A package: every media file once in Media/, two different files with the same name both kept
do {
    var l = VideoCueList(cues: [cue("A"), cue("B"), cue("C"), cue("D")])
    l.cues[0].path = "/a/spot.mp4"; l.cues[1].path = "/b/spot.mp4"; l.cues[2].path = "/a/spot.mp4"; l.cues[3].path = "/c/Spot 2.mp4"
    let names = l.packageNames()
    check(names.count == 3, "three files (the same file used twice is copied once)")
    check(names["/a/spot.mp4"] == "spot.mp4" && names["/b/spot.mp4"] == "spot 2.mp4", "same name: the second gets a number (\(names))")
    check(Set(names.values.map { $0.lowercased() }).count == 3, "no two files end up with the same name, whatever the case (\(names))")
}

// A package sent to another Mac: made, originals gone, folder moved, loaded → every cue plays from the package
do {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("vc-pkg-\(UUID().uuidString)")
    let src = root.appendingPathComponent("src")
    try! fm.createDirectory(at: src.appendingPathComponent("b"), withIntermediateDirectories: true)
    try! Data("one".utf8).write(to: src.appendingPathComponent("spot.mp4"))
    try! Data("two".utf8).write(to: src.appendingPathComponent("b/spot.mp4"))
    var l = VideoCueList(cues: [cue("A"), cue("B"), cue("C")]); l.name = "Ads"
    l.cues[0].path = src.appendingPathComponent("spot.mp4").path
    l.cues[1].path = src.appendingPathComponent("b/spot.mp4").path
    l.cues[2].path = "/nowhere/gone.mp4"
    let made = root.appendingPathComponent("Made/Ads")
    let missing = try! l.package(name: "Ads", into: made)
    check(missing == 1, "package: the missing file is counted (\(missing))")
    do { _ = try l.package(name: "src", into: src); check(false, "package over the media's own folder must be refused") }
    catch { check(fm.fileExists(atPath: src.appendingPathComponent("spot.mp4").path), "package over the media's own folder: refused, media untouched") }
    try! fm.removeItem(at: src)
    let moved = root.appendingPathComponent("Other Mac/Downloads/Ads")
    try! fm.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! fm.moveItem(at: made, to: moved)
    let back = try! VideoCueList.read(from: moved.appendingPathComponent("Ads.hmcues"))
    let text = back.cues.prefix(2).map { (try? String(contentsOfFile: $0.path, encoding: .utf8)) ?? "?" }
    check(text == ["one", "two"], "loaded package: both same-named files found, each its own (\(text))")
    check(back.missingFiles.count == 1 && back.name == "Ads", "loaded package: only the file that was never there is missing")
    try? fm.removeItem(at: root)
}

// Players 2, 3, … in the project: kept up to the last one in use, an empty one in between keeps its place
do {
    let used = [VideoCueList(cues: [cue("A")])], empty = [VideoCueList()]
    check(VideoCuePlayerFile.save([]) == nil, "only player 1: nothing extra saved")
    check(VideoCuePlayerFile.save([(empty, 0, false), (empty, 0, false)]) == nil, "unused players: nothing saved")
    let s = VideoCuePlayerFile.save([(empty, 0, false), (used, 0, false), (empty, 0, false)])
    check(s?.count == 2 && s?[1].lists.first?.cues.count == 1, "player 3 in use: players 2 and 3 saved, 4 dropped")
    check(VideoCuePlayerFile.save([(empty, 0, true)])?.count == 1, "a player with an input but no cues is kept")
}

// Editors' uploads: safe names, only media, never overwriting, one inbox playlist per editor
do {
    check(CueInbox.fileName("../../etc/clip.MP4") == "clip.MP4", "a path in the name: only its last part")
    check(CueInbox.fileName("..hidden.mov") == "hidden.mov", "no hidden files")
    check(CueInbox.fileName("script.sh") == nil && CueInbox.fileName("noext") == nil, "only media files")
    check(CueInbox.fileName("a/b:c.mov") == "b_c.mov", "no path characters (\(CueInbox.fileName("a/b:c.mov") ?? "nil"))")
    check(CueInbox.editorName("  Sanne\n/../ ") == "Sanne", "editor name: trimmed, no path or control characters (\(CueInbox.editorName("  Sanne\n/../ ")))")
    check(CueInbox.editorName(String(repeating: "x", count: 99)).count == 40, "editor name: at most 40 characters")
    check(CueInbox.listName(editor: "Sanne") == "Inbox – Sanne" && CueInbox.listName(editor: "") == "Inbox", "one inbox playlist per editor")
    let taken: Set<String> = ["/in/clip.mp4", "/in/clip 2.mp4"]
    check(CueInbox.freePath("clip.mp4", in: "/in", exists: { taken.contains($0) }) == "/in/clip 3.mp4", "never overwrites a file")

    // a file arriving in pieces: written as .part, renamed only when every byte is there
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("vc-inbox-\(UUID().uuidString)").path
    var w = try! InboxFile(path: dir + "/clip.mp4", size: 10)
    check(!FileManager.default.fileExists(atPath: dir + "/clip.mp4"), "nothing under the real name while it arrives")
    check(try! w.write(Data("hello".utf8)) == false, "5 of 10 bytes: more to come")
    check(try! w.write(Data("world!!".utf8)) == true, "the rest (extra bytes dropped): complete")
    check((try? String(contentsOfFile: dir + "/clip.mp4", encoding: .utf8)) == "helloworld", "the file has exactly its size")
    var cut = try! InboxFile(path: dir + "/cut.mp4", size: 10)
    _ = try! cut.write(Data("half".utf8)); cut.cancel()
    check(!FileManager.default.fileExists(atPath: dir + "/cut.mp4") && !FileManager.default.fileExists(atPath: dir + "/cut.mp4.part"), "a cut-off upload leaves nothing")
    try? FileManager.default.removeItem(atPath: dir)
}

// Inbox: an internal note for the director, kept with the cue (saved only when there is one)
do {
    check(CueInbox.note("  Let op: \u{07}geluid pas na 0:05\n2e regel  ") == "Let op: geluid pas na 0:05\n2e regel", "note: trimmed, control characters out, lines kept")
    check(CueInbox.note(String(repeating: "x", count: 900)).count == 500, "note: at most 500 characters")
    var c = VideoCue(path: "/a.mp4"); c.note = "Pas na de intro"
    let back = try! JSONDecoder().decode(VideoCue.self, from: JSONEncoder().encode(c))
    check(back.note == "Pas na de intro", "note saved with the cue")
    check(!String(decoding: try! JSONEncoder().encode(VideoCue(path: "/b.mp4")), as: UTF8.self).contains("note"), "no note: not written")
}

// Inbox free space: the floor holds with several uploads at once, a silly Content-Length can't overflow
do {
    let G: Int64 = 1_000_000_000
    check(CueInbox.fits(size: 1_000_000, free: 10 * G, reserved: 0, floor: 5 * G), "fits: small file")
    check(!CueInbox.fits(size: Int(4 * G), free: 10 * G, reserved: 2 * G, floor: 5 * G), "fits: uploads running count")
    check(!CueInbox.fits(size: Int.max, free: 10 * G, reserved: 0, floor: 5 * G), "fits: Int.max doesn't overflow")
    check(!CueInbox.fits(size: -1, free: 10 * G, reserved: 0, floor: 5 * G), "fits: negative size")
}

// Per-cue gain: dB → level, kept in range, saved only when set
do {
    var c = VideoCue(path: "/a.mp4")
    check(c.gain == 1, "no gain: level 1")
    c.gainDB = 6
    check(abs(c.gain - 1.9953) < 0.001, "+6 dB ≈ ×2")
    c.gainDB = 40
    check(abs(c.gain - Float(pow(10, 18.0 / 20))) < 0.001, "at most +18 dB")
    c.gainDB = 6
    let back = try! JSONDecoder().decode(VideoCue.self, from: JSONEncoder().encode(c))
    check(back.gainDB == 6, "gain saved with the cue")
    check(!String(decoding: try! JSONEncoder().encode(VideoCue(path: "/b.mp4")), as: UTF8.self).contains("gainDB"), "no gain: not written")
}

// Preview listening: only on a set Headphones output on its first pair (AVPlayer can't pick channels 3/4),
// never the Mac's default output (often the hall or the stream)
do {
    check(CueListen.device(enabled: true, uid: "phones", firstChannel: 0) == "phones", "listen: the Headphones device")
    check(CueListen.device(enabled: true, uid: "", firstChannel: 0) == nil, "listen: no device set → not the default output")
    check(CueListen.device(enabled: false, uid: "phones", firstChannel: 0) == nil, "listen: Headphones output off")
    check(CueListen.device(enabled: true, uid: "iface", firstChannel: 2) == nil, "listen: headphones on channels 3/4 → no")
}

// Inbox speed limit: the upload never takes the network or the disk from the show
do {
    check(CueInbox.limit(live: false) == 25_000_000 && CueInbox.limit(live: true) == 12_500_000, "25 MB/s, 12.5 MB/s while outputs run")
    check(CueInbox.wait(bytes: 25_000_000, elapsed: 1, limit: 25_000_000) == 0, "on pace: no wait")
    check(abs(CueInbox.wait(bytes: 50_000_000, elapsed: 1, limit: 25_000_000) - 1) < 0.001, "twice too fast after 1 s: wait 1 s")
    check(CueInbox.wait(bytes: 1_000, elapsed: 0, limit: 25_000_000) < 0.001, "the start is never held up")
}

// Replay clips go to the end of the playlist "Replays", made when there is none
do {
    var show = VideoCueList(cues: [cue("A")]); show.name = "Show"; show.goOnAirDefault = true
    var (all, k) = VideoCueList.adding([cue("R1")], toListNamed: "Replays", in: [show])
    check(all.count == 2 && k == 1 && all[1].name == "Replays" && all[1].cues.map(\.displayName) == ["R1"], "first clip: a new Replays playlist")
    check(all[0] == show, "the show's playlist is untouched")
    (all, k) = VideoCueList.adding([cue("R2")], toListNamed: "replays", in: all)
    check(all.count == 2 && k == 1 && all[1].cues.map(\.displayName) == ["R1", "R2"], "next clip: at the end of the same playlist (name in any case)")
    var r = VideoCueList(); r.name = "Replays"; r.goOnAirDefault = true; r.offActionDefault = .stop
    (all, _) = VideoCueList.adding([cue("R3")], toListNamed: "Replays", in: [r])
    check(all[0].cues[0].goOnAir && all[0].cues[0].offAction == .stop, "a clip takes the playlist's switch settings")
}

// Clip Studio's clips for Program: one play-through group that starts on air
do {
    var show = VideoCueList(cues: [cue("A")]); show.name = "Clip Studio"
    func clip(_ p: String, note: String = "") -> VideoCue { var c = VideoCue(path: p); c.note = note; c.outPoint = 10; return c }
    let (all, k) = VideoCueList.addingItem([clip("/c/1.mov", note: "oxer"), clip("/c/2.mov")], named: "Rider 12", startOnAir: false, toListNamed: "Clip Studio", in: [show])
    let l = all[k], g = l.groups![0]
    check(k == 0 && l.cues.count == 3 && l.cues[0] == show.cues[0], "the item comes after what was there")
    check(g.name == "Rider 12" && g.playThrough && g.item && l.cues[1...].allSatisfy { $0.group == g.id && !$0.goOnAir && $0.offAction == .pause }, "one item that plays through, on GO")
    check(l.cues[1].note == "oxer", "notes go along")
    check(try! JSONDecoder().decode(VideoCueList.self, from: JSONEncoder().encode(l)) == l, "an item is saved")
    var (more, m) = VideoCueList.addingItem([clip("/c/3.mov")], named: "x", to: g.id, startOnAir: true, toListNamed: "Clip Studio", in: all)
    check(m == 0 && more[0].groups?.count == 1 && more[0].cues.last?.group == g.id && more[0].cues.last?.goOnAir == false, "added to the item, starting as it does")
    (more, m) = VideoCueList.addingItem([clip("/c/4.mov")], named: "Gone", to: UUID(), startOnAir: true, toListNamed: "Clip Studio", in: more)
    check(more[0].groups?.map(\.name) == ["Rider 12", "Gone"] && more[0].cues.last?.goOnAir == true, "an item deleted meanwhile: a new one")
    check(more[0].pickable.map(\.first) == [0, 1, 4], "picked by group, loose cues by themselves")

    // one GO seen as one video
    var three = more[0]; three.cues[2].inPoint = 4; three.cues[3].outPoint = 0
    check(three.item(at: 2, seconds: { _ in nil })?.total == nil, "a length not known yet: no total")
    let it = three.item(at: 2, seconds: { _ in 5 })!
    check(it.index == 1 && it.lengths == [10, 6, 5] && it.total == 21 && it.starts == [0, 10, 16], "lengths and starts (\(it.lengths))")
    check(it.place(at: 12)! == (1, 2) && it.place(at: 16)! == (2, 0) && it.place(at: 99)! == (2, 5) && it.place(at: -1)! == (0, 0), "a time in the item is a time in a clip")
    check(three.item(at: 0, seconds: { _ in 7 })?.cues.count == 1 && three.item(at: 9, seconds: { _ in 7 }) == nil, "a loose cue alone; past the end nothing")
    three.groups![0].playThrough = false
    check(three.item(at: 2, seconds: { _ in 5 })?.cues.count == 1, "no play-through: GO plays one clip")
}

// Dropping on the lower half of a cue: after it, in its group
do {
    var l = pl; l.moveCues([pl[0].id], after: pl[2].id)
    check(names(l) == "G1* G2* A* B", "drag A after G2 (the group's last): last in the group (\(names(l)))")
    l = pl; l.moveCues([pl[2].id], after: pl[3].id)
    check(names(l) == "A G1* B G2", "drag G2 after B: out of the group (\(names(l)))")
    l = pl; l.moveCues([pl[1].id], after: pl[1].id)
    check(names(l) == names(pl), "drop a cue after itself: nothing changes")
    l = pl; l.insertCues([pc("N")], after: pl[0].id)
    check(names(l) == "A N G1* G2* B", "files after A (no group): before the group, outside it (\(names(l)))")
    l = pl; l.insertCues([pc("N")], after: pl[1].id)
    check(names(l) == "A G1* N* G2* B", "files after G1: inside the group (\(names(l)))")
}

// A new group made from cues inside another group doesn't split that group: it goes after it
do {
    let gB = UUID(), gX = UUID()
    var l = [pc("A"), pc("B2", gB), pc("B3", gB), pc("B4", gB), pc("B5", gB), pc("C")]
    l.groupCues([l[2].id, l[3].id], into: gX)
    check(names(l) == "A B2* B5* B3* B4* C" && l[3].group == gX && l[1].group == gB && l[2].group == gB,
          "group X from cues inside B: B stays together, X right after it (\(names(l)))")
    var m2 = [pc("A"), pc("B"), pc("C")]
    m2.groupCues([m2[1].id, m2[2].id], into: gX)
    check(names(m2) == "A B* C*" && m2[1].group == gX, "group from free cues stays in place (\(names(m2)))")
}

// Leaving Program: a choice per cue; older projects with "next on leave" read as stop
let oldLeave = try! JSONDecoder().decode(VideoCue.self, from: #"{"path":"/x/a.mov","nextOnLeave":true}"#.data(using: .utf8)!)
check(oldLeave.offAction == .stop, "old nextOnLeave = true reads as stop")
var pauseCue = VideoCue(path: "/x/b.mov"); pauseCue.offAction = .pause
let pauseBack = try! JSONDecoder().decode(VideoCue.self, from: JSONEncoder().encode(pauseCue))
check(pauseBack.offAction == .pause && !pauseBack.nextOnLeave, "pause survives saving (older builds see nextOnLeave false)")
let groupedBack = try! JSONDecoder().decode(VideoCueList.self, from: JSONEncoder().encode({ () -> VideoCueList in
    var l = VideoCueList(cues: [cue("A")]); l.name = "Pre-show"; l.groups = [CueGroup(name: "Ads")]; l.cues[0].group = l.groups![0].id
    l.offActionDefault = .pause; return l }()))
check(groupedBack.name == "Pre-show" && groupedBack.groups?.first?.name == "Ads" && groupedBack.cues[0].group == groupedBack.groups?.first?.id
      && groupedBack.offActionDefault == .pause, "playlist name, groups and switch defaults survive saving")

// A frame (overlay picture) per Video Cue output: on Program a frame around the clips, the studio monitor without.
// Everything that plays on that output is scaled into the frame's opening (`area`, 0…1 of the picture).
var framed2 = VideoCueList(cues: [cue("A")])
let progOut = UUID(), studioOut = UUID()
check(framed2.frame(for: progOut) == nil, "no frame by default")
framed2.setFrame(CueFrame(path: "/x/frame.png", x: 0.1, y: 0.05, w: 0.8, h: 0.8), for: progOut)
check(framed2.frame(for: progOut)?.path == "/x/frame.png" && framed2.frame(for: studioOut) == nil, "frame on one output only")
check(framed2.frame(for: progOut)?.area == CGRect(x: 0.1, y: 0.05, width: 0.8, height: 0.8), "the opening the media goes into")
let framedBack = try! JSONDecoder().decode(VideoCueList.self, from: JSONEncoder().encode(framed2))
check(framedBack == framed2, "frames are saved with the list")
check(CueFrame(path: "/f.png", x: -0.2, y: 0.5, w: 2, h: 0.9).area == CGRect(x: 0, y: 0.5, width: 1, height: 0.5), "opening kept inside the picture")
check(CueFrame(path: "/f.png").area == CGRect(x: 0, y: 0, width: 1, height: 1), "default: media fills the picture")
framed2.setFrame(nil, for: progOut)
check(framed2.frame(for: progOut) == nil, "frame removed")
check(list.frame(for: progOut) == nil, "older list: no frames")

// A still shown for a set time: "hold last frame" makes no sense then, so the end becomes "to black"
var timed = VideoCue(path: "/x/logo.png")
check(timed.endAction == .hold, "still: hold by default")
timed.setStillSeconds(5)
check(timed.stillSeconds == 5 && timed.endAction == .black, "show for 5 s → to black")
timed.endAction = .next; timed.setStillSeconds(8)
check(timed.endAction == .next, "a chosen end (next) is kept")
timed.setStillSeconds(0)
check(timed.endAction == .next && timed.stillSeconds == 0, "back to 0 keeps the end")

// Play when switched live / ready the next one when switched away (per cue; off by default and in older lists)
var onAirCue = VideoCue(path: "/x/clip.mov")
check(!onAirCue.goOnAir && !onAirCue.nextOnLeave, "both off by default")
onAirCue.goOnAir = true; onAirCue.nextOnLeave = true
let onAirBack = try! JSONDecoder().decode(VideoCue.self, from: JSONEncoder().encode(onAirCue))
check(onAirBack.goOnAir && onAirBack.nextOnLeave, "saved with the cue")
check(!list.cues[0].goOnAir && !list.cues[0].nextOnLeave, "older list: off")

// An unusable file (MediaProbe said so) is skipped by GO, also by "next" at a cue's end: never black on air
do {
    var m = CueMachine(cues: [cue("A"), cue("B"), cue("C")])
    m.skip = { $0.displayName == "B" }
    _ = m.go()                                     // A on air
    check(m.go().isEmpty && m.live == 0, "operator GO on the unusable cue B does nothing, A stays on")
    let cmds = m.go(auto: true)                    // the machine moving on passes over B: C comes on
    check(m.deckCue[m.live ?? 0]?.displayName == "C" && cmds.contains { if case .load(_, let c) = $0 { return c.displayName == "C" } else { return false } },
          "GO skips the unusable cue")
    var e = CueMachine(cues: [cue("A"), cue("B")]); e.skip = { $0.displayName == "B" }
    _ = e.go()
    check(e.go().isEmpty && e.go(auto: true).isEmpty && e.live == 0, "only unusable cues left: GO does nothing, A stays on")
}

// Ready a cue (a click with nothing live): loaded, shown still on its first frame, not playing; GO plays that deck
do {
    var r = CueMachine(cues: [cue("A", fadeIn: 1), cue("B")])
    r.select(1)
    var c = r.arm()
    check(c == [.load(deck: 0, cue: r.cues[1]), .fade(deck: 0, to: 1, seconds: 0)] && r.armed == 0 && r.live == nil, "arm: loaded and shown, not playing (\(c))")
    check(r.arm().isEmpty, "arming the same cue again does nothing")
    check(r.fadeFinished(deck: 0).isEmpty && r.armed == 0, "its (instant) fade-in ending leaves the readied cue in place")
    r.select(0)
    c = r.arm()
    check(c == [.stop(deck: 0), .load(deck: 0, cue: r.cues[0]), .fade(deck: 0, to: 1, seconds: 0)], "another cue: the readied one is replaced (\(c))")
    c = r.go()
    check(c == [.fade(deck: 0, to: 0, seconds: 0), .play(deck: 0), .fade(deck: 0, to: 1, seconds: 1)] && r.live == 0 && r.armed == nil && r.selected == 1,
          "GO plays the readied deck with the cue's fade-in, no new load (\(c))")
    check(r.arm().isEmpty, "nothing is readied while a cue is live")
    _ = r.panic()
    r.select(0); _ = r.arm(); r.select(1)
    c = r.go()
    check(c == [.stop(deck: 0), .load(deck: 0, cue: r.cues[1]), .play(deck: 0), .fade(deck: 0, to: 1, seconds: 0)], "GO on another cue than the readied one: that one goes, the readied one away (\(c))")
    var q = CueMachine(cues: [cue("A")]); _ = q.arm()
    c = q.go()
    check(c == [.play(deck: 0)], "GO on a readied cue without fade-in: only play (\(c))")
    var s = CueMachine(cues: [cue("A")]); _ = s.arm()
    c = s.stop()
    check(c == [.stop(deck: 0)] && s.armed == nil && s.deckCue == [nil, nil], "STOP takes a readied cue away (\(c))")
    var p = CueMachine(cues: [cue("A")]); _ = p.arm(); _ = p.panic()
    check(p.armed == nil, "PANIC too")
}

check(VideoCueList.playerTitle(3, input: "Clip Studio") == "Clip Studio", "a player is called what its input is called")
check(VideoCueList.playerTitle(1, input: "Video Cue") == "Video Cue 1" && VideoCueList.playerTitle(2, input: nil) == "Video Cue 2"
      && VideoCueList.playerTitle(2, input: "") == "Video Cue 2", "default name / no input: its number")

// only a list nobody set up may be replaced (items from Clip Studio / another Mac)
var blank = VideoCueList()
check(blank.isBlank, "new list: blank")
blank.name = "Show"; check(!blank.isBlank, "a named list is kept")
blank = VideoCueList(); blank.background = CueBackground(kind: .video, color: "#000000", path: "/x/loop.mov"); check(!blank.isBlank, "a list with a background is kept")
check(!VideoCueList(cues: [cue("A")]).isBlank, "a list with cues is kept")
let (withItem, at) = VideoCueList.addingItem([cue("clip")], named: "Jumps", startOnAir: true, toListNamed: "Clip Studio", in: [VideoCueList(cues: [cue("A")], name: "Show")])
check(withItem.count == 2 && at == 1 && withItem[0].cues.count == 1 && withItem[0].name == "Show", "an item never replaces another list")

if failures == 0 { print("videocue: all checks passed") } else { print("videocue: \(failures) failed"); exit(1) }
