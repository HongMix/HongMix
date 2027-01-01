import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  \(what)" : "  FAIL \(what)"); if !ok { failed += 1 } }

// clip ranges
let point = ClipMarker(time: 100, category: 0)
check(ClipMath.range(point, pre: 5, post: 8, duration: 600) == 95...108, "moment: pre / post around it")
check(ClipMath.range(ClipMarker(time: 2, category: 0), pre: 5, post: 5, duration: 600) == 0...7, "moment near the start: clamped at 0")
check(ClipMath.range(ClipMarker(time: 598, category: 0), pre: 5, post: 5, duration: 600) == 593...600, "moment near the end: clamped at the end")
check(ClipMath.range(ClipMarker(time: 10, end: 25, category: 1), pre: 5, post: 5, duration: 600) == 10...25, "clip: exactly In–Out")
check(ClipMath.range(ClipMarker(time: 700, category: 0), pre: 5, post: 5, duration: 600) == nil, "marker past the end: nothing")
check(!ClipMarker(time: 10, end: 10, category: 0).isRange, "In = Out is a moment")

// growing file
check(!ClipMath.ready(end: 99, duration: 100, growing: true), "live: the last seconds wait")
check(ClipMath.ready(end: 97, duration: 100, growing: true), "live: far enough behind")
check(ClipMath.ready(end: 100, duration: 100, growing: false), "finished file: right away")

// names
check(ClipMath.clock(3723.9) == "1:02:03", "clock h:mm:ss")
check(ClipMath.clock(83) == "1:23", "clock m:ss")
check(ClipMath.fileName(recording: "HongMix_1", category: "Goal", time: 754, note: "  nr 7 / header ", ext: "mov")
      == "HongMix_1_Goal_12-34_nr 7   header.mov", "file name: note cleaned, slash replaced")
check(ClipMath.fileName(recording: "R", category: "A:B", time: 0, note: "", ext: "mp4") == "R_A B_0-00.mp4", "file name: no note, colon replaced")
let v = ClipMath.verticalCrop(width: 1920, height: 1080, x: 0.5)
check(v.width == 608 && v.origin == 656, "9:16 from 1080p centred: 608 wide at 656")
check(ClipMath.verticalCrop(width: 1920, height: 1080, x: 0).origin == 0 && ClipMath.verticalCrop(width: 1920, height: 1080, x: 1).origin == 1312, "9:16 left / right edge")
check(ClipMath.verticalCrop(width: 3840, height: 2160, x: 0.5).width == 1216, "9:16 from 4K: 1216 wide")

// categories
let defs = (1...9).map { "C\($0)" }
let std = ClipCategories.list(saved: nil, names: defs)
check(std.map(\.name) == defs && std.map(\.id) == Array(0..<9) && !std.contains(where: \.range), "nothing saved: the standard nine")
let old = ClipCategories.list(saved: nil, names: defs, oldNames: "\n\nGoal", oldRanges: "2,x,12")
check(old[2].name == "Goal" && old[0].name == "C1" && old.filter(\.range).map(\.id) == [2], "names and begin / end of older versions stay")
var own = std; own.remove(at: 0); own.append(ClipCategory(id: 5000, name: "Jump", color: "66D4CF", range: true)); own[0].color = "FFFFFF"
let saved = ClipCategories.data(own, names: defs)
check(ClipCategories.list(saved: saved, names: defs) == own, "removed, added, recoloured: saved and back")
check(ClipCategories.list(saved: saved, names: defs.map { "K" + $0 })[0].name == "KC2", "a standard name follows the language")
check(ClipCategories.list(saved: Data("x".utf8), names: defs) == std && ClipCategories.list(saved: Data("[]".utf8), names: defs) == std, "damaged or empty list: standard")
check(ClipCategories.find("1", in: own)?.id == 1 && ClipCategories.find(" jump", in: own)?.id == 5000, "API value: place in the list or name")
check(["0", "10", "-1", "nope", "C1"].allSatisfy { ClipCategories.find($0, in: own) == nil }, "API value: unknown or removed")
let plain = ClipMarker(time: 1, category: 0), foreign = ClipMarker(time: 1, category: 777, label: "Polo", color: "112233")
check(ClipCategories.labelled(plain, own, names: defs).label == "C1", "older marker of a removed category keeps its name")
check(ClipCategories.labelled(foreign, own, names: defs) == foreign, "another Mac's own category shows as it was marked")
let ren = ClipCategories.relabelled([plain, ClipMarker(time: 2, category: 0, label: "C1", color: "FFD60A"), ClipMarker(time: 3, category: 0, label: "Theirs", color: "000000"), foreign],
                                    from: std[0], to: ClipCategory(id: 0, name: "New", color: "ABCDEF"))
