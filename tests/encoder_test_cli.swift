// 3.0.2 Encoder Test on the command line: the same code as in the app.   encoder-test measure | check <kinds…> | load <json> <kinds…>
// kinds: h264:1,s_h264:1,i_hevc:4,hevc:2 (a list), @4k for 2160p
import Foundation
setvbuf(stdout, nil, _IOLBF, 0)
func list(_ t: String) -> [String] { t.split(separator: ",").flatMap { x -> [String] in let p = x.split(separator: ":"); return Array(repeating: String(p[0]), count: p.count > 1 ? Int(p[1]) ?? 1 : 1) } }
func jobs(_ k: [String], _ fps: Double) -> [EncodeLoad.Job] { k.map { .init(codec: EncoderTest.codec($0), pixels: $0.hasSuffix("@4k") ? 3840 * 2160 : 1920 * 1080, fps: fps, intra: $0.hasPrefix("i_")) } }
let a = CommandLine.arguments, t = EncoderTest()
switch a.count > 1 ? a[1] : "" {
case "measure":
    let t0 = Date(), s = t.measure()
    t.log.forEach { print("  " + $0) }
    guard let s else { print("no result"); exit(1) }
    print("JSON " + String(data: try! JSONEncoder().encode(s), encoding: .utf8)!)
    for f in [60000.0 / 1001, 50, 30000.0 / 1001, 25] { print("COUNTS fps \(String(format: "%.2f", f)) HD HEVC \(EncodeLoad.most("hevc", pixels: EncodeLoad.hd, fps: f, on: s)) HD H264 \(EncodeLoad.most("h264", pixels: EncodeLoad.hd, fps: f, on: s)) 4K HEVC \(EncodeLoad.most("hevc", pixels: EncodeLoad.uhd, fps: f, on: s)) 4K H264 \(EncodeLoad.most("h264", pixels: EncodeLoad.uhd, fps: f, on: s))") }
    print("SAFE 59.94 " + [("hevc", EncodeLoad.hd), ("h264", EncodeLoad.hd), ("hevc", EncodeLoad.uhd), ("h264", EncodeLoad.uhd), ("prores", EncodeLoad.hd)].map { "\($0.0) \(EncodeLoad.most($0.0, pixels: $0.1, fps: 60000.0 / 1001, on: s, within: EncodeLoad.tight))" }.joined(separator: ", ") + ", engines \(s.engines), by pixels \(s.byPixels.map { "\($0)" } ?? "unknown")")
    print(String(format: "TOOK %.1f s", Date().timeIntervalSince(t0)))
case "check": for x in a.dropFirst(2) { print(x, t.holds(list(x), seconds: 6).map { $0 ? "keeps up" : "falls behind" } ?? "error", t.log.last ?? "") }
case "load":
    let s = try! JSONDecoder().decode(EncoderSpeeds.self, from: Data(a[2].utf8))
    for x in a.dropFirst(3) { print("LOAD", x, Int(((EncodeLoad.estimate(jobs(list(x), 60000.0 / 1001), on: s) ?? 0) * 100).rounded()), "%") }
default: exit(2)
}
