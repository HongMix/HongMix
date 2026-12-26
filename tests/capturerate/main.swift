import Foundation
var bad = 0
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL", what) } }
let ntsc = 60000.0 / 1001
/// "1080@30" = one fixed rate, "1080@15-60" = a range.
func mode(_ s: String) -> CaptureRate.Mode {
    let p = s.split(separator: "@"), r = p[1].split(separator: "-").compactMap { Double($0) }, h = Int(p[0])!
    return .init(width: h * 16 / 9, height: h, min: r[0], max: r[r.count - 1])
}
func takes(_ list: String, _ program: Double, _ want: String, _ rate: Double) {
    let m = list.split(separator: " ").map { mode(String($0)) }
    let got = CaptureRate.pick(m, program: program)
    check(got.map { m[$0.index] } == mode(want) && abs((got?.rate ?? 0) - rate) < 0.001, "\(list) in \(program): \(String(describing: got)), wanted \(want)")
}
// the program rate: as before, also with a smaller picture
takes("1080@30 720@60", ntsc, "720@60", ntsc)
takes("1080@30 1080@60 720@60", ntsc, "1080@60", ntsc)
takes("1080@60 1080@59.94", ntsc, "1080@59.94", ntsc)
takes("1080@15-60", 25, "1080@15-60", 25)
// without it: the larger picture (O38: this one took 720p at 120)
takes("1080@30 720@120", ntsc, "1080@30", ntsc / 2)
takes("720@120 1080@30", 60, "1080@30", 30)
takes("1080@30 1080@120", ntsc, "1080@120", ntsc * 2)
takes("720@30 720@120", ntsc, "720@120", ntsc * 2)
takes("1080@25 1080@30", 50, "1080@25", 25)
takes("1080@25 720@100", 50, "1080@25", 25)
// an uneven or slow rate never wins by its size
takes("1080@5 720@10 480@30", ntsc, "480@30", ntsc / 2)
takes("1080@30 720@50", 25, "720@50", 50)
// nothing near
takes("1080@30 1080@60", 24, "1080@30", 30)
takes("1080@10 720@20", 25, "720@20", 20)
// 4K and portrait modes are for a format chosen by hand
check(CaptureRate.pick([.init(width: 3840, height: 2160, min: 60, max: 60), .init(width: 1080, height: 1920, min: 60, max: 60)], program: 60) == nil, "only 4K or portrait: left alone")
print(bad == 0 ? "capturerate: all checks passed" : "capturerate: \(bad) FAILED")
exit(bad == 0 ? 0 : 1)