check(ren.map(\.label) == ["New", "New", "Theirs", "Polo"] && ren[0].color == "ABCDEF", "rename: its markers follow, others stay")

// sidecar round trip
let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())
let rec = dir.appendingPathComponent("rec.mov")
for n in ["rec", "rec2", "shared"] { try? FileManager.default.removeItem(at: ClipMarkerFile.url(for: dir.appendingPathComponent("\(n).mov"))) }   // storing merges
let ms = [ClipMarker(time: 50, category: 3, note: "b"), ClipMarker(time: 5, end: 9, category: 0, note: "a")]
check(ClipMarkerFile.store(ClipMarkerFile(markers: ms), for: rec).saved, "sidecar saved")
let back = ClipMarkerFile.read(rec)?.markers ?? []
check(back.count == 2 && back[0].time == 5 && back[0].end == 9 && back[1].note == "b", "sidecar loads sorted with clip ends")
check(ClipMarkerFile.read(dir.appendingPathComponent("none.mov")) == nil, "no sidecar: no markers")

// In / Out categories: one key begins, the same key ends
var tg: [ClipMarker] = []
tg.toggleRange(category: 2, at: 10)
check(tg.count == 1 && tg[0].isOpen && !tg[0].isRange, "first press: begun, no end yet")
tg.toggleRange(category: 3, at: 12)
tg.toggleRange(category: 2, at: 30, note: "guest")
check(tg.count == 2 && tg[0].time == 10 && tg[0].end == 30 && !tg[0].isOpen && tg[0].note == "guest" && tg[1].isOpen, "second press ends its own category only")
tg.toggleRange(category: 3, at: 12)
check(tg[1].isOpen, "same frame: still open")
tg.toggleRange(category: 3, at: 5)
check(tg[1].time == 5 && tg[1].end == 12, "end before the begin: swapped")
tg.toggleRange(category: 2, at: 40)
check(tg.count == 3 && tg[2].isOpen, "third press: a new one")
check(ClipMarkerFile.store(ClipMarkerFile(markers: tg), for: dir.appendingPathComponent("rec2.mov")).saved && ClipMarkerFile.read(dir.appendingPathComponent("rec2.mov"))?.markers.filter(\.isOpen).count == 1, "an open marker survives a restart")
let oldFile = Data(#"{"markers":[{"id":"78F6AED6-3CDC-4AF5-BEFA-6471BA7C4E7C","time":3,"category":1,"note":""}]}"#.utf8)
check((try? JSONDecoder().decode(ClipMarkerFile.self, from: oldFile))?.markers.first?.isOpen == false, "marker files from before still load")
let sq = ClipMath.sequence([ClipMarker(time: 50, category: 0), ClipMarker(time: 5, end: 9, category: 1), ClipMarker(time: 20, category: 2, open: true), ClipMarker(time: 500, category: 0)],
                           pre: 5, post: 5, duration: 52)
check(sq.map(\.range) == [5...9, 45...52], "play all: time order, clamped, open and outside left out")

// two Macs on one marker file
let shared = dir.appendingPathComponent("shared.mov")
let m1 = ClipMarker(time: 5, category: 0), m2 = ClipMarker(time: 9, category: 1), m3 = ClipMarker(time: 7, category: 2)
var macA = ClipMarkerFile(), macB = ClipMarkerFile()
macA.update(to: [m1]); macB.update(to: [m2])
_ = ClipMarkerFile.store(macA, for: shared); macB = ClipMarkerFile.store(macB, for: shared).merged
macA = ClipMarkerFile.store(macA, for: shared).merged
check(macA == macB && macA.markers.map(\.id) == [m1.id, m2.id], "both Macs' markers, in time order")
var e1 = macA.markers; e1[0].note = "from A"; macA.update(to: e1)
macB.update(to: macB.markers + [m3])
check(macA.merged(with: macB) == macB.merged(with: macA) && macA.merged(with: macB).markers.map(\.note) == ["from A", "", ""], "a change and a new one, either order")
var e2 = macA.markers; e2.removeAll { $0.id == m2.id }; macA.update(to: e2)
macB.update(to: macB.markers.map { var m = $0; if m.id == m2.id { m.note = "late" }; return m })
let both = macA.merged(with: macB)
check(!both.markers.contains { $0.id == m2.id } && both.merged(with: macB) == both, "deleted stays deleted, also against an older copy")
var x = ClipMarkerFile(markers: [m1]), y = x
x.update(to: [{ var m = m1; m.note = "x"; return m }()]); y.update(to: [{ var m = m1; m.note = "y"; return m }()])
check(x.merged(with: y) == y.merged(with: x), "changed on both: the same one wins on both Macs")
let same = macA; check(!macA.update(to: same.markers) && macA == same, "no change counts nothing")

// items for the other Mac
let it = ClipItemFile(item: "Jumps", startOnAir: true, clips: [.init(file: "a.mov", name: "A", note: "n")])
let pack = { (i: ClipItemFile) in try! JSONEncoder().encode(i) }
check(ClipItemFile.read(pack(it)) == it, "item file round trip")
for f in ["../a.mov", "/etc/a.mov", ".a.mov", "a.sh", ""] {
    check(ClipItemFile.read(pack(ClipItemFile(item: "x", startOnAir: true, clips: [.init(file: f, name: "", note: "")]))) == nil, "refused: '\(f)'")
}
check(ClipItemFile.read(pack(ClipItemFile(item: "x", startOnAir: true, clips: []))) == nil && ClipItemFile.read(Data("{".utf8)) == nil, "empty or broken: refused")

// editor files
check(EditMarkers.frameDuration(fps: 29.97) == (1001, 30000) && EditMarkers.frameDuration(fps: 25) == (1, 25), "frame durations")
check(EditMarkers.timebase(fps: 59.94) == (60, true) && EditMarkers.timebase(fps: 50) == (50, false), "xmeml timebase")
check(EditMarkers.frames(10, fps: 29.97) == 300 && EditMarkers.frames(1, fps: 25) == 25, "seconds → frames")
let media = EditMarkers.Media(url: URL(fileURLWithPath: "/Volumes/Rec/Show & Co.mov"), duration: 60, fps: 25, width: 1920, height: 1080)
let mk = [ClipMarker(time: 2, category: 0, label: "C1", note: "<goal>"), ClipMarker(time: 10, end: 14, category: 1, label: "C2")]
let fx = EditMarkers.fcpxml(media, markers: mk)
check(fx.contains("<marker start=\"50/25s\" duration=\"1/25s\" value=\"C1: &lt;goal&gt;\"/>"), "FCPXML moment marker at frame 50, escaped")
check(fx.contains("<marker start=\"250/25s\" duration=\"100/25s\" value=\"C2\"/>"), "FCPXML clip marker with its length")
check(fx.contains("src=\"file:///Volumes/Rec/Show%20&amp;%20Co.mov\""), "FCPXML media path")
let xm = EditMarkers.xmeml(media, markers: mk)
check(xm.contains("<in>50</in><out>-1</out>") && xm.contains("<in>250</in><out>350</out>"), "xmeml markers in / out")
check(xm.contains("<pathurl>file://localhost/Volumes/Rec/Show%20&amp;%20Co.mov</pathurl>"), "xmeml path")
for (n, s) in [("fcpxml", fx), ("xml", xm)] {
    let u = dir.appendingPathComponent("t.\(n)"); try? s.write(to: u, atomically: true, encoding: .utf8)
    check(XMLParser(contentsOf: u)?.parse() == true, "\(n) is well-formed XML")
}

// an item file that is here before its clips (a share): kept for a while, then given up
check(ClipItemFile.verdict(complete: true, waited: 0) == true && ClipItemFile.verdict(complete: true, waited: 100) == true, "complete item: taken")
check(ClipItemFile.verdict(complete: false, waited: 0) == nil && ClipItemFile.verdict(complete: false, waited: 59) == nil, "clips missing: wait")
check(ClipItemFile.verdict(complete: false, waited: 60) == false, "still missing after 60 s: give up")

// export queue
check(ClipMath.ready(end: 10, duration: nil, growing: true) == false && ClipMath.ready(end: 10, duration: nil, growing: false), "growing file of unknown length: wait")
check(!ClipMath.ready(end: 100, duration: 60, growing: true), "range not written yet: wait, never shortened")
check(ClipMath.nextReady([(100, 60, true), (10, nil, true), (20, 60, true)]) == 2, "the first ready job, past the waiting ones")
check(ClipMath.nextReady([(100, 60, true)]) == nil && ClipMath.nextReady([]) == nil, "nothing ready")

// marker time during a recording pause
let began = Date(timeIntervalSince1970: 1000)
check(ClipMath.fileTime(now: began + 30, started: began, pausedSince: nil) == 30, "recording: time since the file began")
check(ClipMath.fileTime(now: began + 90, started: began, pausedSince: began + 30) == 30, "paused: stays where the pause began")

check(ClipMath.fileTime(now: began + 95, started: began + 60, pausedSince: nil) == 35, "after a pause of 60 s: only what was recorded counts")

// the recording goes on in another file
check(ClipMath.fileBegan(split: began + 600, before: began, now: began + 600.8) == began + 600, "timed split: its file began at the split")
check(ClipMath.fileBegan(split: began, before: began, now: began + 700) == began + 700, "disk full: the new file begins now, not with the recording")
check(ClipMath.fileBegan(split: began + 600, before: began + 600, now: began + 900) == began + 900, "disk full after a split")
check(ClipMath.fileBegan(split: began + 1200, before: began + 900, now: began + 1201) == began + 1200, "a split after that")

// free space
let GB = Int64(1_000_000_000)
check(ClipMath.shortage(file: 100 * GB, clip: 60, duration: 600, free: 15 * GB, reserve: 5 * GB) == nil, "export that just leaves the reserve free")
check(ClipMath.shortage(file: 100 * GB, clip: 60, duration: 600, free: 15 * GB - 1, reserve: 5 * GB) == 15 * GB, "export into the reserve: refused, says what it needs")
check(ClipMath.shortage(file: GB, clip: 9, duration: 0, free: 5 * GB, reserve: 5 * GB) == 6 * GB && ClipMath.shortage(file: GB, clip: 9, duration: 3, free: nil, reserve: GB) == nil, "unknown length: the whole file; unknown free space: allowed")

// held keys, TS
check(ClipMath.oncePerPress(keyCode: 49, " ") && ["1", "9", "i", "L"].allSatisfy { ClipMath.oncePerPress(keyCode: 0, $0) }, "held: Space, 1–9, I, L act once")
check(!ClipMath.oncePerPress(keyCode: 123, "\u{F702}") && ![",", ".", "0", "x", ""].contains { ClipMath.oncePerPress(keyCode: 0, $0) } && !ClipMath.oncePerPress(keyCode: 0, nil), "held: arrows and , . repeat")
check(!ClipMath.readable(URL(fileURLWithPath: "/r/a.TS")) && ClipMath.readable(URL(fileURLWithPath: "/r/a.mov")) && ClipMath.readable(URL(fileURLWithPath: "/r/a.mp4")), "TS can't be read")

// one name per file
let fm = FileManager.default, there = dir.appendingPathComponent("Real"), link = dir.appendingPathComponent("Link")
try? fm.removeItem(at: link); try? fm.createDirectory(at: there, withIntermediateDirectories: true)
try? fm.createSymbolicLink(at: link, withDestinationURL: there)
fm.createFile(atPath: there.path + "/녹화 1.mov", contents: Data([1]))
let one = ClipMath.realFile(there.appendingPathComponent("녹화 1.mov")), two = ClipMath.realFile(link.appendingPathComponent("녹화 1.mov"))
check(one != nil && one == two && ClipMath.realFile(one!) == one, "a file through a linked folder is the same file")
let tmp = "/tmp/hongmix-clipstudio-\(getpid()).mov"
fm.createFile(atPath: tmp, contents: Data([1]))
check(ClipMath.realFile(URL(fileURLWithPath: tmp)) == URL(fileURLWithPath: "/private" + tmp) && ClipMath.realFile(URL(fileURLWithPath: "/private" + tmp)) == URL(fileURLWithPath: "/private" + tmp), "/tmp and /private/tmp")
try? fm.removeItem(atPath: tmp)
check(ClipMath.realFile(URL(fileURLWithPath: tmp)) == nil, "a file that is not there has none")

print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
