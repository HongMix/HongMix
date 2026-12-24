// swiftc Sources/App/Engine/EncodeLoad.swift tests/encode_load_test.swift -parse-as-library
@main struct T {
    static func main() {
        let mac = EncodeLoad.measured["Apple M1 Max"]!, hd = 1920 * 1080, f = 60000.0 / 1001
        func jobs(_ h264: Int, _ hevc: Int, _ prores: Int = 0, px: Int = 1920 * 1080, fps: Double = 60000.0 / 1001) -> [EncodeLoad.Job] {
            Array(repeating: .init(codec: "h264", pixels: px, fps: fps), count: h264) + Array(repeating: .init(codec: "hevc", pixels: px, fps: fps), count: hevc)
                + Array(repeating: .init(codec: "prores_lt", pixels: px, fps: fps), count: prores)
        }
        func load(_ j: [EncodeLoad.Job]) -> Double { EncodeLoad.estimate(j, on: mac)! }
        var bad = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); if !ok { bad += 1 } }
        check(EncodeLoad.estimate(jobs(1, 0), on: nil) == nil, "unknown Mac says nothing")
        check(load([]) == 0 && load(jobs(0, 0, 4)) == 0, "nothing / ProRes only = 0")
        check(load(jobs(0, 8)) <= 1 && load(jobs(0, 9)) > 1, "HEVC: 8 fit, 9 do not (measured)")
        check(load(jobs(6, 0)) <= 1 && load(jobs(7, 0)) > 1, "H.264: 6 fit, 7 do not")
        check(load(jobs(2, 3, 4)) <= 1 && load(jobs(4, 5)) > 1, "ProRes LT 4 + HEVC 3 + H.264 2 fit; HEVC 5 + H.264 4 do not (measured)")
        check(load(jobs(1, 0, px: 3840 * 2160)) <= 1, "one 4K H.264 fits (measured)")
        check(load(jobs(2, 0, px: 3840 * 2160)) > 1, "two 4K H.264 do not (measured)")
        check(load(jobs(0, 2, px: 3840 * 2160)) <= 1, "two 4K HEVC fit (measured)")
        check(abs(load(jobs(0, 8, fps: f / 2)) - load(jobs(0, 8)) / 2) < 1e-9, "half the rate, half the load")
        check(load(jobs(0, 4, px: hd / 2)) < load(jobs(0, 4)), "smaller picture, less load")
        for h in 0...6 { for v in 0...6 { let now = jobs(h, v); for more in [jobs(1, 0), jobs(0, 1), jobs(0, 0, 1)] where load(now + more) < load(now) { check(false, "\(h) + \(v) and one more counts less") } } }
        if bad > 0 { fatalError("\(bad) failed") }
    }
}
