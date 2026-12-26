// Standalone check of the Blackmagic Videohub protocol logic (bash tests/videohub/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

// What a hub sends on connect (Videohub Ethernet Protocol), here a small 4×3 one
let prelude = """
PROTOCOL PREAMBLE:
Version: 2.8

VIDEOHUB DEVICE:
Device present: true
Model name: Blackmagic Smart Videohub 40x40
Video inputs: 4
Video outputs: 3

INPUT LABELS:
0 CAM 1
1 CAM 2
2 HongMix PGM
3 Graphics

OUTPUT LABELS:
0 Monitor A
1 Recorder
2 Stream PC

VIDEO OUTPUT LOCKS:
0 U
1 L
2 O

VIDEO OUTPUT ROUTING:
0 2
1 0
2 3

END PRELUDE:


"""
var buffer = prelude
var hub = VideohubState()
for b in VideohubLogic.blocks(from: &buffer) { _ = hub.apply(b) }
check(buffer.isEmpty, "every complete block taken from the buffer")
check(hub.ready && hub.model == "Blackmagic Smart Videohub 40x40", "prelude read (\(hub.model))")
check(hub.inputLabels == ["CAM 1", "CAM 2", "HongMix PGM", "Graphics"] && hub.outputLabels == ["Monitor A", "Recorder", "Stream PC"], "labels")
check(hub.routing == [2, 0, 3], "routing (\(hub.routing))")
check(hub.locks == [.unlocked, .lockedByOther, .lockedByUs], "locks")

// Data arrives in pieces: a half block waits for the rest
var part = "VIDEO OUTPUT ROUTING:\n0 1\n"
check(VideohubLogic.blocks(from: &part).isEmpty && part == "VIDEO OUTPUT ROUTING:\n0 1\n", "half block kept")
part += "\n"
for b in VideohubLogic.blocks(from: &part) { _ = hub.apply(b) }
check(hub.routing[0] == 1, "rest arrived: routed")

// Replies, label changes, Windows line endings, numbers out of range ignored
check(hub.apply("ACK") == .ack && hub.apply("NAK") == .nak, "ACK / NAK")
var crlf = "INPUT LABELS:\r\n1 Presenter\r\n9 Nothing\r\n\r\n"
for b in VideohubLogic.blocks(from: &crlf) { _ = hub.apply(b) }
check(hub.inputLabels[1] == "Presenter" && hub.inputLabels.count == 4, "label change, CRLF, out of range ignored")

// Commands HongMix sends
check(VideohubLogic.route(output: 2, input: 0) == "VIDEO OUTPUT ROUTING:\n2 0\n\n", "route command")
check(VideohubLogic.ping == "PING:\n\n", "ping")
check(VideohubLogic.label(input: true, 3, "Presenter") == "INPUT LABELS:\n3 Presenter\n\n", "input label command")
check(VideohubLogic.label(input: false, 0, "  Rec\n1\r ") == "OUTPUT LABELS:\n0 Rec 1\n\n", "output label: one line, trimmed")

// API values: "output,input", 1-based numbers or labels (any case)
func r(_ v: String) -> [Int]? { hub.resolve(v).map { [$0.output, $0.input] } }
check(r("3,1") == [2, 0], "numbers are 1-based")
check(r("stream pc, graphics") == [2, 3], "labels")
check(r("Recorder,2") == [1, 1], "label and number mixed")
check(r("4,1") == nil && r("1,9") == nil && r("x") == nil, "out of range / unknown / one part")

// Layout (this Mac, per hub): groups with their own order, hidden tiles, the rest ungrouped by number
var lay = VideohubLayout()
func items(_ l: VideohubLayout, _ n: Int, hidden: Bool = false) -> [[Int]] { l.sections(count: n, showHidden: hidden).map(\.items) }
check(items(lay, 4) == [[0, 1, 2, 3]], "nothing set: one section, by number")
let cams = lay.addGroup("Camera's")
lay.move(2, toGroup: cams); lay.move(0, toGroup: cams)
check(items(lay, 4) == [[2, 0], [1, 3]], "group first (in the order added), the rest after (\(items(lay, 4)))")
check(lay.sections(count: 4, showHidden: false).first?.group?.name == "Camera's", "group name")
lay.move(0, toGroup: cams, before: 2)
check(items(lay, 4) == [[0, 2], [1, 3]], "moved before another tile")
lay.move(3, toGroup: cams, before: 2)
check(items(lay, 4) == [[0, 3, 2], [1]], "moved in from the rest")
lay.move(3, toGroup: nil)
check(items(lay, 4) == [[0, 2], [1, 3]], "back to the rest (by number)")
lay.setHidden(1, true)
check(items(lay, 4) == [[0, 2], [3]], "hidden tile gone")
check(items(lay, 4, hidden: true) == [[0, 2], [1, 3]], "shown while arranging")
lay.setHidden(1, false)
check(items(lay, 4) == [[0, 2], [1, 3]], "shown again")
lay.renameGroup(cams, "CAM")
lay.deleteGroup(cams)
check(items(lay, 4) == [[0, 1, 2, 3]] && lay.groups.isEmpty, "group deleted: its tiles go back to the rest")
// A smaller hub than the layout was made for: numbers past the end are left out
var big = VideohubLayout(); let g = big.addGroup("G"); big.move(30, toGroup: g); big.move(1, toGroup: g)
check(items(big, 4) == [[1], [0, 2, 3]], "numbers past the end left out (\(items(big, 4)))")
// Saved and read back; an older or broken save reads as empty
let saved = try! JSONEncoder().encode(lay)
check((try? JSONDecoder().decode(VideohubLayout.self, from: saved)) == lay, "saved and read back")
check((try? JSONDecoder().decode(VideohubLayout.self, from: Data("{}".utf8))) == VideohubLayout(), "empty save reads as nothing set")

check(VideohubLogic.address("10.0.0.9") == ("10.0.0.9", 9990) && VideohubLogic.address("10.0.0.9:9991") == ("10.0.0.9", 9991), "hub address with / without port")
check(VideohubLogic.notApplied(typed: "127.0.0.2", connected: "127.0.0.1"), "typed address without Return: not applied")
check(!VideohubLogic.notApplied(typed: " 127.0.0.1 ", connected: "127.0.0.1") && !VideohubLogic.notApplied(typed: "127.0.0.2", connected: nil),
      "same address, or nothing connected yet: nothing to say")
print(failures == 0 ? "videohub: all checks passed" : "videohub: \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
