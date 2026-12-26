import Foundation
struct EncoderSpeeds {      // the app's (EncoderTest.swift, which needs the C encoder test)
    struct Kind { var single: Double, engine: Double }
    var engines = 1
    var kinds: [String: Kind] = [:]
}
var bad = 0
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }

// made-up speeds, two engines
let mac = EncoderSpeeds(engines: 2, kinds: ["h264": .init(single: 400, engine: 200), "hevc": .init(single: 480, engine: 240)])
let hd = 1920 * 1080, uhd = 3840 * 2160, ipad = 2928 * 2160
func job(_ c: String, _ px: Int) -> EncodeLoad.Job { .init(codec: c, pixels: px, fps: 60) }
// with an iPad screen the app opens H.264 before HEVC and larger pictures first (mc_output.c, way_ask): the order in the list says nothing
for codec in ["h264", "hevc"] {
    let up = [job(codec, hd), job(codec, hd), job(codec, uhd)]
    let a = EncodeLoad.estimate(up, on: mac, side: ipad), b = EncodeLoad.estimate(up.reversed(), on: mac, side: ipad)
    check(a != nil && a == b, "\(codec), smallest or largest first: \(a ?? -1) and \(b ?? -1)")
}
print(bad == 0 ? "encodeload: all checks passed" : "encodeload: \(bad) FAILED")
exit(bad == 0 ? 0 : 1)
