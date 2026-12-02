// MediaProbe's verdicts (the separate process judged by the switcher): crash, hang, too large, usable.
import Foundation

func L(_ s: String) -> String { s }
func Lf(_ t: String, _ args: String...) -> String { var o = t; for a in args { if let r = o.range(of: "%@") { o.replaceSubrange(r, with: a) } }; return o }
enum AppLog { static func warn(_ s: String) {} }

let args = CommandLine.arguments
if let i = args.firstIndex(of: MediaProbe.flag), i + 1 < args.count { MediaProbe.runChild(args[i + 1]) }   // the child

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
let dir = args[1]
MediaProbe.timeout = 1.5

let crash = MediaProbe.runProbe("\(dir)/x.hongmix-crash-test")
check(crash == .unusable("이 파일에서 디코더가 멈춤 (크래시)"), "crash in the child = unusable (crash): \(crash)")
let t0 = Date()
let hang = MediaProbe.runProbe("\(dir)/x.hongmix-hang-test")
check(hang == MediaProbe.timedOutMarker && Date().timeIntervalSince(t0) < 4, "hang = cut off after the time limit (left unchecked, not remembered): \(hang)")
let big = MediaProbe.runProbe("\(dir)/wide.png")
check(!big.isUsable && "\(big)".contains("9000"), "wider than 8192 px = unusable: \(big)")
let good = MediaProbe.runProbe("\(dir)/good.mp4")
check(good == .usable("1920×1080 · 50 fps · h264"), "good file usable: \(good)")
let bad = MediaProbe.runProbe("\(dir)/truncated.mp4")
check(!bad.isUsable, "truncated = unusable: \(bad)")

if failures == 0 { print("mediaprobe: all verdicts right") } else { print("mediaprobe: \(failures) failed"); exit(1) }
