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

print(failures == 0 ? "videohub: all checks passed" : "videohub: \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
